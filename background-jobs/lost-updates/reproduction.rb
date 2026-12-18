# frozen_string_literal: true

# Article: https://railsrevelry.substack.com/p/when-two-background-jobs-target-the-same-record
# From background-jobs: bundle exec ruby lost-updates/reproduction.rb
# Deterministic database interleaving; no queue or worker scheduler is exercised.
gem "activerecord", "8.1.3"
gem "digest", "3.1.0"
gem "sqlite3", "2.9.5"
require "active_record"
require "sqlite3"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table(:accounts) { |t| t.integer :credits, null: false }
  create_table(:versioned_accounts) do |t|
    t.integer :credits, null: false
    t.integer :lock_version, null: false, default: 0
  end
end

class Account < ActiveRecord::Base; end
class VersionedAccount < ActiveRecord::Base; end

account = Account.create!(credits: 100)
first = Account.find(account.id)
second = Account.find(account.id)
first.update!(credits: first.credits + 10)
second.update!(credits: second.credits + 20)
raise "Expected a lost update" unless account.reload.credits == 120
puts "unprotected: both saves succeeded; credits=#{account.credits}; intended=130"

account = Account.create!(credits: 100)
raise "First account update missing" unless Account.increment_counter(:credits, account.id, by: 10) == 1
raise "Second account update missing" unless Account.increment_counter(:credits, account.id, by: 20) == 1
raise "Expected both atomic increments" unless account.reload.credits == 130
puts "database increments: credits=#{account.credits}"

missing_id = account.id
account.destroy!
begin
  affected = Account.increment_counter(:credits, missing_id, by: 10)
  raise ActiveRecord::RecordNotFound unless affected == 1
  raise "Expected missing account rejection"
rescue ActiveRecord::RecordNotFound
  puts "database increment: missing account rejected"
end

account = VersionedAccount.create!(credits: 100)
first = VersionedAccount.find(account.id)
second = VersionedAccount.find(account.id)
first.update!(credits: first.credits + 10)
begin
  second.update!(credits: second.credits + 20)
  raise "Expected stale write rejection"
rescue ActiveRecord::StaleObjectError
  raise "First write was not retained" unless account.reload.credits == 110
  puts "versioned: second save rejected; credits=#{account.credits}; version=#{account.lock_version}"
end

# Reapplying the delta is valid for this database-only example, not every job.
second.reload
second.update!(credits: second.credits + 20)
raise "Expected both deltas after reload" unless account.reload.credits == 130
puts "versioned after explicit reload and recomputation: credits=#{account.credits}"
puts "Ruby #{RUBY_VERSION}; Active Record #{ActiveRecord.version}; SQLite #{SQLite3::SQLITE_VERSION}"
