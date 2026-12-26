# Architecture

This is the proposed design, and step 2 of the [roadmap](roadmap.md) tests it. A first
version of the Null9 server is in `server/`, the library for call keys is in
`call-keys/`, and the server's
[interface](server-api.md) is documented. A [test client](../app/README.md) is in `app/`.

| Part | Job | Proposed technology |
| --- | --- | --- |
| App | Everything the user sees, plus audio and screen capture | Flutter |
| Media server | Relays encrypted voice, video and screen sharing | LiveKit |
| Null9 server | Accounts, channels, permissions, messages, call access | Rust |
| Database | Stores everything except media | PostgreSQL |

## How a call works

1. The app signs in to the Null9 server and asks to join a voice channel.
2. The Null9 server checks permission and returns a short-lived access token.
3. The app connects to the media server with that token.
4. The people in the call agree on [encryption keys](call-keys.md) that the server
   never sees. The Null9 server passes the key messages between them.
5. The media server passes encrypted audio and video between them.

## Rules for the design

- The app reaches the media server through one small interface of our own, so
  that LiveKit can be replaced.
- All parts run on one Linux machine for a small group. Larger setups may split
  them, but must not need to.
- Apps catch up on whatever they missed while disconnected
  ([decision 0003](decisions/0003-number-every-change.md)).
- Losing the Null9 server must not cut off a call already in progress.

## Open questions

- How should people share screens under Wayland on Linux? LiveKit's Flutter kit asks for
  permission twice and crashes when it lists windows
  ([#7](https://github.com/Sinoffate/null9/issues/7)).
- Can Opus 1.6 features be used through LiveKit's media library?
