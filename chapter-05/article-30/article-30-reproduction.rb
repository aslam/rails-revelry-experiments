# frozen_string_literal: true

gem "activerecord", "8.1.4.1"
require "active_record"
require "sqlite3"
require "timeout"

ActiveRecord::Base.establish_connection(
  adapter: "sqlite3", database: ":memory:",
  max_connections: 1, checkout_timeout: 2
)
pool = ActiveRecord::Base.connection_pool
puts "Ruby #{RUBY_VERSION}; Active Record #{ActiveRecord.version}; " \
     "sqlite3 gem #{SQLite3::VERSION}; SQLite #{SQLite3::SQLITE_VERSION}"

def demonstrate(pool, hold_during_pause:)
  ready = Queue.new
  release = Queue.new
  workers = []

  Timeout.timeout(10) do
    workers << Thread.new do
      pool.with_connection do |connection|
        raise "Unexpected query result" unless connection.select_value("SELECT 1") == 1
        if hold_during_pause
          ready << true
          release.pop
        end
      end
      unless hold_during_pause
        ready << true
        release.pop
      end
    end
    ready.pop
    snapshot = pool.stat.slice(:size, :connections, :busy, :idle)
    puts "#{hold_during_pause ? 'inside' : 'outside'} block: #{snapshot}"
    raise "Wrong ownership" unless snapshot[:busy] == (hold_during_pause ? 1 : 0)

    workers << Thread.new do
      begin
        pool.with_connection { |connection| connection.select_value("SELECT 2") }
      rescue ActiveRecord::ConnectionTimeoutError
        :checkout_timeout
      end
    end

    if hold_during_pause
      # Observe the waiter before allowing the holder to leave its block.
      until pool.stat[:waiting] == 1
        raise "Waiter exited before observation" unless workers.last.alive?
        sleep 0.001
      end
      puts "waiting: #{pool.stat[:waiting]}"
    end
    result = workers.last.value
    expected = hold_during_pause ? :checkout_timeout : 2
    raise "Unexpected contender result: #{result.inspect}" unless result == expected
    puts "contender: #{result}"
    if hold_during_pause
      after_timeout = pool.stat.slice(:busy, :waiting)
      raise "Unexpected state after timeout" unless after_timeout == { busy: 1, waiting: 0 }
      puts "after timeout: #{after_timeout}"
    end
  end
ensure
  release << true
  workers.each do |worker|
    unless worker.join(3)
      worker.kill
      worker.join
      raise "Worker did not finish"
    end
  end
end

begin
  demonstrate(pool, hold_during_pause: true)
  demonstrate(pool, hold_during_pause: false)
  pool.with_connection do |connection|
    raise "Pool did not recover" unless connection.select_value("SELECT 3") == 3
  end
  raise "Connection leaked" unless pool.stat[:busy].zero?
  puts "after both runs: busy=#{pool.stat[:busy]}"

  pool.lease_connection
  pool.with_connection { |connection| connection.select_value("SELECT 4") }
  raise "Expected existing lease to remain" unless pool.stat[:busy] == 1
  puts "after block with existing lease: busy=#{pool.stat[:busy]}"
  pool.release_connection
  raise "Lease did not release" unless pool.stat[:busy].zero?
  puts "after explicit release: busy=#{pool.stat[:busy]}"
ensure
  pool.release_connection
  pool.disconnect!
end
