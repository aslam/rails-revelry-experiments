# How can an unsaved name survive a request?

[Sessions Are Not Server Memory](https://railsrevelry.substack.com/p/sessions-are-not-server-memory)

## Run from the repository root

Tested with Ruby 3.4.7, Bundler 4.0.3 and Rails 8.1.1.
Uses in-memory SQLite and two mock requests.

```bash
cd sessions
bundle install
bundle exec ruby cookie-serialization/sessions.rb
bundle exec ruby cookie-serialization/checks.rb
```

[`checks.rb`](checks.rb) · [`sessions.rb`](sessions.rb)

## What to look for

Look for `[:json, Hash, "Bravo", "Alpha"]`. The cookie carries the unsaved
name while the database still holds the original. Compare the sizes before
and after loading the association under JSON, hybrid and Marshal.

The [additional checks](checks.rb) assert round trips,
exercise the 4,096-byte guard directly and test missing and rotated tokens
against a fixture. These are new writes with mock requests. They do not
exercise a browser or migration of legacy cookies.

[All experiments](../../README.md)
