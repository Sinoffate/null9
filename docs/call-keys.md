# Call keys

How the people in a call agree on keys that no server sees. The choice of MLS and
OpenMLS is in [decision 0002](decisions/0002-call-keys-with-mls.md). Nothing here is
built yet.

## The idea

Each call has an MLS group. Everyone in the group can work out the same secret, and
the group's member list is part of what they agree on. When someone joins or leaves,
the group moves to a new **epoch** with a new secret.

The app shows people from the group's member list, not from the server. Whoever can
decrypt the call is therefore on screen, even if the server hides them.

| Part | Holds | Never holds |
| --- | --- | --- |
| App | Device key, group state, media keys | |
| Null9 server | Who may join, the order of key messages, the public member list | Any call key |
| Media server | Encrypted media | Any call key |

## Who someone is

- Each device makes its own Ed25519 **device key** and keeps the private half in the
  system's key store.
- The name inside the group is the LiveKit identity, `<user id>:<session id>`. The app
  refuses media from any identity that is not in the group.
- One device is in a group once. When it comes back after a crash, the old entry is
  removed in the same change that adds the new one.

## Joining, leaving and being removed

1. The app asks to join and sends a fresh **key package**, used once.
2. The Null9 server checks permission. It then proposes the change to the group,
   signed with a key the group was created with.
3. Someone in the call turns the proposal into a **commit**. The person with the
   lowest place in the group goes first, and each other person waits 500 ms longer
   than the one before.
4. The server accepts the first valid commit for each epoch and sends it to everyone.
   Anyone whose commit lost drops it and follows the accepted one.
5. The new person gets a **welcome** message with the group's state.

Leaving, being removed by a moderator, and losing connection for 30 seconds work the
same way, with a proposal to remove. The first person in an empty call creates the group.

Apps refuse a commit that:

- leaves out any proposal the server listed for that epoch, so a removal cannot be
  dodged with an empty commit
- adds or removes anyone the server did not propose, so a member cannot bring in a guest
- leaves two entries with the same identity or the same device key
- changes an existing member's name or device key
- changes the group's settings, or comes from outside the group

The server applies the same rules before it accepts a commit, and takes none from a
device it is removing. An app that still receives a commit it must refuse stops sending
and playing, and shows that the call is not private. It never rejoins silently.

So adding someone takes both the server, which allows it, and the people in the call,
who all see it.

### Checks when a group starts

The first person creates the group, so everyone else checks their work. The server
gives its public signing key to each person who joins. Before using a group, the app
checks that:

- the group id is the one the server named for this call
- the cipher suite and settings are exactly the ones in this document
- the only outsider allowed to make proposals is that server key
- its own entry is correct, and no identity appears twice

The server checks the same things before it lets a second person in.

## Media keys

- For each epoch, every app works out one 32-byte key for each sender with the MLS
  exporter: label `null9 media v1`, context the sender's identity.
- That key goes to LiveKit's key provider for that sender, in slot *epoch modulo 16*.
- A sender leaves an epoch once everyone reports ready for the next one, or at most 2
  seconds after receiving the commit that ended it. A later commit never restarts that
  wait.
- Ten seconds after leaving an epoch, the app overwrites that epoch's keys with fresh
  random bytes, unless the slot already holds a newer epoch's key.
- In the Flutter kit, writing any key also makes its slot the one new tracks start on.
  So write the current key again last, and set the slot on every new track before
  unmuting it.
- Once an hour, someone makes an empty commit so that long calls get new keys.

Set LiveKit up like this:

