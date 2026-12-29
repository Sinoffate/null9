# 0010: Offer codes from any authenticator app as a second step

**Status:** Proposed, 2026-12-28.

## Context

A password can be guessed, reused or stolen. People can ask for a second step when they sign
in. Two things are hard to change once people use it: what their authenticator apps hold, and
how the server keeps its half of it. A server may have no way to send email, and must run
without any outside service.

## Decision

- **Codes:** TOTP ([RFC 6238](https://www.rfc-editor.org/rfc/rfc6238)) with SHA-1, 6 digits
  and 30 seconds, from a random key of 160 bits. Many authenticator apps ignore any other
  setting. `totp-rs` checks them.
- **Optional:** each person turns it on for their own account. No server can demand it.
- **The key is encrypted in the database** with XChaCha20-Poly1305, from RustCrypto's
  `chacha20poly1305`. The secret for that is in a file of its own, `NULL9_TWO_FACTOR_KEY`, which
  `setup.sh` makes. A hash is not enough, because every check needs the key itself. In the clear,
  a copy of the database would defeat the second step for everyone. The purpose
  `null9 authenticator key v1` and the account id are bound to each encrypted key.
- **Why a secret of its own:** the call signing key is the only other one that would do. Not
  every server has it, and a host can replace it without harm.
- **Recovery codes:** eight, of 80 random bits each, stored as SHA-256 hashes. Each works once.
- **The last way back** is the person who runs the server, with `turn-off-two-factor`.

## What follows

- Whoever loses `secrets/two-factor-key`, or replaces it, makes every authenticator app
  useless on that server. Those people need a recovery code or `turn-off-two-factor`, and then
  turn it on again. So the file has to be backed up, apart from the database.
- Someone who controls the running server has both halves. The second step does not protect
  against them, just as the password does not.
- Another secret or cipher needs a way to read the keys that are there.
- Hardware keys and passkeys can come later as another kind of second step.
