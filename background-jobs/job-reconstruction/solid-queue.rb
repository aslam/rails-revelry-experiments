# frozen_string_literal: true

# RailsRevelry Article "Reconstructing a Background Job in Production" Solid Queue probe: real backend tables on a temporary SQLite file.
# Workers are driven in-process through Solid Queue's own claim/perform/dispatch
# paths, no supervisor, polling, or recurring scheduler. Time is moved with
# TimeHelpers instead of waiting.
#
# From background-jobs: bundle exec ruby job-reconstruction/solid-queue.rb

require "bundler/inline"

gemfile do
  source "https://rubygems.org"
  gem "rails", "8.1.3"
  gem "sqlite3", "2.9.5"
  gem "solid_queue", "1.4.0", require: false
  gem "json", "2.19.9" # json 3.0 breaks a parse call on this stack
end

require "tmpdir"
require "stringio"
require "rails"
require "active_record/railtie"
require "active_job/railtie"
require "solid_queue"
require "active_support/testing/time_helpers"

tmp = Dir.mktmpdir("article-29")
ENV["DATABASE_URL"] = "sqlite3:#{tmp}/queue.sqlite3"
LOG = StringIO.new

class ProbeApp < Rails::Application
  config.load_defaults 8.1
  config.root = Dir.pwd
  config.eager_load = false
  config.secret_key_base = "probe"
  config.logger = ActiveSupport::Logger.new(LOG)
  config.log_level = :info
  config.active_job.queue_adapter = :solid_queue
end
ProbeApp.initialize!

ActiveRecord::Migration.verbose = false
load Gem::Specification.find_by_name("solid_queue", "1.4.0")
  .gem_dir + "/lib/generators/solid_queue/install/templates/db/queue_schema.rb"

class ExportUnavailable < StandardError; end

# The article's opening: exhaustion handled by a logging-only block.
class BuildExportJob < ActiveJob::Base
  retry_on ExportUnavailable, wait: 3, attempts: 2, jitter: 0 do |job, error|
    job.logger.warn("export #{job.arguments.first} gave up: #{error.message}")
  end

  def perform(operation_id) = raise(ExportUnavailable, operation_id)
end

# Contrast: same policy without a block, so exhaustion re-raises.
class StrictExportJob < ActiveJob::Base
  retry_on ExportUnavailable, wait: 3, attempts: 2, jitter: 0

  def perform(operation_id) = raise(ExportUnavailable, operation_id)
end

include ActiveSupport::Testing::TimeHelpers

def check(condition, message) = condition || raise("FAIL: #{message}")

WORKER = SolidQueue::Process.create!(
  kind: "Worker", name: "probe-worker", pid: ::Process.pid,
  hostname: "probe", last_heartbeat_at: Time.current
)

# One worker iteration through Solid Queue's own code: claim, then ClaimedExecution#perform.
def work_one
  claimed = SolidQueue::ReadyExecution.claim("*", 1, WORKER.id)
  check(claimed.size == 1, "expected one ready execution, got #{claimed.size}")
  claimed.first.perform
rescue ExportUnavailable
  # An escaping error is what a real worker reports to on_thread_error; the row is already failed.
end

def dispatch_due = SolidQueue::ScheduledExecution.dispatch_next_batch(10)

def rows_for(active_job_id) = SolidQueue::Job.where(active_job_id: active_job_id).order(:id).to_a

# Snapshot scalars when each event fires; payload[:job] is mutable.
EVENTS = []
ActiveSupport::Notifications.subscribe(/\.active_job\z/) do |event|
  job = event.payload[:job]
  EVENTS << {
    name: event.name.delete_suffix(".active_job"),
    job_id: job.job_id,
    provider_job_id: job.provider_job_id,
    executions: job.executions,
    error: (event.payload[:exception_object] || event.payload[:error])&.class&.name
  }
end

def events_for(job_id) = EVENTS.select { |e| e[:job_id] == job_id }

