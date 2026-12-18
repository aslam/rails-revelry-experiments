# Which work repeats after an exception?

[What `retry_on` Actually Means](https://railsrevelry.substack.com/p/what-retry-on-actually-means)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3, Rails 8.1.3 and Solid Queue 1.4.0.
Uses the Active Job test adapter and simulated deliveries.

```bash
cd background-jobs
bundle install
bundle exec ruby retry-on/reproduction.rb
```

[`reproduction.rb`](reproduction.rb)

## What to look for

The first line includes `attempts=1,2 deliveries=2 same_job_id=true`. The
simulated webhook ran twice under the same job ID.

Five checks cover repeated side effects, retry exhaustion, a terminal block,
a handled `ActiveJob::EnqueueError`, and an escaping adapter error with its
cause chain. The script also checks serialized metadata and retry log output.

It uses the test adapter and simulated effects: no network requests, database,
worker, or real scheduling delay. It does not test Solid Queue persistence.
The script exits unsuccessfully if an assertion fails.

[All experiments](../../README.md)
