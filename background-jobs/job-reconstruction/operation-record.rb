# frozen_string_literal: true

# RailsRevelry Article "Reconstructing a Background Job in Production" operation-record example: what the export row records, and what its
# conditional updates do and do not guarantee. SQLite + Active Job test adapter;
# no queue backend, worker processes, or real storage. Interleavings are forced
# deterministically, not raced.
#
# From background-jobs: bundle exec ruby job-reconstruction/operation-record.rb

gem "activerecord", "8.1.3"
gem "activejob", "8.1.3"
gem "digest", "3.1.0"
gem "sqlite3", "2.9.5"
require "active_record"
require "active_job"
require "stringio"

LOG = StringIO.new
ActiveJob::Base.logger = ActiveSupport::Logger.new(LOG)
ActiveJob::Base.queue_adapter = :test

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :exports do |t|
    t.string :status, null: false, default: "pending" # pending | completed | failed
    t.string :artifact_key
    t.string :failure_reason
    t.datetime :resolved_at
    # Evidence about the job; never an outcome by itself.
    t.string :last_job_id
    t.integer :last_attempt
    t.string :job_gave_up_with
    t.datetime :job_gave_up_at
    # An attempt reported writing this artifact but could not record completion.
    # Not evidence the artifact is correct, still available, or safe to expose.
    t.string :conflict_artifact_key
  end
end

class Export < ActiveRecord::Base
  # Each returns true only if this call set the outcome. The guard keeps the
  # first recorded outcome; it does not decide whether a proposed outcome is true.
  def self.record_completion(id, artifact_key)
    where(id: id, status: "pending")
      .update_all(status: "completed", artifact_key: artifact_key, resolved_at: Time.current) == 1
  end

  def self.record_failure(id, reason)
    where(id: id, status: "pending")
      .update_all(status: "failed", failure_reason: reason, resolved_at: Time.current) == 1
  end

  # Contradictory evidence: status alone is insufficient. Nothing here resolves it.
  def needs_reconciliation? = conflict_artifact_key.present?
end

# Raised only by the availability check before any write, so it establishes
# that *this attempt* produced no artifact. Nothing broader.
class ExportUnavailable < StandardError; end
# A business refusal the application treats as final for this request.
class ExportRefused < StandardError; end

class FakeStorage
  attr_accessor :available, :before_write
  attr_reader :objects

  def initialize = (@available, @objects = true, {})

  def put(key, body)
    raise ExportUnavailable, "storage refused the upload" unless available
    before_write&.call # lets a test resolve the row while this attempt is writing
    objects[key] = body
    key
  end
end

STORAGE = FakeStorage.new
ROW_COUNTS = Hash.new(10)
ROW_LIMIT = 1_000

class BuildExportJob < ActiveJob::Base
  # Exhaustion is evidence about the job. The export stays pending: unresolved.
  retry_on ExportUnavailable, wait: 3, attempts: 2 do |job, error|
    Export.where(id: job.arguments.first)
      .update_all(job_gave_up_with: error.class.name, job_gave_up_at: Time.current)
  end

  # A refusal the application can establish is a business outcome.
  discard_on ExportRefused do |job, error|
    Export.record_failure(job.arguments.first, error.message)
  end

  before_perform do |job|
    Export.where(id: job.arguments.first).update_all(last_job_id: job.job_id, last_attempt: job.executions)
  end

  def perform(export_id)
    raise ExportRefused, "over row limit" if ROW_COUNTS[export_id] > ROW_LIMIT

    key = STORAGE.put("exports/#{export_id}.csv", "id,total\n")
    return if Export.record_completion(export_id, key)

    export = Export.find(export_id)
    # Another attempt already completed with this artifact: compatible, nothing to reconcile.
    return if export.status == "completed" && export.artifact_key == key

    # Contradiction: keep the recorded outcome, preserve the evidence durably.
    # Gap: a crash or database failure before this write loses the evidence; storage and DB writes are not atomic.
    Export.where(id: export_id).update_all(conflict_artifact_key: key)
    logger.warn("export #{export_id}: wrote #{key} but outcome is already #{export.status}")
  end
end

def check(condition, message) = condition || raise("FAIL: #{message}")

ADAPTER = ActiveJob::Base.queue_adapter

# Run every queued attempt, including retries scheduled by earlier attempts.
def drain
  while (payload = ADAPTER.enqueued_jobs.shift)
    ActiveJob::Base.execute(payload.except(:job, :args, :queue, :at, :priority))
  end
end

def run_export(export) = (BuildExportJob.perform_later(export.id); drain; export.reload)

# 1. Completion: artifact written, then the reference committed.
done = run_export(Export.create!)
check(done.status == "completed" && STORAGE.objects.key?(done.artifact_key), "completed with artifact")

# 2. Exhaustion: both attempts refused before writing. Job gave up; export unresolved.
STORAGE.available = false
gave_up = run_export(Export.create!)
STORAGE.available = true
check(gave_up.status == "pending", "exhaustion leaves the export pending, not failed")
check(gave_up.job_gave_up_with == "ExportUnavailable" && gave_up.last_attempt == 2, "job evidence recorded")
check(gave_up.resolved_at.nil? && gave_up.artifact_key.nil?, "no outcome manufactured")
check(LOG.string.include?("Performed BuildExportJob"), "the final attempt still logs Performed")

# 3. Established failure: a refusal the application treats as final.
refused = Export.create!
ROW_COUNTS[refused.id] = ROW_LIMIT + 1
run_export(refused)
check(refused.status == "failed" && refused.failure_reason == "over row limit", "refusal recorded as failed")

# 4. The guard's job: a late attempt cannot overwrite completion.
#    Same export delivered again after it completed; the data now exceeds the limit.
ROW_COUNTS[done.id] = ROW_LIMIT + 1
run_export(done)
check(done.status == "completed", "late refusal does not replace completed")
check(done.failure_reason.nil?, "late failure reason not written")

# 4b. Compatible duplicate: a redelivered attempt writes the same artifact after completion.
#     record_completion returns false, but this is not a conflict.
ROW_COUNTS.delete(done.id)
run_export(done)
check(done.status == "completed" && !done.needs_reconciliation?, "same-key duplicate is compatible")

# 5. The guard's limit: the opposite ordering. Failure is recorded while an attempt
#    is still producing the artifact. The guard keeps 'failed'; the artifact exists anyway.
racing = Export.create!
STORAGE.before_write = -> { Export.record_failure(racing.id, "marked failed during an attempt") }
run_export(racing)
STORAGE.before_write = nil
check(STORAGE.objects.key?("exports/#{racing.id}.csv"), "artifact exists despite failed status")
# Decisive check: a fresh read of the row, no logs consulted.
row = Export.find(racing.id)
check(row.status == "failed" && row.failure_reason == "marked failed during an attempt",
      "failed status and original reason kept, not replaced with completed")
check(row.conflict_artifact_key == "exports/#{racing.id}.csv", "reported artifact recorded durably")
check(row.needs_reconciliation?, "row itself says status alone is insufficient")

puts "Rails #{ActiveRecord::VERSION::STRING}; SQLite #{SQLite3::SQLITE_VERSION}; test adapter"
Export.order(:id).each do |e|
  puts "  export #{e.id}: #{e.attributes.slice('status', 'artifact_key', 'failure_reason', 'last_attempt', 'job_gave_up_with', 'conflict_artifact_key').compact}"
end
puts "PASS: completed, failed, and unresolved stay distinct; the guard prevents overwriting " \
     "a recorded outcome but does not establish that outcome is true; contradictions stay on the row"