begin
  # --- Scenario 1: block-handled exhaustion --------------------------------
  export = BuildExportJob.perform_later("export-44")
  first_row = rows_for(export.job_id).sole
  check(export.provider_job_id == first_row.id, "provider_job_id is the backend row id")

  work_one # attempt 1: raises, retry_on schedules attempt 2
  first_row.reload
  rows = rows_for(export.job_id)
  check(rows.size == 2, "retry creates a second backend row for the same Active Job ID")
  second_row = rows.last
  check(first_row.finished?, "attempt 1 backend row is finished, not failed")
  check(SolidQueue::FailedExecution.where(job_id: first_row.id).none?, "attempt 1 has no failed execution")
  check(second_row.scheduled_at > Time.current, "attempt 2 waits as a scheduled execution")
  check(SolidQueue::ScheduledExecution.exists?(job_id: second_row.id), "attempt 2 is in scheduled_executions")

  attempt_1 = events_for(export.job_id).drop(1).first(4) # drop the original enqueue
  check(attempt_1.map { |e| e[:name] } == %w[perform_start enqueue_at enqueue_retry perform],
        "attempt 1 events: #{attempt_1.map { |e| e[:name] }}")
  check(attempt_1.first[:provider_job_id] == first_row.id, "perform_start carries the claimed row id")
  check(attempt_1.last[:provider_job_id] == second_row.id,
        "outer perform event already carries the successor row id")

  check(dispatch_due.zero?, "not due before the retry delay")
  travel 4.seconds
  check(dispatch_due == 1, "retry becomes ready after the delay")

  work_one # attempt 2: exhausted, block handles it
  second_row.reload
  attempt_2 = events_for(export.job_id).drop(5)
  check(attempt_2.map { |e| e[:name] } == %w[perform_start retry_stopped perform],
        "attempt 2 events: #{attempt_2.map { |e| e[:name] }}")
  check(attempt_2[1][:error] == "ExportUnavailable", "retry_stopped carries the error")
  check(attempt_2.last[:error].nil?, "outer perform event has no escaping exception")
  check(second_row.finished?, "exhausted attempt's backend row is finished")
  check(SolidQueue::FailedExecution.where(job_id: [first_row.id, second_row.id]).none?,
        "block-handled exhaustion leaves no failed execution")
  check(rows_for(export.job_id).size == 2, "no further attempt scheduled")
  check(LOG.string.include?("Stopped retrying BuildExportJob"), "error log reports exhaustion")
  check(LOG.string.include?("Performed BuildExportJob"), "Performed log still emitted")

  # --- Scenario 2: same policy, no block ------------------------------------
  strict = StrictExportJob.perform_later("export-45")
  work_one
  travel 4.seconds
  dispatch_due
  work_one
  strict_rows = rows_for(strict.job_id)
  check(strict_rows.size == 2, "strict job also has two backend rows")
  check(strict_rows.first.finished?, "strict attempt 1 row finished by the handled retry")
  check(!strict_rows.last.finished? && strict_rows.last.failed?, "strict exhaustion leaves a failed execution")

  # --- Scenario 3: cleanup threshold ----------------------------------------
  # Runs the command the generated recurring.yml schedules; the scheduler itself is not exercised.
  # Elapsed times below are measured from export-44's final attempt finishing.
  before = rows_for(export.job_id).size
  SolidQueue::Job.clear_finished_in_batches
  check(rows_for(export.job_id).size == 2, "nothing cleared just after execution")
  travel 23.hours
  SolidQueue::Job.clear_finished_in_batches
  check(rows_for(export.job_id).size == 2, "nothing cleared at 23 hours")
  travel 2.hours # 25 hours total
  SolidQueue::Job.clear_finished_in_batches
  check(rows_for(export.job_id).empty?, "both finished export-44 rows removed after 1 day")
  check(rows_for(strict.job_id).map(&:id) == [strict_rows.last.id],
        "failed strict row survives; its finished attempt-1 row is removed")

  puts "Rails #{Rails.version}; Solid Queue #{SolidQueue::VERSION}; SQLite #{SQLite3::SQLITE_VERSION}"
  puts "export-44 Active Job ID #{export.job_id}: backend rows #{first_row.id} -> #{second_row.id}"
  events_for(export.job_id).each { |e| puts "  #{e.inspect}" }
  puts "after 25h cleanup: export-44 rows #{before} -> 0; strict failed row #{strict_rows.last.id} kept"
  puts "PASS: block-handled exhaustion finishes backend rows without a failed execution; " \
       "retry changes provider_job_id; finished rows are cleared after one day"
ensure
  travel_back
  FileUtils.remove_entry(tmp)
end
