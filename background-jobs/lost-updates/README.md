# How can two successful saves lose an update?

[When Two Background Jobs Target the Same Record](https://railsrevelry.substack.com/p/when-two-background-jobs-target-the-same-record)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3, Rails 8.1.3 and Solid Queue 1.4.0.
Uses in-memory SQLite. No worker process is required.

```bash
cd background-jobs
bundle install
bundle exec ruby lost-updates/reproduction.rb
```

[`reproduction.rb`](reproduction.rb)

## What to look for

The script imposes a read/read/write/write sequence using separate Active Record
objects. It compares an unprotected update with SQL increments and optimistic
locking, including a missing-record check and an explicit reload and recomputation
after a stale save is rejected.

Expected output before the version line:

```text
unprotected: both saves succeeded; credits=120; intended=130
database increments: credits=130
database increment: missing account rejected
versioned: second save rejected; credits=110; version=1
versioned after explicit reload and recomputation: credits=130
```

It uses an in-memory SQLite database and exits unsuccessfully if an assertion
fails. It does not run concurrent workers, exercise Solid Queue concurrency
controls, or test `with_lock` row-lock waiting. The article's queue behavior is
traced from Solid Queue 1.4.0 source.

[All experiments](../../README.md)
