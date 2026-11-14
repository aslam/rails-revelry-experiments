# frozen_string_literal: true

# Rails instrumentation probe; no worker, database, network, or durable queue.
gem "activejob", "8.1.3"
require "active_job"
require "stringio"

log = StringIO.new
ActiveJob::Base.logger = ActiveSupport::Logger.new(log)
ActiveJob::Base.queue_adapter = :test

class ExportUnavailable < StandardError; end

class RetryExportProbeJob < ActiveJob::Base
  retry_on ExportUnavailable, wait: 3, attempts: 2

  def perform(operation_id)
    raise ExportUnavailable, operation_id
  end
end

class DiscardExportProbeJob < ActiveJob::Base
  discard_on ExportUnavailable

  def perform(operation_id)
    raise ExportUnavailable, operation_id
  end
end

class ExhaustedExportProbeJob < ActiveJob::Base
  cattr_accessor :discarded_with, default: []

  retry_on ExportUnavailable, wait: 3, attempts: 2 do |job, error|
    job.logger.warn("export #{job.arguments.first} gave up: #{error.message}")
  end

  after_discard { |job, error| job.class.discarded_with << error.class.name }

  def perform(operation_id)
    raise ExportUnavailable, operation_id
  end
end

events = []
subscriber = ActiveSupport::Notifications.subscribe(/\.active_job\z/) do |event|
  job = event.payload[:job]
  events << {
    name: event.name,
    job_id: job.job_id,
    executions: job.executions,
    error: (event.payload[:exception_object] || event.payload[:error])&.class&.name
  }
end

begin
  retry_job = RetryExportProbeJob.new("export-42")
  retry_job.perform_now
  retry_events = events.select { |event| event[:job_id] == retry_job.job_id }
  expected = %w[perform_start.active_job enqueue_at.active_job enqueue_retry.active_job perform.active_job]
  raise "Unexpected retry events: #{retry_events}" unless retry_events.map { |event| event[:name] } == expected
  raise "Handled retry escaped" unless retry_events.last[:error].nil?
  payload = RetryExportProbeJob.queue_adapter.enqueued_jobs.fetch(0)
  raise "Retry lost job identity" unless payload["job_id"] == retry_job.job_id
  raise "Execution count missing" unless payload["executions"] == 1
  raise "Expected Performed log" unless log.string.include?("Performed RetryExportProbeJob")

  discard_job = DiscardExportProbeJob.new("export-43")
  discard_job.perform_now
  discard_events = events.select { |event| event[:job_id] == discard_job.job_id }
  expected = %w[perform_start.active_job discard.active_job perform.active_job]
  raise "Unexpected discard events: #{discard_events}" unless discard_events.map { |event| event[:name] } == expected
  raise "Handled discard escaped" unless discard_events.last[:error].nil?
  raise "Expected Performed log" unless log.string.include?("Performed DiscardExportProbeJob")

  # Exhaustion: attempt 1 schedules a retry; attempt 2 runs the stored payload and gives up.
  adapter = ExhaustedExportProbeJob.queue_adapter
  adapter.enqueued_jobs.clear
  first = ExhaustedExportProbeJob.new("export-44")
  first.perform_now
  stored = adapter.enqueued_jobs.fetch(0).except(:job, :args, :queue, :at, :priority)
  adapter.enqueued_jobs.clear
  log.truncate(0)
  log.rewind
  events.clear

  begin
    ActiveJob::Base.execute(stored)
  rescue ExportUnavailable
    raise "Exhaustion escaped"
  end
  final_events = events.select { |event| event[:job_id] == first.job_id }
  expected = %w[perform_start.active_job retry_stopped.active_job perform.active_job]
  raise "Unexpected exhaustion events: #{final_events}" unless final_events.map { |event| event[:name] } == expected
  raise "retry_stopped should carry the error" unless final_events[1][:error] == "ExportUnavailable"
  raise "Handled exhaustion escaped" unless final_events.last[:error].nil?
  raise "Final attempt should be execution 2" unless final_events.last[:executions] == 2
  raise "No further retry expected" unless adapter.enqueued_jobs.empty?
  raise "after_discard should run" unless ExhaustedExportProbeJob.discarded_with == ["ExportUnavailable"]
  raise "Expected Stopped retrying log" unless log.string.include?("Stopped retrying ExhaustedExportProbeJob")
  raise "Expected Performed log" unless log.string.include?("Performed ExhaustedExportProbeJob")

  puts "Rails #{ActiveJob::VERSION::STRING}; test adapter; no export produced"
  final_events.each { |event| puts event.inspect }
  puts log.string
  puts "PASS: handled retry, discard, and block-handled exhaustion all emit Performed; " \
       "exhaustion also logs Stopped retrying and runs after_discard"
ensure
  ActiveSupport::Notifications.unsubscribe(subscriber)
end
