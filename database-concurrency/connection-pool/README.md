# Why is a worker waiting before it sends any SQL?

[What an Active Record Connection Pool Actually Controls](https://railsrevelry.substack.com/p/what-an-active-record-connection-pool-actually-controls)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3 and Active Record 8.1.4.1.
Both programs use in-memory SQLite.

```bash
cd database-concurrency
bundle install
bundle exec ruby connection-pool/checkout-timeout.rb
bundle exec ruby connection-pool/connection-leases.rb
```

[`checkout-timeout.rb`](checkout-timeout.rb) · [`connection-leases.rb`](connection-leases.rb)

## What to look for

The first program pauses a thread while it holds the only connection. Look for
`contender: checkout_timeout`. Move the pause outside the checkout block and
the second thread returns `contender: 2`.

The second program prints `busy=0` after an ordinary find and `busy=1` when
the caller already holds a lease. It tells you who still owns the connection.
It cannot tell you how large your production pool should be.

[All experiments](../../README.md)
