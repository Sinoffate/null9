# 0007: Deleted accounts leave no stand-in

**Status:** Accepted, 2026-12-26, with `security-engineer` on
[issue 168](https://github.com/Sinoffate/null9/issues/168).

## Context

People can delete their account. Messages, reactions and the log refer to the person, and
threads that others replied to have to stay readable.

## Decision

Deleting an account removes its row from the database for good. Its messages become empty
records without an author, so that threads hold together. No empty account is kept, and no
shared "deleted" account takes its place.

## Why

- An empty account would still tie everything the person did together, under one id.
- The database itself then makes sure that nothing refers to the person any more.

## What follows

- Nobody can bring an account or its messages back, except from a backup.
- A message can now lack an author, and everything that reads messages has to allow it. The
  database accepts that only for deleted messages.
- A ban goes with the account. Coming back still takes a new invite.
- Each new column in the database has to be put on a list in `server/tests/api/deletion.rs`
  that says what deleting an account does to it.
