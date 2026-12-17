# frozen_string_literal: true

gem "activerecord", "8.1.4.1"
gem "pg", "1.7.1"
require "active_record"
require "pg"

LOCK_WAIT = <<~SQL
  SELECT waiting.pid AS waiting_pid, waiting.state AS waiting_state,
         waiting.wait_event_type, waiting.wait_event,
         blocker.pid AS blocker_pid, blocker.state AS blocker_state,
         now() - blocker.xact_start AS blocker_transaction_age,
         blocker.query AS blocker_last_statement
  FROM pg_stat_activity AS waiting
  JOIN pg_stat_activity AS blocker
    ON blocker.pid = ANY(pg_blocking_pids(waiting.pid))
  WHERE waiting.pid = $1;
SQL

# Run against a fresh, disposable PostgreSQL database.
target = {
  host: ENV.fetch("PGHOST"),
  port: ENV.fetch("PGPORT"),
  dbname: ENV.fetch("PGDATABASE")
}

ActiveRecord::Base.establish_connection(
  adapter: "postgresql", host: target.fetch(:host), port: target.fetch(:port),
  database: target.fetch(:dbname), max_connections: 2,
  variables: { statement_timeout: "10s" }
)
pool = ActiveRecord::Base.connection_pool
observer = PG.connect(**target, options: "-c statement_timeout=10000")
writer_pid = Queue.new
writer = nil

begin
  server_version = observer.parameter_status("server_version")
  puts "Ruby #{RUBY_VERSION}, Active Record #{ActiveRecord.version}, pg #{PG::VERSION}, PostgreSQL #{server_version}"
  pool.with_connection do |holder|
    holder.execute("CREATE TABLE exports (id integer PRIMARY KEY, status text NOT NULL)")
    holder.execute("INSERT INTO exports VALUES (1, 'queued')")
    holder.transaction(isolation: :read_committed) do
      holder_pid = holder.select_value("SELECT pg_backend_pid()")
      holder.update("UPDATE exports SET status = 'running' WHERE id = 1")
      holder.select_value("SELECT count(*) FROM exports")

      writer = Thread.new do
        pool.with_connection do |connection|
          writer_pid << connection.select_value("SELECT pg_backend_pid()")
          connection.update("UPDATE exports SET status = 'finished' WHERE id = 1")
        end
      end

      pid = writer_pid.pop(timeout: 5)
      raise "Second writer did not check out a connection" unless pid

      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      loop do
        wait = observer.exec_params(LOCK_WAIT, [pid]).find { |row| row.fetch("blocker_pid").to_i == holder_pid }

        if wait
          raise "Expected an active lock wait" unless wait.values_at("waiting_state", "wait_event_type") == ["active", "Lock"]
          raise "Expected an idle transaction" unless wait.fetch("blocker_state") == "idle in transaction"
          age = wait.fetch("blocker_transaction_age")
          raise "Expected a positive transaction age" unless age && !age.start_with?("-") && age != "00:00:00"
          last_statement = wait.fetch("blocker_last_statement")
          raise "Expected the SELECT to be the blocker's last statement" unless last_statement == "SELECT count(*) FROM exports"
          busy = pool.stat.fetch(:busy)
          raise "Expected both Rails connections to remain checked out" unless busy == 2

          puts "writer: #{wait.values_at('waiting_state', 'wait_event_type', 'wait_event').join(' / ')}"
          puts "blocker: #{wait.fetch('blocker_state')} / transaction age #{age}"
          puts "blocker's last statement: #{last_statement}"
          puts "Rails connections checked out: #{busy}"
          break
        end
        raise "PostgreSQL did not report the expected blocker" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.01
      end

      status = observer.exec("SELECT status FROM exports WHERE id = 1").getvalue(0, 0)
      raise "Expected the last committed status" unless status == "queued"
      puts "plain SELECT during wait: #{status}"
    end
  end

  raise "Expected the waiting UPDATE to finish" unless writer.value == 1
  status = observer.exec("SELECT status FROM exports WHERE id = 1").getvalue(0, 0)
  raise "Unexpected final status" unless status == "finished"
  puts "after commit and waiting UPDATE: #{status}"
ensure
  begin
    writer&.join
  ensure
    observer.close
    pool.disconnect!
  end
end
