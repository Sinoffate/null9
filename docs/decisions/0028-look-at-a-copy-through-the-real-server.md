# 0028: Look at a copy only through the real server

**Status:** Proposed, 2026-12-31. The project owner approved the feature. This is how we suggest to build it, if checking that an update starts isn't enough.

## Context

A host wants to look around in a new version with their own data, before the update. That means a second server with real data for two hours. If it could be reached like the first, a hole in the new version would be a hole in the group's data. And [security keys](../security-model.md#security-keys)
are bound to the server's name, so they wouldn't work at another address.

## Decision

- **The copy has no network.** It listens on a socket in a folder that only the real server shares.
- **The real server passes on what the host's app asks,** after it checked the sign-in and the right to host, and says which account it is. The app never sends the copy a token.
- **The copy can only read,** by a role in its database, and holds no passwords, sign-ins, private messages or keys.
- **The helper still gets empty files only.** One more means "make a copy", another "stop".

[Looking around in a copy](../look-around.md) has the design.

## Other ways we looked at

- **A code for one use, and an address of its own through the web proxy.** Our first idea. The new version would then answer strangers, if only to refuse them. The code would have to go from the helper through the server to the app and the copy, and still not say whose it is.
- **Signing in to the copy.** That needs everyone's password hashes in it, and security keys don't work at another address.
- **Another port, reached only in the host's own network.** Many hosts rent their server. It would also need a certificate.
- **Made-up data instead of a copy.** It would find little. What breaks is mostly in a group's own data.

## What follows

- The real server gets one address that passes requests on, and only the version from before the update runs that code.
- The Null9 server gets a mode for looking, in which it believes who the real server names. That is the part to review first.
- Every new table and column has to be sorted: is it in the copy or not? Without an answer it stays out.
