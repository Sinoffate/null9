# 0002: Agree call keys with MLS, using OpenMLS

**Status:** Proposed, 2026-12-26. Building it in step 2 confirms or replaces it.

## Context

LiveKit encrypts voice and video but leaves the keys to us. The people in a call
need keys that the servers never see, new keys whenever someone joins or leaves, and
a way to notice a hidden listener. We must not invent cryptography.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| One shared key per call, handed out by the Null9 server | Very simple, and LiveKit's own example | The server can listen. Ruled out |
| A passphrase people type in | No server involved | Weak, awkward, and everyone who ever knew it can listen |
| Send keys to each person over a pairwise encrypted channel | Well understood | We would have to design who is in the group ourselves, which is where hidden listeners get in |
| MLS, the internet standard for group keys (RFC 9420) | Everyone agrees on keys and on the member list together, and Discord uses it for calls | More moving parts, and the Null9 server must keep messages in order |

## Decision

- **Protocol:** MLS, following the published design of Discord's DAVE protocol where
  it fits. We do not copy its media format, because LiveKit already has one.
- **Library:** OpenMLS 0.10.0 with its RustCrypto provider, in one Rust library used
  by the app on every platform, and by the Null9 server for the public side only.
- **Cipher suite:** `MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519`, the one every MLS
  library must support.
- **Media:** LiveKit's own frame encryption (AES-128-GCM) with a separate key for each
  sender.

[Call keys](../call-keys.md) describes how it works and what step 2 builds.

## Why OpenMLS

| Library | Licence | Review and upkeep |
| --- | --- | --- |
| **OpenMLS** | MIT | Outside audit by SRLabs, finished March 2026: 8 findings, 1 high. Last released 2026-12-22 |
| mls-rs | Apache 2.0 or MIT | Active. We found no published audit, but did not search deeply |
| libdave, Discord's own | Not checked | Tied to Discord's media format and servers |

What the audit does not cover matters too. It looked at OpenMLS as of October 2025,
so later code is not covered. It left out the provider that does the underlying
cryptography. One low-severity finding was still open when it ended, and the risk of
very large messages was accepted, so the Null9 server limits message sizes.

The high-severity flaw (GHSA-8x3w-qj7j-gqhf) let shortened or empty authenticity
tags pass. It is fixed from 0.7.2. Three later problems were fixed in 0.9.1
(GHSA-gc79-23g3-8g52) and 0.9.2 (GHSA-p276-g3f3-wwgh and GHSA-94v4-rg25-x625). Never go
below 0.10.0, the version we checked.

## What follows

- The Null9 server relays and orders key messages, but never holds a call key.
- Joining a call needs the Null9 server and one person already in the call. A call
  in progress carries on without the server, and after a restart the server carries on
  from its own saved copy of the group's public side.
- Four parts of OpenMLS's dependencies (`hpke-rs`) use the MPL 2.0 licence. It allows
  use in a project under any licence, but changes to those files must be published.
- Upgrades to OpenMLS need a security review, because it is still before version 1.0.
- Someone who records a call today could decrypt it if large quantum computers
  arrive. The standard for preventing that is a draft, so we wait for it.

## Sources

- [RFC 9420, MLS](https://www.rfc-editor.org/rfc/rfc9420.html) and
  [RFC 9750, MLS architecture](https://www.rfc-editor.org/rfc/rfc9750.html)
- [DAVE protocol](https://daveprotocol.com/)
- [OpenMLS](https://github.com/openmls/openmls) and
  [its audit report](https://blog.openmls.tech/SRL-OpenMLS_security_assurance_assessment.pdf)
- [GHSA-8x3w-qj7j-gqhf](https://advisories.gitlab.com/cargo/openmls/GHSA-8x3w-qj7j-gqhf/)
- [LiveKit encryption](https://docs.livekit.io/transport/encryption/)
