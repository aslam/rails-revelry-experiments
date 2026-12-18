# What if a worker dies after the receiver acts?

[Why a Background Job Can Run More Than Once](https://railsrevelry.substack.com/p/why-a-background-job-can-run-more-than-once)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3, Rails 8.1.3 and Solid Queue 1.4.0.
Requires macOS or Linux with SIGKILL. The script terminates only its own worker subprocesses.

```bash
cd background-jobs
bundle install
bundle exec ruby duplicate-execution/reproduction.rb
```

[`reproduction.rb`](reproduction.rb)

## What to look for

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

[All experiments](../../README.md)
