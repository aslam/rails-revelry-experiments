# What happens to queued jobs when you rename a class?

[The Job Was Enqueued by Older Code](https://railsrevelry.substack.com/p/job-enqueued-by-older-code)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3, Rails 8.1.3 and Solid Queue 1.4.0.
Uses separate Ruby processes and temporary SQLite storage.

```bash
cd background-jobs
bundle install
bundle exec ruby job-class-renaming/reproduction.rb
```

[`reproduction.rb`](reproduction.rb)

## What to look for

Look for `consumer=missing` with `ActiveJob::UnknownJobClassError`, then
`consumer=shim` with `error=`. The script simulates releases in separate
processes using the same installed Rails version.

The checks cover
an old payload after a class rename, a compatibility subclass, required versus
optional arguments, and a newer payload reaching older code. A separate Solid
Queue check verifies that a missing job class produces a retained failed
execution without reaching the job's exception handler.

The script uses temporary files and a temporary SQLite database, cleans them up
after the run, and exits unsuccessfully if an assertion fails.

[All experiments](../../README.md)
