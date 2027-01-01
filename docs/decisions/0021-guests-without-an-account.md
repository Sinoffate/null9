# 0021: Keep guests apart from accounts

**Status:** Proposed, 2026-12-30.

## Context

Someone without an account should be able to join one call for one evening. The server was built for members: almost every
address takes a signed-in person and then looks up what they may do.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **Tables and a kind of token of their own** | Closed to guests unless opened on purpose. A forgotten place says no | Calls and live updates need a second way in |
| An account with a mark, without a password | Little new code | Open unless closed. Each feature, also each later one, has to think of guests |
| A role with few permissions | Nothing new at all | Guests would be members: in the list, with friends, private messages and profiles, which no role turns off |
| A link that works in a browser | Nothing to install | The server hands out the page, so a dishonest one could listen |

## Decision

- Guests have their own tables and tokens. The check for signed-in people never accepts one.
- A pass is for one voice channel, ends after 24 hours at most, and never outlives the rights of whoever made it.
- A guest's device joins the encryption group like any other, with a key for that pass alone.
- When the pass ends, everything about the guest is deleted.

[Guests](../guests.md) has the design.

## What follows

- Code for calls has to handle two kinds of people. A shared type for "someone who may be in this call" keeps that in one place.
- Whatever guests should get later, such as writing, has to be opened for them and added to the list.
- Visitors from [linked servers](0023-linked-servers-with-signed-statements.md) use the same way in.
- A test keeps the list of open addresses. Adding to it needs a security review.
