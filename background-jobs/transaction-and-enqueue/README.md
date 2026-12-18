# Can a job survive a rolled-back order?

[Your Transaction Committed. Did the Job Reach the Queue?](https://railsrevelry.substack.com/p/transaction-committed-job-reach-queue)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3, Rails 8.1.3 and Solid Queue 1.4.0.
Uses temporary SQLite databases. The queue table dropped during the test belongs to the experiment.

```bash
cd background-jobs
bundle install
bundle exec ruby transaction-and-enqueue/reproduction.rb separate
bundle exec ruby transaction-and-enqueue/reproduction.rb same
```

[`reproduction.rb`](reproduction.rb)

## What to look for

Compare the `after_immediate_rollback` lines. With separate databases the order
rolls back and the job survives (`queue_job_delta=1`). When the queue insert
shares the transaction, both roll back (`queue_job_delta=0`). Deferring the
enqueue leaves no extra job in either run.

The separate run deliberately drops a temporary queue table. The resulting
`SolidQueue::Job::EnqueueError` shows an order can commit even when enqueueing
fails. These runs inspect database rows. They do not start a worker.

[All experiments](../../README.md)
