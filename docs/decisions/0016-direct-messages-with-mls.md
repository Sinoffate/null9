# 0016: Encrypt direct messages with MLS, one line for each conversation

**Status:** Proposed, 2026-12-30.

## Context

The project owner decided that only the people in a direct message can read it. Calls use MLS
already ([0002](0002-call-keys-with-mls.md)), but in a call everyone is there at the same time.
Here people are offline for days, have several devices, and want to keep and search their history.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| **MLS through OpenMLS,** as in calls | Made for people who are offline. Everyone agrees on who can read. One library, one device key and one way to verify people for calls and messages | The server must keep everything in order. Groups live long, so their state must survive crashes |
| Olm, through vodozemac 0.12 (Apache 2.0) | Proven in Matrix. No order needed for two devices | Each pair of devices has a channel of its own, so who is in a group is for us to design, and that is where hidden readers get in. A second library with other keys |
| libsignal | The best known, and ready for quantum computers | AGPL 3.0, which our licence rules don't allow. Same gap for groups |
| One key for each conversation, wrapped for each device | Simple. New devices could read old messages | One leaked key opens everything. We would have to design it ourselves |

## Decision

- **MLS with the library, cipher suite, device key and server key of calls.** One group for each
  conversation, whose members are devices. Commits are readable for the server, messages are not.
- **One numbered line for each conversation,** with proposals, commits and messages. The server takes only
  what fits the current epoch. Apps keep no keys of earlier epochs.
- **A person's devices vouch for each other.** They have an MLS group of their own. A new device is
  approved from an old one by comparing a code. Without that, everyone sees that nobody
  vouched for it, and their apps send nothing until they decide. Being vouched for never counts as "Verified".
- **People sign who comes and goes.** Leaving, and taking someone out, are signed by the person who does it.
  The server proposes only the removal of devices that have no sign-in any more or asked to be put back.
- **History lives on the devices.** The server deletes a message once every device has it, and after 30
  days at the latest. A new device starts empty, or gets a copy from another device of the same person.
- **A locked backup** on the server, for those who turn it on. The project owner chose this on 2026-12-30. Its key comes from a
  random code of 160 bits through HKDF-SHA256, so nobody but its owner can open it.
- **SQLCipher** seals the file on the device, with the storage that OpenMLS has for SQLite.
- **Files** are sealed with AES-256-GCM in the STREAM construction, with a new key for each file.
- **Fixed names:** the label `null9 direct person code v1` for the code between two people,
  `null9 own device code v1` for the one between one's own devices, and `v: 1` in
  each message. For the backup: `null9 backup v1`, `null9 backup index v1` and `null9 backup part v1`. The codes are made as in [0008](0008-saved-device-key-and-person-code.md).

## What follows

- Someone who loses their only device and has no backup code loses their private messages.
- With a locked backup, one code opens old messages whose keys the devices have deleted. That is why it is a choice, and
  why the code is random and long.
- The server can't search, filter, moderate or prove private messages.
- It still sees who writes to whom and when.
- The state that OpenMLS writes becomes something we have to be able to read after each upgrade.
  A test keeps a file of each release. If a new version can't read one, the devices
  have to be put back into their groups, and the history stays.
- A new cipher suite, for example against quantum computers, needs a new group in each conversation, and
  no new design.
- New libraries, to be checked again in the pull request that adds them:

| Library | Licence | Notes |
| --- | --- | --- |
| `openmls_sqlite_storage` 0.4.0 | MIT | Part of OpenMLS. We found no word on whether the audit of 2026 covers it. Brings in `rusqlite` 0.41 and `refinery` |
| SQLCipher 4.19 or newer, through `rusqlite` | BSD 3-Clause style. The app must show its notice | The Rust package with its source, `sqlcipher-src`, comes from one person and not from the makers. Compare the source with the makers' own release each time, or build from that |
| OpenSSL, for SQLCipher only | Apache 2.0 | 4.6 MB. The same package also has libtomcrypt from 2018, which must stay off |
| `aead-stream` 0.6.0 | MIT or Apache 2.0 | By RustCrypto. `aes-gcm` 0.11.1 and `hkdf` 0.13.0 are in the call keys already |

## Sources

- [RFC 9420, MLS](https://www.rfc-editor.org/rfc/rfc9420.html) and
  [RFC 9750, MLS architecture](https://www.rfc-editor.org/rfc/rfc9750.html), which describes key
  packages for people who are offline, last resort packages and the order of commits
- [MLS with ML-KEM](https://datatracker.ietf.org/doc/draft-ietf-mls-pq-ciphersuites/), draft 09 of
  23 December 2026, not a standard yet
- [Matrix on reported issues in vodozemac](https://matrix.org/blog/2026/02/analysis-of-reported-issues-in-vodozemac/)
- [SQLCipher's licence](https://www.zetetic.net/sqlcipher/license)
