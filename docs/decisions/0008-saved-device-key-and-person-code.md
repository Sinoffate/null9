# 0008: Fix the saved device key and the person code

**Status:** Proposed, 2026-12-26.

## Context

Two people can verify each other once, instead of in every call. Two things for that are
hard to change after a release:

- **The saved device key.** If a later version can't read it, everyone gets a new device key,
  and everyone who verified them has to do it again.
- **The person code.** Two people see the same code only if both apps make it the same way.

## Decision

- **Saved device key:** the bytes that `openmls_basic_credential` 0.7 writes for a
  `SignatureKeyPair`. For Ed25519 they are 68 bytes: the private half with its length first,
  the public half in the same way, and the number of the signature scheme. The app keeps
  them as text, next to the server and the account that they belong to. No sign-in is part
  of it, because the key stays when only the server ends a sign-in.
- **Person code:** twelve groups of five digits from 60 bytes of the MLS exporter, with the
  label `null9 person code v1`. The context is the entries of both devices, the smaller one
  first. An entry is the user id, the session id and the device key as raw bytes, 64 in all.
- **Why twelve groups:** the call code has six and counts for one call. What people confirm
  with the person code lasts, so someone in between would have far longer to look for two
  codes that match.
- **When it is deleted:** only when the person signs out or deletes the account in the app, or
  empties the key store. If a server could do it, a dishonest one could make people verify a
  device so often that they stop looking closely.

## What follows

- Tests hold a saved key, the bytes of an entry, and the way digits are made. If an upgrade
  of OpenMLS changes one of them, a test fails.
- A new format for the saved key must still read this one.
- A change to the person code needs a new label and a new version of the app on both sides.
  Until both have it, those two people see different codes. Whoever is verified stays so,
  because the app remembers device keys and not codes.
- A lost device keeps its key when its sign-in is ended from elsewhere. Others have to remove
  it from their lists.