| Setting | Value | Why |
| --- | --- | --- |
| Shared key | Off | Each sender needs their own key |
| Key derivation | HKDF | The default is for passwords and slow on phones. Our keys are already random. In the Flutter kit this needs the lower-level key provider options |
| Ratchet window | 0 (the kit's default is 16) | MLS already changes the keys, and guessing ahead wastes effort on bad packets |
| Failure tolerance | -1 | Otherwise a server could block a sender with a few bad packets. The kit then never reports a wrong key, so the app must notice that no sound or picture is being decoded |
| Video codec | VP8 or H.264 | The Flutter kit does not encrypt AV1, and VP9 switches on the next row |
| Dynacast and backup codecs | Off | They start extra streams that the app does not control |

## Failing safely

Encryption must be proved by the app, never assumed or taken from the server's word.

- **Sending:** a track carries silence or a blank picture until the app has confirmed
  that its encryption is attached, uses the current key, and that the codec in use is an
  allowed one. This applies each time a stream starts: first publish, reconnect, republish
  and codec change.
- **Receiving:** play nothing until the app's own decryption is attached to that track
  and its sender is in the group. Refuse AV1 and anything marked unencrypted.
- Judge by what the app attached itself, not by track details that came through the
  server.
- If the kit cannot guarantee one of these, we carry a small patch and offer it to
  LiveKit.
- If a check fails, stop sending, stop playing sound and pictures from the call, and say
  so. Never fall back to an unencrypted call.
- Do not trust LiveKit data messages. The kit accepts unencrypted ones.
- Never log keys, key packages, welcomes or tokens. Log only epoch numbers and error
  types.

The "private" sign is shown only while all of these checks pass.

## Spotting a hidden listener or an impostor

- **Hidden listener:** they must be in the group to get keys, so they are in the list.
  The app shows every entry, never merges two devices into one row, and announces each
  arrival.
- **Impostor:** a dishonest server could pretend to be someone at their first
  appearance. The **call code** shows this. It is six groups of five digits, worked out
  from the epoch with the label `null9 call code v1`.
  - If two people see the same code, those two share one group and one member list. It
    says nothing about anyone else, so compare it with each person you want to be sure of.
  - Compare it by voice with someone you know, or better, somewhere other than Null9.
  - It changes when anyone joins or leaves, and at the hourly key change.
- The names shown for people come from the Null9 server.
- **From step 3:** the app remembers each person's device keys, warns about a new one,
  and lets two people verify each other once instead of in every call.

Each code group is five bytes of the exported secret, read as a big-endian number,
modulo 100,000, with leading zeros.

## What the Null9 server must do

All messages travel over the app's signed-in connection. MLS messages are opaque bytes
in the standard encoding.

| From | Message | Contents |
| --- | --- | --- |
| App | Join | Call, key package |
| Server | Create group, or wait to be added | Call, group id, the server's signing public key |
| Server | Proposals | Epoch, list of proposals |
| App | Group created | Group information and member tree, so that the server can follow the group |
| App | Commit | Epoch, commit, welcome if someone was added |
| Server | Commit accepted | Epoch, commit |
| Server | Welcome | Epoch, welcome, to the new person only |
| App | Ready | Epoch |
| Server | Everyone ready | Epoch |
| App | Out of step | Epoch. The server removes the device and lets it join again |

The server must:

- take the sender's identity from the session, never from the message, and check that a
  key package carries that same identity
- follow the public side of the group with OpenMLS, and apply the same rules as the
  apps, so that one member cannot break the call. Commits and proposals must use MLS's
  plain format, because OpenMLS encrypts them by default
- limit how often a whole call may change epoch, and put joins and leaves that arrive
  close together in one change
- show a moderator "not yet removed" until the epoch changes
- keep the commits of the current call in memory, so that someone who reconnects can
  catch up, and delete them when the call ends
- limit key packages to 8 KB, other messages to 64 KB, calls to 100 devices, and how
  often a device may join or report being out of step
- have one signing key per server, created on the machine and kept with its other secrets

From step 3 it also stores each device's public key, next to the session.

## What this does not stop

- **Whoever runs the server** can see who is in a call, who speaks and when, and packet
  sizes. LiveKit reads a loudness value from each audio packet, so turning off quiet
  detection would not hide this. A constant bitrate would hide what packet sizes reveal,
  and step 2 measures its effect on quality.
- **A member faking another member.** Everyone in a call can work out every sender's
  key, so someone who also controls the media server could fake another member's audio.
- **Withheld removals.** Removing someone relies on an honest Null9 server. A hostile one
  can hold back the removal, and the person can keep decrypting if they still get the
  packets. They stay in the member list until they are really out.
- **A short overlap.** With an honest server, a removed person's keys stop being used
  about 2 seconds after the commit. The commit itself can take 500 ms longer for each
  unresponsive person whose turn comes first.
- **Replays.** A hostile media server can repeat any packet while its key is still held,
  which can be over an hour, and can swap one person's tracks, such as microphone and
  screen sound.
- **Faking by a removed person.** With the media server's help, they could fake audio
  until the old keys are overwritten.
- **Blocking.** A hostile server can always refuse, delay or end a call.
- A device that is already compromised, or a person who records the call.

## What gets built when

| Step 2 | Step 3 | Step 4 |
| --- | --- | --- |
| The group, commits and welcomes | Remembered device keys and new-device warnings | Outside security review |
| Keys for each sender, changed on every join and leave | Verifying a person once | Protection against future quantum computers, if the standard is ready |
| Member list from the group, call code, safe failure | Approving a new device from an old one | |
| The server messages above | Stored device keys | |

## How step 2 is tested

A throwaway program with OpenMLS 0.10.0 has already shown that the server can propose
changes, that two people committing at once is recoverable, that an app can refuse an
unapproved guest, and that keys change after a removal, with OpenMLS refusing to give
the removed person new ones. It ran on one machine with no media.

[Issue 9](https://github.com/Sinoffate/null9/issues/9) needs automated tests
for each rule under "Joining, leaving and being removed", "Media keys" and "Failing
safely", and a check that every platform works out the same key. For [issue 13](https://github.com/Sinoffate/null9/issues/13), the security engineer runs changed servers that try to:

1. record and play a call
2. tell the app that a track is not encrypted
3. add a device without the app showing it
4. put two people in separate groups and pass audio between them
5. send audio in someone else's name
6. keep a removed person's keys working after the commit that removes them

The attempts include changing what the server says about tracks and codecs, and forcing
reconnects. Test 5 has two parts. A server that pretends to be someone from the start must be caught
by comparing the call code. After that comparison, no server may be able to do it.
