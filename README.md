# RailsRevelry Experiments

Two jobs read a balance of 100 credits. One adds 10, the other adds 20, and both
saves succeed. Why does the account end up with 120 credits?

These are the Ruby programs I use to investigate questions like this for
[RailsRevelry](https://railsrevelry.substack.com). Pick an experiment, run it
locally, then change one thing and compare the output.

## Try the lost update first

Use Ruby 3.4.7 and Bundler 4.0.3. From the repository root, run:

```bash
cd background-jobs
bundle install
bundle exec ruby lost-updates/reproduction.rb
```

Look for `credits=120; intended=130`. Both objects started at 100. The second
save wrote 120 over the first save’s 110. Compare the next lines to see how
SQL increments and optimistic locking handle the same two changes.

## Choose an experiment

Each link opens the instructions, expected results and limits of one experiment.
Start from the repository root each time. Bundler selects the lockfile in the
topic directory. Running plain `ruby` can mix incompatible gem versions.

### Sessions

- [How can an unsaved name survive a request?](sessions/cookie-serialization/)

### Background jobs

- [Can a job survive a rolled-back order?](background-jobs/transaction-and-enqueue/)
- [What happens to queued jobs when you rename a class?](background-jobs/job-class-renaming/)
- [Which work repeats after an exception?](background-jobs/retry-on/)
- [What if a worker dies after the receiver acts?](background-jobs/duplicate-execution/)
- [How can two successful saves lose an update?](background-jobs/lost-updates/)
- [The job finished. Did the export?](background-jobs/job-reconstruction/)

### Database concurrency

- [Why is a worker waiting before it sends any SQL?](database-concurrency/connection-pool/)
- [Why can I read a row while my update waits?](database-concurrency/postgresql-lock-waits/)

## Further reading

[Browse RailsRevelry by topic](https://railsrevelry.substack.com/p/a-map-of-railsrevelry)
or get the [six-page debugging field guide](https://railsrevelry.substack.com/p/rails-debugging-field-guide)
with a free subscription. I publish a new article every other Sunday morning.
