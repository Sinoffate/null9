# 0023: Link servers with signed statements that the visitor's app carries

**Status:** Proposed, 2026-12-30.

## Context

Two groups, each with its own Null9 server, want to share a channel without second accounts. Once two servers of different versions rely on a format, it is hard to change.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **The channel stays on one server, and the visitor's app brings a signed statement** | Each message is in one place. Calls stay as they are. The servers need no connection | A removal at home can take up to a day to arrive. The other server sees the visitor's address |
| Servers copy messages to each other | Works while one is down. Hides visitors' addresses | Both hold everything. Deleting depends on both. Each server accepts requests from the other. Calls would need a new way to agree on keys |
| The host server asks the home server at each sign-in | Removals count at once | Each server has to be reachable for the other, which one at home or on Tailscale often isn't, and learns each visit |
| An ordinary invite | Nothing to build | A second account for everyone, and nobody notices when someone leaves the other group |

## Decision

- The statement is a JSON Web Token signed with Ed25519, valid for five minutes and once, for one link and one server.
- It names the person with a random id for that link only.
- It gives a sign-in of 24 hours for one channel, of the kind that [guests](0021-guests-without-an-account.md) have.
- The key for it is a secret of its own, `secrets/link-key`.
- Both owners confirm a link, and either can end it.

[Linked servers](../linked-servers.md) has the design.

## What follows

- A change to the statement needs a new `typ`, and servers have to take both for a while.
- Losing `link-key` ends all links. It belongs in backups and on a [spare server](0022-spare-server-with-one-in-charge.md).
- "At once" is true only for the host server. The app says so when a link is made.
