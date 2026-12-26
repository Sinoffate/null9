# 0003: Number every change so that apps can catch up

**Status:** Proposed, 2026-12-26

## Context

People lose their connection all the time, above all on phones. When they come back,
they must get every message they missed, in order and only once, without loading
everything again. A deleted message must not live on in a queue.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| A numbered list of changes in PostgreSQL | Nothing lost, no extra software | Changes in one server are saved one at a time |
| A separate message broker | Very high volume | One more program to host, secure and back up |
| Reload after every reconnect | Simplest | Slow on phones, and easy to miss changes |

## Decision

Each server has a counter. Every change takes the next number in the same database
transaction as the change itself, and is listed in the `events` table for 7 days. Apps
remember the last number they saw and ask for what came after it. PostgreSQL's own
notifications tell the program when to look.

## What follows

- The counter locks the server's row for a moment, so numbers have no gaps and follow
  the order in which changes were saved.
- The list holds ids, never message text. Text is read when it is delivered, so
  deleting a message erases it everywhere on the server at once.
- Permissions are checked when an event is delivered, not when it was made.
- The `seq` numbers are part of the interface and of stored read markers, so changing
  this later means changing every app.
- Several copies of the program could share one database, but the rate limits are kept
  in memory and would then count separately in each.

## Sources

- [PostgreSQL NOTIFY](https://www.postgresql.org/docs/current/sql-notify.html)
- [PostgreSQL row locks](https://www.postgresql.org/docs/current/explicit-locking.html)
