# frozen_string_literal: true

gem "activerecord", "8.1.4.1"
require "active_record"
require "sqlite3"

ActiveRecord::Base.establish_connection(
  adapter: "sqlite3", database: ":memory:", max_connections: 1
)
pool = ActiveRecord::Base.connection_pool
class Export < ActiveRecord::Base; end

def check_busy(pool, label, expected)
  busy = pool.stat.fetch(:busy)
  puts "#{label}: busy=#{busy}"
  raise "Expected busy=#{expected}, got #{busy}" unless busy == expected
end

begin
  pool.with_connection do |connection|
    connection.create_table(:exports) { |table| table.string :name }
    connection.execute("INSERT INTO exports (id, name) VALUES (1, 'report')")
  end
  check_busy(pool, "before query", 0)

  Export.uncached do
    raise "Wrong record" unless Export.find(1).name == "report"
    check_busy(pool, "after ordinary find", 0)

    pool.with_connection do
      raise "Wrong record" unless Export.find(1).name == "report"
      check_busy(pool, "after find inside outer block", 1)
    end
    check_busy(pool, "after outer block", 0)

    pool.lease_connection
    raise "Wrong record" unless Export.find(1).name == "report"
    check_busy(pool, "after find with existing lease", 1)
    pool.release_connection
    check_busy(pool, "after explicit release", 0)

    ActiveRecord::Base.connection.select_value("SELECT 1")
    check_busy(pool, "after Base.connection", 1)
    pool.release_connection

    pool.with_connection do
      Export.find(1)
      ActiveRecord::Base.connection
    end
    check_busy(pool, "after block calling Base.connection", 1)
    pool.release_connection
    check_busy(pool, "after releasing Base.connection lease", 0)
  end
ensure
  pool.release_connection
  pool.disconnect!
end
