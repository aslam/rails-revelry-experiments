# Why can I read a row while my update waits?

[Finding the Open Transaction Behind a Waiting PostgreSQL Update](https://railsrevelry.substack.com/p/finding-a-postgresql-lock-wait-in-rails)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3 and Active Record 8.1.4.1.
Use a non-root account with `initdb`, `pg_ctl` and `createdb` on PATH. The article used PostgreSQL 19.0. The runner was also tested on PostgreSQL 16.6 on macOS.

```bash
cd database-concurrency
bundle install
sh postgresql-lock-waits/run.sh
```

[`lock-wait.rb`](lock-wait.rb) · [`run.sh`](run.sh)

## What to look for

The [runner](run.sh) starts a temporary PostgreSQL cluster
on a private Unix socket with TCP disabled. It runs [lock-wait.rb](lock-wait.rb),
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

[All experiments](../../README.md)
