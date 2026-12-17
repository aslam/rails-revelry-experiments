# RailsRevelry Experiments

Two jobs read a balance of 100 credits. One adds 10, the other adds 20, and both
saves succeed. Why does the account end up with 120 credits?

These are the Ruby programs I use to investigate questions like this for
[RailsRevelry](https://railsrevelry.substack.com). Pick an experiment, run it
locally, then change one thing and compare the output.

## Setup

From the repository root, use Ruby 3.4.7 and Bundler 4.0.3. On a fresh checkout:

```bash
gem install bundler -v 4.0.3
bundle _4.0.3_ install
BUNDLE_GEMFILE=chapter-02/Gemfile bundle _4.0.3_ install
BUNDLE_GEMFILE=chapter-05/Gemfile bundle _4.0.3_ install
```

Run the commands below from the same directory. Use `bundle exec` even if you
already have Rails installed. It selects the versions in [Gemfile.lock](Gemfile.lock)
for these experiments and their Ruby subprocesses. Running plain `ruby` can mix
Active Support versions or load JSON 3, which breaks JSON decoding on this stack.

The root bundle covers background jobs with Rails 8.1.3 and Solid Queue 1.4.0.
The [Chapter 5 bundle](chapter-05/Gemfile.lock) uses Active Record 8.1.4.1,
sqlite3 2.10.2 and pg 1.7.1. The lock-wait example also needs PostgreSQL tools.
All experiments use disposable databases or simulated effects. You can leave your
Rails app and its workers stopped. The process-death experiment requires macOS
or Linux and kills a child process it creates.

## Try the lost update first

```bash
bundle exec ruby chapter-04/article-28/reproduction.rb
```

Look for `unprotected: both saves succeeded; credits=120; intended=130`.
Both objects started at 100. The second save wrote 120 over the first save’s
110. Run through the remaining output to see how a database increment and
optimistic locking handle the same two changes.

## Choose a question

| What are you investigating? | Run the experiment |
| --- | --- |
| How can an unsaved name survive a request? | [Cookie sessions](#cookie-sessions) |
| Can a job survive a rolled-back order? | [Transactions and queues](#transactions-and-queues) |
| What happens to queued jobs when you rename a class? | [Old payloads](#old-payloads) |
| Which work repeats after an exception? | [Retries](#retries) |
| What if a worker dies after the receiver acts? | [Process death](#process-death) |
| How can two successful saves lose an update? | [Lost updates](#lost-updates) |
| The job finished. Did the export? | [Reconstructing an export](#reconstructing-an-export) |
| Why is a worker waiting before it sends any SQL? | [Connection checkout](#connection-checkout) |
| Why can I read a row while my update waits? | [PostgreSQL lock waits](#postgresql-lock-waits) |

## Cookie sessions

[Sessions Are Not Server Memory](https://railsrevelry.substack.com/p/sessions-are-not-server-memory)

The [two-request example](chapter-02/article-09/sessions.rb) uses Rails 8.1.1,
encrypted CookieStore middleware and in-memory SQLite. Run it from the repository root.

```bash
BUNDLE_GEMFILE=chapter-02/Gemfile bundle exec ruby chapter-02/article-09/sessions.rb
BUNDLE_GEMFILE=chapter-02/Gemfile bundle exec ruby chapter-02/article-09/checks.rb
```

Look for `[:json, Hash, "Bravo", "Alpha"]`. The cookie carries the unsaved
name while the database still holds the original. Compare the sizes before
and after loading the association under JSON, hybrid and Marshal.

The [additional checks](chapter-02/article-09/checks.rb) assert round trips,
exercise the 4,096-byte guard directly and test missing and rotated tokens
against a fixture. These are new writes with mock requests. They do not
exercise a browser or migration of legacy cookies.

## Transactions and queues

[Your Transaction Committed. Did the Job Reach the Queue?](https://railsrevelry.substack.com/p/transaction-committed-job-reach-queue)

[`reproduction.rb`](chapter-04/article-24/reproduction.rb)

```bash
bundle exec ruby chapter-04/article-24/reproduction.rb separate
bundle exec ruby chapter-04/article-24/reproduction.rb same
```

Compare the `after_immediate_rollback` lines. With separate databases the order
rolls back and the job survives (`queue_job_delta=1`). When the queue insert
shares the transaction, both roll back (`queue_job_delta=0`). Deferring the
enqueue leaves no extra job in either run.

The separate run deliberately drops a temporary queue table. The resulting
`SolidQueue::Job::EnqueueError` shows an order can commit even when enqueueing
fails. These runs inspect database rows. They do not start a worker.

## Old payloads

[The Job Was Enqueued by Older Code](https://railsrevelry.substack.com/p/job-enqueued-by-older-code)

[`reproduction.rb`](chapter-04/article-25/reproduction.rb)

```bash
bundle exec ruby chapter-04/article-25/reproduction.rb
```

Look for `consumer=missing` with `ActiveJob::UnknownJobClassError`, then
`consumer=shim` with `error=`. The script simulates releases in separate
processes using the same installed Rails version.

Each producer and consumer boots in a separate Ruby process. The checks cover
an old payload after a class rename, a compatibility subclass, required versus
optional arguments, and a newer payload reaching older code. A separate Solid
Queue check verifies that a missing job class produces a retained failed
execution without reaching the job's exception handler.

The script uses temporary files and a temporary SQLite database, cleans them up
after the run, and exits unsuccessfully if an assertion fails.

## Retries

[What `retry_on` Actually Means](https://railsrevelry.substack.com/p/what-retry-on-actually-means)

[`reproduction.rb`](chapter-04/article-26/reproduction.rb)

```bash
bundle exec ruby chapter-04/article-26/reproduction.rb
```

The first line includes `attempts=1,2 deliveries=2 same_job_id=true`. The
simulated webhook ran twice under the same job ID.

Five checks cover repeated side effects, retry exhaustion, a terminal block,
a handled `ActiveJob::EnqueueError`, and an escaping adapter error with its
cause chain. The script also checks serialized metadata and retry log output.

It uses the test adapter and simulated effects: no network requests, database,
worker, or real scheduling delay. It does not test Solid Queue persistence.
The script exits unsuccessfully if an assertion fails.

## Process death

[Why a Background Job Can Run More Than Once](https://railsrevelry.substack.com/p/why-a-background-job-can-run-more-than-once)

[`reproduction.rb`](chapter-04/article-27/reproduction.rb)

```bash
bundle exec ruby chapter-04/article-27/reproduction.rb
```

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

## Lost updates

[When Two Background Jobs Target the Same Record](https://railsrevelry.substack.com/p/when-two-background-jobs-target-the-same-record)

[`reproduction.rb`](chapter-04/article-28/reproduction.rb)

```bash
bundle exec ruby chapter-04/article-28/reproduction.rb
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

## Reconstructing an export

[Reconstructing a Background Job in Production](https://railsrevelry.substack.com/p/reconstructing-a-background-job-in-production)

[`article-29-reproduction.rb`](chapter-04/article-29/reproductions/article-29-reproduction.rb) · [`article-29-operation-record.rb`](chapter-04/article-29/reproductions/article-29-operation-record.rb) · [`article-29-solid-queue-reproduction.rb`](chapter-04/article-29/reproductions/article-29-solid-queue-reproduction.rb)

```bash
bundle exec ruby chapter-04/article-29/reproductions/article-29-reproduction.rb
bundle exec ruby chapter-04/article-29/reproductions/article-29-operation-record.rb
bundle exec ruby chapter-04/article-29/reproductions/article-29-solid-queue-reproduction.rb
```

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

## Connection checkout

[What an Active Record Connection Pool Actually Controls](https://railsrevelry.substack.com/p/what-an-active-record-connection-pool-actually-controls)

Run the [checkout experiment](chapter-05/article-30/article-30-reproduction.rb)
and the [model query experiment](chapter-05/article-30/article-30-model-query-reproduction.rb)
from the repository root. Both use in-memory SQLite.

```bash
BUNDLE_GEMFILE=chapter-05/Gemfile bundle exec ruby chapter-05/article-30/article-30-reproduction.rb
BUNDLE_GEMFILE=chapter-05/Gemfile bundle exec ruby chapter-05/article-30/article-30-model-query-reproduction.rb
```

The first program pauses a thread while it holds the only connection. Look for
`contender: checkout_timeout`. Move the pause outside the checkout block and
the second thread returns `contender: 2`.

The second program prints `busy=0` after an ordinary find and `busy=1` when
the caller already holds a lease. It tells you who still owns the connection.
It cannot tell you how large your production pool should be.

## PostgreSQL lock waits

[Finding the Open Transaction Behind a Waiting PostgreSQL Update](https://railsrevelry.substack.com/p/finding-a-postgresql-lock-wait-in-rails)

Use a non-root account with PostgreSQL’s `initdb`, `pg_ctl` and `createdb`
on your PATH. The article used PostgreSQL 19.0. This checkout also passed
on PostgreSQL 16.6 on macOS.

```bash
sh chapter-05/article-31/run.sh
```

The [runner](chapter-05/article-31/run.sh) starts a temporary PostgreSQL cluster
on a private Unix socket with TCP disabled. It runs [lock_wait.rb](chapter-05/article-31/lock_wait.rb),
stops the cluster and removes the temporary directory.

Both Rails connections are checked out. One writer waits on the other’s open
transaction. A third connection observes the wait and reads the row.

```text
writer: active / Lock / transactionid
blocker: idle in transaction / transaction age 00:00:00.004213
blocker's last statement: SELECT count(*) FROM exports
Rails connections checked out: 2
plain SELECT during wait: queued
after commit and waiting UPDATE: finished
```

The transaction age varies. The earlier update took the lock. The count was
the last statement the blocker ran. This experiment reproduces the database
wait and leaves Rails query tagging to the article.

## Further reading

[Browse RailsRevelry by topic](https://railsrevelry.substack.com/p/a-map-of-railsrevelry)
or get the [six-page debugging field guide](https://railsrevelry.substack.com/p/rails-debugging-field-guide)
with a free subscription. I publish a new article every other Sunday morning.
