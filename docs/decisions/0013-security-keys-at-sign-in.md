# 0013: Take security keys as a second step, bound to the server's name

**Status:** Proposed, 2026-12-29.

## Context

[Decision 0010](0010-second-step-at-sign-in.md) left room for another kind of second step. People
ask for hardware keys such as a YubiKey. FIDO2 is the standard for them. It binds each key to
the name of a website, and a browser makes sure of that name. Null9 is not in a browser, and
everyone's server has a name of its own. A server may be on a private network.

## Decision

- **FIDO2, checked by `webauthn-rs`** on the server. The other Rust library that we found,
  `webauthn_rp`, had no release since April 2025. `webauthn-rs` is under the MPL 2.0, like a part
  of OpenMLS, and we use it unchanged.
- **Bound to the server's domain name,** as the RP ID. `setup.sh` already knows the name. The app
  uses the host that it is connected to over HTTPS, and never a name that the server sends.
- **After the password, not instead of it.** A key without a PIN only shows that someone has it.
  A key that has a PIN asks for that too.
- **Beside the authenticator app:** any one kind of second step is enough, and the recovery codes
  belong to the account. A person can remove the app and keep only keys.
- **The app reaches keys through what each system offers.** Windows has a part for them, and lets
  no program go around it. On Linux the app loads the system's `libfido2`, as OpenSSH does,
  and ships nothing. On Android it brings Yubico's YubiKit, set to take keys of any maker. We
  looked at `ctap-hid-fido2` for Linux, but it would be one more crate to ship and follow.
- **No check of the make** of a key. We would refuse none, and it says more about a person than
  the server needs to know.
- **Challenges stay in the server's memory.** A restart ends them, and people try again.

## What follows

- A server that changes its name makes every security key on it useless. Those people need a
  recovery code, a code from an app, or `turn-off-two-factor`, and then add their keys again.
- Keys don't work through a second name for the same server, or a bare IP address.
- Only the app stands between a harmful server and a key that is for another server. That check
  needs a test on every system.
- Android's own way to use a key needs a file on each server that Google fetches. That rules out
  private networks, so the app has to talk to keys itself there.
