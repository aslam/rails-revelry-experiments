# The job finished. Did the export?

[Reconstructing a Background Job in Production](https://railsrevelry.substack.com/p/reconstructing-a-background-job-in-production)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3, Rails 8.1.3 and Solid Queue 1.4.0.
Uses in-memory and temporary SQLite databases. No queue service is required.

```bash
cd background-jobs
bundle install
bundle exec ruby job-reconstruction/instrumentation.rb
bundle exec ruby job-reconstruction/operation-record.rb
bundle exec ruby job-reconstruction/solid-queue.rb
```

[`instrumentation.rb`](instrumentation.rb) · [`operation-record.rb`](operation-record.rb) · [`solid-queue.rb`](solid-queue.rb)

## What to look for

`SHA256.json` records checksums of the three scripts.

**Instrumentation probe** (`instrumentation.rb`, test adapter). Handled
retry, `discard_on`, and block-handled retry exhaustion all emit `perform.active_job`
with no escaping exception and log `Performed`. Exhaustion also emits
`retry_stopped`, logs `Stopped retrying`, and runs `after_discard`.

**Operation record** (`operation-record.rb`, in-memory SQLite and the
test adapter). An export row keeps completed, failed, and unresolved distinct:
retry exhaustion records evidence about the job but leaves the export pending.
Conditional updates stop a late attempt from overwriting a recorded outcome, but
do not establish that outcome is true: when failure is recorded while an attempt
is still writing, the row keeps `failed` and records the conflicting artifact
for reconciliation.

**Solid Queue probe** (`solid-queue.rb`, real queue tables
in a temporary SQLite file). Workers are driven in-process through Solid Queue's
claim, perform, and dispatch paths; time moves with `TimeHelpers`. A retry keeps
the Active Job ID but creates a new backend row, so `provider_job_id` changes.
Block-handled exhaustion finishes both rows without a failed execution; the same
policy without a block leaves one. After 25 hours, `clear_finished_in_batches`
removes the finished rows and keeps the failed one.

Each script ends with a `PASS:` line and exits unsuccessfully if an assertion
fails. Interleavings are forced deterministically, not raced. No supervisor,
polling, recurring scheduler, network, or real storage is exercised; the cleanup
check runs the command the generated `recurring.yml` schedules.

[All experiments](../../README.md)
