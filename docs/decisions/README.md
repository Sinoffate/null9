# Decisions

One short file for each choice that is hard to reverse. Number files in order.
Do not rewrite an accepted decision: add a new one that replaces it.

Each file has a status (Proposed, Accepted or Replaced), the context, the
decision, and what follows from it.

| Number | Decision | Status |
| --- | --- | --- |
| [0001](0001-build-on-livekit.md) | Build on LiveKit with a Flutter app and Rust services | Accepted |
| [0002](0002-call-keys-with-mls.md) | Agree call keys with MLS, using OpenMLS | Proposed |
| [0003](0003-number-every-change.md) | Number every change so that apps can catch up | Proposed |
| [0004](0004-permissions-from-ranked-roles.md) | Build permissions from ranked roles, groups and exceptions | Accepted |
| [0005](0005-android-notifications-own-connection.md) | Notify Android phones over the app's own connection | Proposed |
| [0006](0006-signed-updates.md) | Sign every release, and let the app install updates | Accepted |
| [0007](0007-deleted-accounts-leave-no-stand-in.md) | Leave no stand-in for a deleted account | Accepted |
| [0008](0008-saved-device-key-and-person-code.md) | Fix the saved device key and the person code | Proposed |
| [0009](0009-test-versions.md) | Publish test versions that people get in the app | Accepted |
| [0010](0010-second-step-at-sign-in.md) | Offer codes from any authenticator app as a second step | Proposed |
| [0011](0011-own-build-of-the-media-library.md) | Build the media library ourselves, and decode in a program without keys | Accepted |
| [0012](0012-server-updates-from-the-app.md) | Let the people who run a server update it from the app | Accepted |
| [0013](0013-security-keys-at-sign-in.md) | Take security keys as a second step, bound to the server's name | Proposed |
| [0014](0014-certificates-at-sign-in.md) | Take certificates on smart cards as a second step, with a signed message of our own | Proposed |
| [0015](0015-finer-permissions.md) | Add TeamSpeak's level of control with named settings | Accepted |
| [0016](0016-direct-messages-with-mls.md) | Encrypt direct messages with MLS, one line for each conversation | Proposed |
| [0017](0017-direct-connections.md) | Connect two people directly for calls, messages and files | Proposed |
| [0018](0018-reports-copy-and-serious-ones-to-the-host.md) | Keep a copy of what is reported, and send the most serious reports only to the host | Proposed |
| [0019](0019-plex-sign-in-for-seerr.md) | Let a person's Plex sign-in go to the group's Seerr | Proposed |
| [0020](0020-restart-game-servers-from-the-app.md) | Restart the group's game servers from the app | Accepted |
| [0021](0021-guests-without-an-account.md) | Keep guests apart from accounts | Proposed |
| [0022](0022-spare-server-with-one-in-charge.md) | Follow with spare servers, and keep one in charge | Proposed |
| [0023](0023-linked-servers-with-signed-statements.md) | Link servers with signed statements that the visitor's app carries | Proposed |
| [0024](0024-own-login-through-the-null9-server.md) | Let the Null9 server speak to the host's login service | Proposed |
| [0025](0025-own-ai-that-only-answers.md) | Let an AI only answer, where all of its readers already read | Proposed |
| [0026](0026-evening-server-trusted-by-fingerprint.md) | Trust an evening's server by the fingerprint in its invite | Proposed |
| [0027](0027-move-as-a-planned-takeover.md) | Move a server as a planned takeover, in a file for one machine | Proposed |
| [0028](0028-look-at-a-copy-through-the-real-server.md) | Look at a copy only through the real server | Proposed |
| [0029](0029-the-senders-app-fetches-link-previews.md) | Let the sender's app fetch link previews | Accepted |
| [0030](0030-step-in-with-a-way-back.md) | Let a picked member step in, slowly and with a way back | Accepted |
| [0031](0031-fdroid-list-for-test-versions.md) | Bring test versions to Android through an F-Droid list of our own | Proposed |
| [0032](0032-compiled-rust-only-for-pull-requests.md) | Take compiled Rust from a cache only in pull requests | Proposed |
