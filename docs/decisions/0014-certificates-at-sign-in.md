# 0014: Take certificates on smart cards as a second step, with a signed message of our own

**Status:** Proposed, 2026-12-29.

## Context

Some people have a smart card for work, or use the PIV side of their YubiKey, and want to sign in
with the certificate on it. A card like that can only sign what it is given. Unlike a
[security key](0013-security-keys-at-sign-in.md), it does not know which server the signature is
for.

## Decision

- **The card signs a message that names its use:** Null9's label, what it is for, the server's name,
  the account, the public key and a random challenge. The [server API](../server-api.md#certificates)
  has every byte. The signatures come from reviewed libraries, and only the message is ours. A
  security engineer checks each change of it.
- **Not mutual TLS,** which would be the ready-made way. HTTPS ends at Caddy or at the host's own
  proxy, so Null9 never sees the certificate. Dart's TLS takes a private key only as a file or
  bytes, and a card never gives out its key.
- **One kind of signature for each kind of key,** never negotiated: ECDSA with P-256 or P-384, or
  RSA-PSS. There is no way back to the older PKCS #1 v1.5.
- **Only the public key counts, for one account.** Issuers, end dates and revocation lists would
  need a set of trusted issuers on each server, and tell us nothing that the person adding their own
  card does not know.
- **Only keys in hardware.** The app does not take certificate files. They can be copied, like a
  password.

## What follows

- A server that changes its name makes the certificates on it useless, as with security keys.
- A card that can't make RSA-PSS signatures needs an ECDSA key.
- A new version of the message needs a new label, and both sides at once.
- Someone who loses a card has to remove its certificate from their account. Telling the issuer does
  nothing here.
