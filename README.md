# RailsRevelry Experiments

Runnable reproductions for [RailsRevelry](https://railsrevelry.substack.com) articles.

## Your Transaction Committed. Did the Job Reach the Queue?

[Read the article](https://railsrevelry.substack.com/p/transaction-committed-job-reach-queue).

Requires Ruby 3.4.7. Dependencies are pinned and installed by Bundler on the first run.

```bash
ruby chapter-04/article-24/reproduction.rb separate
ruby chapter-04/article-24/reproduction.rb same
```

The `separate` run demonstrates deferred enqueueing, both sides of a rollback,
and a Solid Queue insert failure after the application transaction commits.
The `same` run shows an immediate queue insert sharing the application transaction.

## The Job Was Enqueued by Older Code

[Read the article](https://railsrevelry.substack.com/p/job-enqueued-by-older-code):
renaming a Rails job without breaking queued work.

Tested with Ruby 3.4.7, Rails 8.1.3, Solid Queue 1.4.0, and SQLite gem 2.9.5.
Install the dependencies once, then run from the repository root:

```bash
gem install rails:8.1.3 solid_queue:1.4.0 sqlite3:2.9.5
ruby chapter-04/article-25/reproduction.rb
```

Each producer and consumer boots in a separate Ruby process. The checks cover
an old payload after a class rename, a compatibility subclass, required versus
optional arguments, and a newer payload reaching older code. A separate Solid
Queue check verifies that a missing job class produces a retained failed
execution without reaching the job's exception handler.

The script uses temporary files and a temporary SQLite database, cleans them up
after the run, and exits unsuccessfully if an assertion fails.

## What `retry_on` Actually Means

Article publication pending. Tested with Ruby 3.4.7 and Active Job 8.1.3.
Install the dependency once, then run from the repository root:

```bash
gem install activejob:8.1.3
ruby chapter-04/article-26/reproduction.rb
```

Five checks cover repeated side effects, retry exhaustion, a terminal block,
a handled `ActiveJob::EnqueueError`, and an escaping adapter error with its
cause chain. The script also checks serialized metadata and retry log output.

It uses the test adapter and simulated effects: no network requests, database,
worker, or real scheduling delay. It does not test Solid Queue persistence.
The script exits unsuccessfully if an assertion fails.

## Why a Background Job Can Run More Than Once

[Read the article](https://railsrevelry.substack.com/p/why-a-background-job-can-run-more-than-once).

Tested with Ruby 3.4.7, Rails 8.1.3, Solid Queue 1.4.0, SQLite gem 2.9.5,
and SQLite 3.53.2. Requires a Unix-like system (macOS or Linux) with `SIGKILL`.
Install the pinned dependencies once, then run from the repository root:

```bash
gem install rails:8.1.3 solid_queue:1.4.0 sqlite3:2.9.5 digest:3.1.0 json:2.19.9
ruby chapter-04/article-27/reproduction.rb
```

The digest and JSON pins preserve the tested dependency combination; see the
comments in the script for the activation and compatibility issues they avoid.

The script commits a receiver effect in a child process, kills that child before
it saves the application receipt, explicitly prunes its Solid Queue claim, and
manually retries the failed execution. It compares an unprotected operation with
one protected by a stable operation key and a unique database index. A final
check enqueues a new job with a different job ID and recovers the original receipt.

Expected output after the version banner:

```text
normal: effects=1 receipt=true finished=true
unprotected after prune: effects=1 receipt=false failed=true ready=false
unprotected after manual retry: effects=2 receipt=true finished=true
protected after prune: effects=1 receipt=false failed=true ready=false
protected after manual retry: effects=1 receipt=true finished=true
protected new job: different_job_id=true effects=1 same_receipt=true
```

Application, queue, and receiver data live in three temporary SQLite databases,
removed when the parent exits normally or through an assertion failure. Only the
child processes created by this script are killed. An assertion failure exits
unsuccessfully.

The receiver effect is a database row: no HTTP requests are sent. This tests
sequential replay after process death, not concurrent workers, supervisor
shutdown, deploy timing, or automatic retry. The article's deploy path is traced
from tagged source. The receiver model does not implement payload-mismatch
rejection or key expiry and is not a production endpoint.

## When Two Background Jobs Target the Same Record

[Read the article](https://railsrevelry.substack.com/p/when-two-background-jobs-target-the-same-record).

Tested with Ruby 3.4.7, Active Record 8.1.3, SQLite gem 2.9.5, and SQLite 3.53.2.
Install the pinned dependencies once, then run from the repository root:

```bash
gem install activerecord:8.1.3 sqlite3:2.9.5 digest:3.1.0
ruby chapter-04/article-28/reproduction.rb
```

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

## Reconstructing a Background Job in Production

Article publication pending. Tested with Ruby 3.4.7, Rails 8.1.3, Solid Queue 1.4.0,
SQLite gem 2.9.5, and SQLite 3.53.2. Install the pinned dependencies once, then
run from the repository root:

```bash
gem install activejob:8.1.3 activerecord:8.1.3 sqlite3:2.9.5 digest:3.1.0
ruby chapter-04/article-29/reproductions/article-29-reproduction.rb
ruby chapter-04/article-29/reproductions/article-29-operation-record.rb
ruby chapter-04/article-29/reproductions/article-29-solid-queue-reproduction.rb
```

The Solid Queue probe installs its own pinned gems through `bundler/inline`,
including `json` 2.19.9 because json 3.0 breaks a parse call on this stack.
`SHA256.json` records checksums of the three scripts.

**Instrumentation probe** (`article-29-reproduction.rb`, test adapter). Handled
retry, `discard_on`, and block-handled retry exhaustion all emit `perform.active_job`
with no escaping exception and log `Performed`. Exhaustion also emits
`retry_stopped`, logs `Stopped retrying`, and runs `after_discard`.

**Operation record** (`article-29-operation-record.rb`, in-memory SQLite and the
test adapter). An export row keeps completed, failed, and unresolved distinct:
retry exhaustion records evidence about the job but leaves the export pending.
Conditional updates stop a late attempt from overwriting a recorded outcome, but
do not establish that outcome is true: when failure is recorded while an attempt
is still writing, the row keeps `failed` and records the conflicting artifact
for reconciliation.

**Solid Queue probe** (`article-29-solid-queue-reproduction.rb`, real queue tables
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
