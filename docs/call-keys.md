# Call keys

How the people in a call agree on keys that no server sees. The choice of MLS and
OpenMLS is in [decision 0002](decisions/0002-call-keys-with-mls.md). The rules
for groups and commits, and the app's side of a group, are in `call-keys/`. The app and
the Null9 server use them for every call. The app keeps its device key until the person
signs out. Whoever comes back with a new one is announced as being on a new device.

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
  refuses media from any identity that is not in the group. The one exception is the
  [share part](#sharing-from-a-separate-part) of a device that is.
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
5. The new person gets a **welcome** message with the group's state. The server cannot
   read it, so it sends the epoch and **confirmation tag** of the accepted commit along
   with it. The tag is a short value that only that exact group and epoch can produce.
6. Each app reports Ready for the new epoch, or Rejected if it could not use the commit
   or welcome.

Leaving, being removed by a moderator, and losing connection for 30 seconds work the
same way, with a proposal to remove. The first person in an empty call creates the group.

Apps refuse a commit that:

- leaves out any proposal the server listed for that epoch, so a removal cannot be
  dodged with an empty commit
- adds or removes anyone the server did not propose, so a member cannot bring in a guest
- contains any kind of proposal other than adding or removing someone
- leaves two entries with the same identity or the same device key
- changes an existing member's name or device key
- changes the group's settings, or comes from outside the group

The server applies the same rules before it accepts a commit, and takes none from a
device it is removing. An app that still receives one of these stops sending and playing,
and shows that the call is not private. Only the person can then join again or leave,
because an honest server would not have passed it on.

So adding someone takes both the server, which allows it, and the people in the call,
who all see it.

### When someone is removed by a moderator

The server records the removal on disk before it proposes it. From then until the call
ends, or a moderator lets the person back in, none of their devices is:

- proposed for any group in this call, or picked to create one
- allowed to commit
- counted when others report on a commit, and their own reports are ignored

This also covers people who lose permission to join the channel, and people in a timeout.
When the timeout ends or a moderator ends it, the block it caused ends too. A block with
another cause stays. Leaving, or losing connection, does not block anyone from coming back.

The server keeps no separate list of these removals. Being kicked or banned, or losing
`connect`, is already on disk. The server looks at the permissions of the sender before
each message, and of everyone in a call once a second. So someone counts as let back in
as soon as they have `connect` again.

Someone without `connect` can be in a call for [one visit](server-api.md#knocking), after
someone inside let them in. The server decides that, never an app, and asks the same question
at the same places: before each message, and once a second. A visit ends in the server's memory,
and from then on the visitor is like anyone else who may not be there, so the keys change.

New keys are not enough on their own. Someone whose app has lost the Null9 server keeps
talking with the old key, because the call carries on without that server. So as soon as
the removal is recorded, without waiting for the commit, the server also:

- disconnects the person's devices from the media server
- gives them no new call token while the block lasts
- watches for them on the media server, and disconnects them again if they return with a
  token that has not expired yet

It does the first step again after a restart, for every removal it has on record. If it
cannot reach the media server, it keeps trying, and the moderator sees "not yet removed".

### When a commit does not work

A member can send a commit that follows these rules but that other members cannot use,
for example with a broken membership tag. The server cannot see that, so it relies on
what the apps report. An app that cannot use a commit stops sending and playing at once,
says that it is reconnecting, and waits to be back in a working group. Its old keys may be
known to someone who was just removed.

The server counts people, not devices, and leaves out the sender and anyone being removed
or added. It also ignores what a device says about commits from before it was in the group.
A person counts as rejecting if any of their devices does. The server decides as
soon as half have rejected, or after 5 seconds. With no rejections, nothing happens.

- **At least one person, and at least half, reject it:** the server starts a new group. The sender of that commit
  does not create it.
- **Fewer than half reject it:** the server removes the devices that rejected it and lets
  them join again. A rejection that arrives after the 5 seconds is treated the same way.
- **A new person cannot use the welcome:** the server removes them and adds them again,
  with a commit from someone else.

Each of these is a strike against the sender. A sender whose commit caused a new group, or
who has two strikes, makes no more commits in that call while anyone else can. In a call
of four or more people, two strikes from reports must come from two different people. What
the server saw itself, such as someone who did not commit when it was their turn, needs no
second witness.
Strikes last until the call ends, also across new groups. If a moderator removes someone,
the strikes that came only from their reports are cancelled. Moderators are told who sent the commit
and who rejected it. Either could be lying, so a strike only takes away the job of
committing. It does not remove anyone.

[Guests](guests.md) come after everyone else who can commit, and make a new group only when no member is
there to do it. What a guest reports about a member counts for nothing.

### Starting a new group during a call

The server names a new group id, picks someone to create the group, and proposes everyone
else who is connected, except people blocked by a removal. Someone who does not create the
group within 10 seconds gets a strike, and the server tries a different person.

Each app stops sending and playing, says that it is reconnecting, and starts again by
itself only when every check below passes in the new group. The code then counts as not
compared. The device keys seen earlier in the call are still remembered.

The server also starts a new group when a change is waiting and nobody has made a valid
commit for 10 seconds. Whoever was first in turn gets a strike, and someone else creates
the group. When the only person in the group has lost the job of committing, and others
wait to get in, one of those creates a new group.

A commit that brings a key that nothing can be encrypted to would stop every commit after
it. The server does not pass it on, and starts a new group if it had to use the commit to
find out. That counts as a commit that caused a new group.

If the device asking to join is the only one left in the group, the server starts a new
group at once. Someone who crashes while alone can therefore get back in.

### When the Null9 server restarts

Sound and pictures carry on without the Null9 server, but nobody can join until it is
back. It does not ask the apps what the group looked like, because a member could answer
with an old or made-up one. It uses its own saved copy.

1. Before sending out an accepted commit, the server saves it with the proposals it refers
   to, the public side of the group it leads to, and any change to removals and strikes.
   All of this goes into one database transaction. None of it holds a call key.
2. After a restart, it loads each group, its removals and its strikes. It makes no
   changes for 10 seconds, so that apps can reconnect and report their group id, epoch and
   confirmation tag.
3. Apps that match the saved group carry on. An app exactly one epoch behind gets the
   saved proposals and commit again, in that order, because the commit cannot be used
   without them. All others join again.
4. A removal is unfinished while a blocked person is still in the loaded group. The server
   proposes it again. Members still missing after 30 seconds are removed as usual.
5. If the saved copy is missing or damaged, it starts a new group. If its record of
   removals is missing or damaged too, it ends the call instead.

A restored database backup looks like a normal restart, but its old copy could bring back
someone who was removed since. So saved calls are left out of backups, and the steps for
restoring one also delete them. As a second check, during the 10 seconds after a restart,
the server ends a call if a member's app reports a later epoch of the saved group than
the server has.

### Checks when a group starts

The first person creates the group, so everyone else checks their work. The server
gives its public signing key to each person who joins. Before using a group, the app
checks that:

- the group id is the one the server named for this call
- the cipher suite and settings are exactly the ones in this document
- the only outsider allowed to make proposals is that server key
- its own entry is correct, and no identity or device key appears twice
- for someone joining, the epoch and confirmation tag are the ones the server sent with
  the welcome, so that a member cannot welcome them into a different group

The server checks the same things before it lets a second person in.

## Media keys

- For each epoch, every app works out one 32-byte key for each sender with the MLS
  exporter: label `null9 media v1`, context the sender's identity. A second key for each
  sender, label `null9 sound v1`, is only for the sounds from their soundboard. A third,
  label `null9 camera v1`, is only for the picture from their camera. It has the same
  context, epochs and slots. See [Cameras](#cameras).
- That key goes to LiveKit's key provider in slot *epoch modulo 16*. Our own is stored under
  our name. Someone else's is stored under each receiver that carries something from them,
  because decryption is there before the app knows whose it will be. A receiver that goes
  to someone else, or to nobody, loses the earlier keys first.
- A sender leaves an epoch once everyone reports ready for the next one, or at most 2
  seconds after receiving the commit that ended it. A later commit never restarts that
  wait.
- Ten seconds after leaving an epoch, the app overwrites that epoch's keys with fresh
  random bytes, unless the slot already holds a newer epoch's key.
- When a new group replaces this one, the app overwrites every old key before loading the
  new group's. Epochs start again from zero, so the slots would otherwise mix.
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
| Failure tolerance | -1 | Otherwise a server could block a sender with a few bad packets. The kit then never reports a wrong key, so the app must notice that no sound or picture is being decoded. Sound is only decoded while it is played, so a speaker that stalls says nothing about the keys. The app then keeps what it knew before |
| Codecs | Opus, and VP8 or H.264. The picture of a share that someone watches also AV1, on Windows and Linux. See [H.265 and AV1 only for shares](#h265-and-av1-only-for-shares) | Encrypted AV1 needs [our own steps](../app/native/av1_frames/README.md), which only our build of the media library has. VP9 switches on the next row. The app takes every other codec out of what it offers and is offered (`allowed_codecs.dart`), and `deploy/livekit.yaml` leaves them out on the server |
| Dynacast and backup codecs | Off | They start extra streams that the app does not control |
| Drop frames while encryption is not ready | On | Otherwise they could pass unencrypted |
| Marker for frames that skip decryption | Random bytes, never the server's | Otherwise the server could send frames that are played without decryption |

## Cameras

A camera goes over the connection of the call, to everyone in it. It has the group and the
epochs of the voice, so whoever loses the keys of the call loses every camera with them.

- **Its own key,** because it goes out at the same time as the voice, and two tracks must
  never encrypt with one key. A key for a voice, a soundboard or a share never opens a camera,
  and the key of a camera opens nothing else.
- **How others know it:** a track with the name `camera` and the source `camera`. The app opens
  it only as a picture, and only with the camera key of the person whose connection sends it.
  If one of the two is different, it is never opened. There is no second try with another key.
- **Two or three sizes at once** (180 and 360 lines, and the size that the person chose), so
  that nobody receives more than they show. All of them use one key. That is safe only with a
  single encryptor for the track: the nonce has the number of the stream, its time and a counter
  that the encryptor keeps for each stream, so no two frames have the same. A second encryptor
  with this key would start counting again, so the app refuses to make one on the same
  connection.
- **Dynacast and backup codecs stay off.** Dynacast stops and starts single sizes when the media
  server says so, and a backup codec brings a second encryptor. If the media server picks another
  codec than VP8, the camera goes off.
- **Only the person turns it on,** after seeing their own picture, which is not published. Then
  the picture goes dark, and stays so until the app has confirmed the encryption, as under
  [Failing safely](#failing-safely). The media server can't turn it on: if it mutes the track or
  lets go of it, the camera is off, and unmuting does nothing. The app itself mutes the track
  while it [holds the picture back](cameras.md#what-is-behind-a-person), and unmutes it after.
- **It is off in every new call.** After a reconnect in the same call it goes on, once its
  encryption has been checked again.
- **If it can't be encrypted,** only the camera goes off, and the call goes on.
- **What the media server learns:** that a camera is on, its sizes and frame rate, how much
  data it sends, and who receives it in which size. How much data a picture needs says something
  about how much moves in it.

## Sharing from a separate part

This is the design for [#216](https://github.com/Sinoffate/null9/issues/216). The program is
in [app/share_part](../app/share_part/README.md). On Linux under Wayland, and
on Windows with the encoder of the graphics card, a small program of our own, the **share
part**, captures the screen and sends it with LiveKit's Rust kit
([decision 0001](decisions/0001-build-on-livekit.md)). It is a second connection of a
device that is in the call already.

**The share part gets the least it needs:** the key for its own pictures, one for their sound
if it sends that, and a token that only sends. It never gets the device key, the group, the key of the person's voice or
anyone else's key. So it can't listen to the call, even if something in it goes wrong.

### Its key

- It gets the key of the share's own group, as for every share. [Watch keys](watch-keys.md)
  says who is in that group. The app names the track after the group, `watch:<group id>`.
- `share_key` in `call-keys/`, with the label `null9 share v1`, was an earlier key for this,
  which everyone in the call could work out. No app uses it any more.
- The share part never encrypts with the voice key. Two connections that encrypt with one
  key could use the same nonce twice, which breaks AES-GCM. It also means that a share can
  never pass for a voice, or a voice for a share.
- Slots, the slot without a key, changing to a new epoch and overwriting old keys work as
  under "Media keys". The app decides when, and the share part follows.
- The key provider has the same settings as in the table above, also the 17 slots and
  HKDF. The encryption is AES-GCM.

### Its place in the call

- Its LiveKit identity is `<user id>:<session id>:share`. LiveKit would drop the
  device's first connection if both had one name.
- **It is not a member of the group.** Other apps accept media from it only if the group has
  the device `<user id>:<session id>`. They accept pictures only, and decrypt them only with
  the key of a share that this device started. They never try a voice key on them.
- Apps show the share under the device it belongs to, and never list the connection as
  someone in the call. If its device is not in the group, they play nothing from it.
- On Windows, the share part shares when the graphics card has an encoder that works, unless
  the person chose the processor. If it can't capture, the Flutter kit shares instead.
- A share from the Flutter kit stays on the device's own connection. It has the same kind of
  key, and never the voice key.

### Its token

The app asks the Null9 server for it once the person has chosen what to share, and not
before. The request is in [server-api.md](server-api.md#calls).

- The server gives one only to a signed-in device that is in the group of that call now
  and has `share_screen`. There is one share part for each device.
- It allows sending `screen_share` in that room. If the app asks for sound and the person
  has `speak`, it allows `screen_share_audio` too. It does not allow receiving, sending
  data, or changing its own name or details. It is valid for 5 minutes, which only
  limits connecting. The app asks for a new one for each new connection.
- **Whatever ends or limits the device's place in the call does the same to its share
  part.** Leaving, a removal, a kick, a ban, a timeout, moving to another channel and signing
  out disconnect both, and
  neither gets a new token. Losing `share_screen` disconnects the share part only. The
  server also disconnects a share part whose device is no longer in the group or on the
  media server, within the same second-by-second check. "Not yet removed" stays until both
  are gone.
- In `presence`, the server counts it as its device sharing, and never as another device.
- The server's limits for shares apply to it.
- The part also tells the kit to subscribe to nothing, although its token doesn't allow it.
- **Fixed rights, not the device's.** The token allows `screen_share`, or that and
  `screen_share_audio`, no receiving and no data. The server's per-second check that corrects
  a member's rights uses these same fixed sets for a share part, and never changes what one
  may do to fit the person's permissions. So the check can never widen the share part to its device's rights, such as
  the microphone or receiving. A share part that loses `share_screen` is disconnected
  instead. So is one with sound when the person loses `speak` or is muted, because nobody can
  check what is in the sound. The app then connects it again for the picture alone.

### Leaving room for the voice

With one connection, WebRTC shares out the upload between voice and picture. With two, each
works out by itself how much it can send, and the picture could delay the voice or make it
drop out. So the app gives the share part a data limit from the start. It watches the
delay and losses of the voice, and lowers the limit during the share when those get worse.

### How the app and the share part talk

- **The app starts it as a process of its own,** from the folder it was installed in and
  never by searching for it. Two copies of WebRTC in one process could clash, and a crash
  while capturing should not end the call.
- They talk only through the pipes that the app gives it when it starts. The key and the
  token never go in its arguments, in environment variables, in a file or over a socket that
  others can open.
- The share part writes no log of its own and leaves no memory dump. Once the
  person has chosen, it also stops other programs of the same person from reading its
  memory. It takes no key or token before that. What it reports has
  states and error types only, small pictures of what it captures while the person
  [looks at a preview](design/watch-screens.md#seeing-what-you-share), and
  [numbers about the sending](design/main-screens.md#the-details-of-a-stream) while the app shows or counts them. The
  Rust kit's own messages can hold tokens and addresses, so they are dropped.
- **When the pipe closes, it stops at once and ends.** So a share never outlives the app,
  also after a crash.
- **Every command is numbered, and the share part confirms each one.** If the app gets no
  answer within a short fixed time, such as one second, it ends the process. Only the first
  answer may take up to 10 seconds, because loading the program can be slow. It has no key
  before that. Before it sends
  `call_rejected` or `call_out_of_step` to the Null9 server, it waits for the confirmation
  of the slot change, or for that end, so that a frozen share part can't keep sending with an
  old key after someone was removed. The closed pipe covers a crashed app; this covers a
  frozen one.
- **The share part stops by itself** if it hears nothing from the app for 4 seconds. So the
  app says that it is still there every second. It also stops if the app takes in nothing for
  as long, because a preview picture fills the pipe, and then no answer gets through.
- Each side checks the length and form of every message, and takes anything unknown as a
  reason to stop.

| From | Message |
| --- | --- |
| App | Start: its name in the call, size and speed limits. For a stream outside a call that has sound, also the number of the app's process, whose sound it must leave out. The desktop then asks the person |
| App | Or, for [a stream from OBS](obs-streams.md): the same, then the port and the password to wait with |
| App | Connect: address and token, and with sound the name of its track. The first time, and again after the connection broke |
| App | A key for a slot, and with sound another one for that. Use this slot, or the one without a key. Overwrite this slot |
| App | New size and speed limits. Still here. Stop |
| App | For a stream from OBS: hold the picture, or go on |
| App | Not for OBS: show a preview of at most this size, or stop that |
| App | Say about every second how the sending goes, or stop that |
| App | Not for OBS: cover the screen with [a color and a picture](../app/share_part/README.md#the-pause-card), or show it again. The picture's pixels come right after the message |
| Share part | Did what the message with this number asked |
| Share part | The screen is covered, and no picture of it should wait for the encoder any more. Packets from before can still wait to be sent, or be on their way |
| Share part | The person chose something, or a stream has begun, and its size |
| Share part | Something in OBS is set wrong: the service, the password, the format, or the time between key frames |
| Share part | A preview picture: its size, of at most 1920 by 1080, and then its pixels. Up to 30 a second, and fewer if the app is slow |
| Share part | How the sending goes: how much was sent and lost, the size of the picture, the codec, the delay to the server, what slows it down, and for a graphics card the data rate it may use. Only once pictures may go out encrypted, and nothing about addresses or viewers |
| Share part | The sound does not go along, and why, such as no right to speak |
| Share part | Connected. Encrypted and sending. The connection broke |
| Share part | Ended, and why, such as nothing chosen, or not encrypted |

The app asks for the token only after the person chose something, because choosing can take
longer than the token lasts. The share part also stops if the media server gives it another
name than the app did.

### Failing safely in the share part

The checks in the app do not cover this connection, so the share part does its own. All of
"Failing safely", below, applies to it. In particular:

- **The share part attaches encryption itself,** on the slot without a key, before it agrees
  with the media server to send anything. The Rust kit does not guarantee this on its own, so
  the share part needs the same kind of small patch that the Flutter kit carries (see
  "Failing safely"). Nothing else is built until a trial with real packets has passed.
- Until the first picture was encrypted with the real key, it sends nothing else. It drops
  every frame while encryption is not ready. No frame ever leaves unencrypted, marked or
  not.
- It checks which codec is really in use. For pictures that the media library encodes, it allows
  VP8 and H.264 only. For pictures that a graphics card or OBS encoded, it allows only the format
  that they have: H.264, or H.265 or AV1 from a graphics card. It has no backup codecs and no
  dynacast.
- **The picture goes out once, or in exactly two sizes.** Two only if the app asks for that, and a
  graphics card encodes both, as H.264 or AV1. They have one key and one encryptor, as with a
  [camera](#cameras): the nonce has the number of the stream, and each size is a stream of its own.
  The program stops if there are more. The small size runs all the time, whether someone watches
  it or not. If the program stops it, because there is no room for it, it stays away until the next
  connection, which has a new encryptor and new streams. The media server can't stop or start it.
- One connection never carries two formats. When the format changes, the share part goes to the
  slot without a key, and the connection ends. The next one begins with every check.
- H.264 stays the usual one. The app can ask for H.265 or AV1. With AV1 it asks for a fifth less
  data, and for 24 Mbps at most instead of 40. If the media server does not take one of them, as
  one with older settings, the share part goes on with H.264.
- Whatever the server says about encryption, codecs or tracks changes none of this.
- It subscribes to nothing. Unlike the app, it does not take other codecs out of what the server
  offers, and relies on the list in `deploy/livekit.yaml` for that. If it ever has to receive
  something, it needs the app's filter first.
- It checks the server's certificate as the app does.
- If its connection breaks, it stops sending. After connecting again, all checks start from
  the beginning.
- If a check fails, it stops, and the app says why. The app never falls back to sharing
  in another way by itself.
- **One share part has a key at a time.** When a share stops and starts again within one
  epoch, the app lets the old process end before a new one gets the key, so that two
  connections never encrypt with the same key.
- **When the app stops trusting the group,** such as while it reconnects or waits for a new
  group, it tells the share part to use the slot without a key. The picture stops
  for everyone until the app has a key again.
- The app shows its own share as encrypted only after the share part has said so. Everyone
  else's app judges for itself, by what it can decrypt.
- The desktop's own window decides what is captured. The share part captures nothing before
  the person chose, and when the desktop ends the capture, the share ends.

### How it is tested

With real media, next to the tests for the Flutter kit:

1. Without a key, no packet leaves the share part: at the start, after a reconnect, and
   while the app waits for a new group.
2. Someone outside the group gets every packet from a changed media server and can
   decrypt nothing, also with the voice key of the person who shares.
3. A changed server sends a voice track under a share identity, a share under a voice
   identity, and a share for a device that is not in the group. None of them is played.
4. A removal, a timeout, losing `share_screen`, leaving, and moving to another channel end
   the share, also with a changed app that keeps the old token. After several rounds of the
   server's per-second check, and after a permission change, the share part never gains any
   right beyond the ones above.
5. The app is killed during a share, and, separately, the app and the share part are each
   frozen. In every case the share part ends or stops sending, and others see the share go.
   The app waits for a command to be confirmed, or for the process to end, before it reports
   a rejected or out-of-step commit.
6. A new epoch every few seconds during a share. The picture goes on, and someone who was
   removed can't decrypt what comes after the switch.
7. The arguments, environment, open files and output of the share part hold no key and
   no token.
8. The member list and `presence` show the person once.
9. On an upload just large enough for both, the voice keeps its targets for delay and gaps
   while a share starts and runs.

## H.265 and AV1 only for shares

On Windows, [a program of its own](../app/native/hw_watch/README.md), which has no keys, decodes
AV1 on the graphics card where that works. Everywhere else, AV1 is decoded inside the app. H.265 is
only ever decoded by that program. Only the picture of a share that someone chose to watch may reach
a decoder of either, never a camera. The app takes care of it before anything is decoded:

- The server's offer names the track in each of its parts. The app leaves these two only in
  a part that names the share it asked for. In every other part, and in what the app itself sends,
  there is only VP8 and H.264.
- The server could lie about the names. So a receiver that may get one of them first loses
  every key but that of such a share, and gets no other for as long as it may. Anything else there
  can't be decrypted, and the media library drops it before the decoder.

## Recording a call

A person can record a call on their own computer. The Null9 server can't hear a call, so it
only passes on the sign that someone records.

### The sign

- The app asks the server to put up the sign, and writes nothing until the server has
  passed it on and 1.5 seconds have gone by, in which everyone hears a sound.
- Each app answers after it shows the sign and has played that sound, also while its
  window is minimised. If the sound could not be played, it answers only once the window is
  in front, so that the sign was on the screen. Until then, the person who uses it is silent in the file.
- Someone who joins gets the sign before any keys, and arrives muted.
- The sign stays until the file is closed. Nobody can turn off the sign in the call panel, or
  its sound.
- The recording ends at once when the app loses the Null9 server, leaves the call or may not
  record any more. It never starts again by itself.

### What is in the file

- Only sound that was decrypted with a voice or soundboard key of the call, from people in
  `seen`. The name that
  belongs to the key decides both, never what the media server says about a track. So a
  whisper stays out even if the server calls it something else.
- The person's own voice as the others get it: after muting and push-to-talk. The sounds from
  their soundboard too.
- Nothing from someone whose volume is zero, and nothing at all while the person is deafened.
  Everyone else is as loud as they are heard. Shared screens and their sound are left out.
- WebRTC hands over nothing of a track while it is switched off.
- While the computer sleeps, nothing. The file goes on where it was.

### The file

It is a FLAC file and is not encrypted, which the app says before the start. On Linux only
its owner may read it. On Windows it gets the rights of its folder. It is written straight to the folder that the person chose. Its name
has the date and time, and nothing about the channel or the people. The app logs neither.
After a crash or a full disk, what was written until then can be played.

**What this can't do:** a changed app can record without the sign, and a dishonest server can
hide the sign, or say that someone has seen it. The app says so.

## Failing safely

Encryption must be proved by the app, never assumed or taken from the server's word.

- **Sending:** a track carries silence or a blank picture until the app has confirmed
  that its encryption is attached, uses the current key, and that the codec in use is an
  allowed one. This applies each time a stream starts: first publish, reconnect, republish
  and codec change.
- **In another network:** when the device moves from Wi-Fi to mobile data or back, nothing is sent
  until the Null9 server has said which epoch the group is in, and the app uses its keys. See
  [Coming back](call-key-messages.md#coming-back).
- **Starting to send:** encryption is attached before the app agrees with the media server
  to send anything. It starts on a slot that never holds a key, so nothing leaves. It
  moves to the real key once the first moment of sound or picture has been dropped,
  because the library starts a closed microphone with a click of what it hears.
- **Sounds from a soundboard** go on a second sound track of the same connection, at the
  same time as the voice. Two tracks must never encrypt with one key, so it has a key of its
  own for that person. The same rules hold for it. It opens only after a press, and sends
  silence until encryption works. The server can't start a sound by unmuting it, and can't
  ask for pauses in it, which would give away which sound it is. The track has a name that
  marks it as a soundboard. If the media server puts that name on a voice, or takes it away
  here, the app tries the wrong key and plays nothing. Lines that someone typed, in a
  computer's voice, [go out on this track too](security-model.md#typed-lines-in-calls).
- **Recording:** see [Recording a call](#recording-a-call).
- **Receiving:** play nothing until the app's own decryption is attached to that track
  and its sender is in the group. Refuse AV1 on Android, and anything marked unencrypted.
  LiveKit reports only when decryption starts or stops working. So when a receiver had
  someone else's keys before, wait until something was decoded with the new ones.
- Judge by what the app attached itself, not by track details that came through the
  server.
- If the kit cannot guarantee one of these, we carry a small patch and offer it to
  LiveKit.
- If a check fails, stop sending, stop playing sound and pictures from the call, and say
  so. Never fall back to an unencrypted call. A [camera](#cameras) or a share fails alone.
- Do not trust LiveKit data messages. The kit accepts unencrypted ones.
- Never log keys, key packages, welcomes or tokens. Log only epoch numbers and error
  types.

The app checks all of this by itself and shows "encrypted" only while every check passes.
That never means "verified" or "code compared", because an impostor's call is encrypted
too. The window behind the sign says so.

## Spotting a hidden listener or an impostor

- **Hidden listener:** they must be in the group to get keys, so they are in the list.
  The app shows every entry, never merges two devices into one row, and announces each
  arrival.
- **Impostor:** a dishonest server could pretend to be someone when they join. The
  **call code** shows this. It is six groups of five digits, worked out from the epoch
  with the label `null9 call code v1`.
  - If two people see the same code, those two share one group and one member list. It
    says nothing about anyone else, so compare it with each person you want to be sure of.
  - Compare it by voice with someone you know, or better, somewhere other than Null9.
  - It changes when anyone joins or leaves, and at the hourly key change.
  - Show and compare all 30 digits. With fewer, an attacker in two groups could search for
    a pair of codes that match.
  - It does not say which entry in the list is whom. The names come from the Null9 server,
    which could show each person different ones. Verifying a person, below, covers that.
- **Someone swapped later:** for the length of a call, the app remembers the device keys
  it has seen for each person. The same key coming back is shown as "back". A different
  key is announced as a new device.
  - Once the code is compared, it stays compared only while every device in the group was
    in it at that moment. When any other key arrives, even one seen earlier in the call,
    the app shows the code as not compared. The same key under another person counts as
    another one.
- The names shown for people come from the Null9 server. Sound and shares belong to the
  person whose keys they use, whatever the media server calls the sender. The app also
  works out who is talking from the sound it decrypted, so the media server can't light up
  the wrong person.
- **Between calls:** two people can verify each other once instead of in every call, as
  the next section says.

Each code group is five bytes of the exported secret, read as a big-endian number,
modulo 100,000, with leading zeros.

## Verifying a person once

How the pages for it look is in [the screens for encryption and verifying
people](design/verify-screens.md).

### How long a device key lives

Each account on a device has a device key of its own, made for its first call. The app never
uses one key on two Null9 servers or for two accounts, so that nobody can link them.

| What happens | The device key | Who this person verified |
| --- | --- | --- |
| The app closes, or the device restarts | Stays | Stays |
| The person signs out, or deletes the account | Deleted | Deleted |
| The server ends the sign-in, also from another device or after 30 days without use | Stays, kept for this account alone | Stays, kept for this account alone |
| The app is installed again without its key store | Gone | Gone |

After signing out and in again, the device has a new key, so others see a new device and
verify it again. That is on purpose: whoever has the device next should not be able to use
the old one.

**A server can end a sign-in, but it can't make the app forget its key or whom the person
verified.** It could otherwise make everyone verify this device again and again, until they
stop looking closely, and then put its own device there. So when the same account signs in
again on this device, others see the device that they know. The name that the server gives
the app for a call does not matter either: if it is not the account that signed in, the app
uses a key for that call only, and leaves the saved one alone.

That has a price. Ending the sign-in of a lost device from another one does not delete the key
on it. The key is of no use without signing in to the account again, but someone who can do
that would look like the verified device. So people should also tell others to remove a lost
device from their lists.

The list of verified and seen devices is deleted only when the person signs out, deletes
the account in this app, or clears it by hand. A message from the server is never enough: if
the account id changes, or the server reports that the account was deleted elsewhere
(`SessionEnd.deletedElsewhere`), the app keeps the old list, says that it could not confirm
the change, and asks the person. It never shows one account's list to another.

- **Where:** the system's key store, next to the sign-in token but as an entry of its own.
  Never in a backup or a log, and never sent anywhere. It is in no file, except where the
  system's own store is a file that it encrypts for this person, as on Windows. The app
  does not copy it to another device.
- **Without a key store,** or if it refuses to save, the key stays in memory until the app
  closes, as today. The app says that others will have to verify this device again.
- **If the key store has lost the key,** the app says so before it makes a new one. Others
  would otherwise see a new device, and nobody would know why. A damaged store can look
  empty, because the plugin we use may erase what it can't read. So the app's normal
  settings note that this sign-in has a device key, and that there are verified devices.
  The note holds no key, name or number of people. If the note is there and the entry is
  not, it was lost. The app removes the note when it deletes the entry on purpose. On
  Android, the plugin's setting that erases everything after an error is off.
- The key only signs what MLS needs. Key packages are still used once, and nothing else
  about a group is saved.
- The Rust library checks that a loaded key belongs to its public half. The private half
  passes through Dart, which overwrites its copy as well as it can.

### The person code

The call code shows that two people are in one group. It does not show which entry is
whom. For one call, the voices help. A mark that lasts needs more, or a dishonest server
could swap two names while people compare, and have the wrong device verified for good.

So each pair of devices has a **person code**. Both apps show the same one, next to the
other person's name:

- It comes from the MLS exporter, with the label `null9 person code v1`. The context is the
  entries of both devices, the smaller one first when compared byte by byte. An entry is
  64 bytes: the user id and the session id as 16 raw bytes each, not as the text used in
  the group, and then the device key, 32 bytes.
- Each app takes its own entry from the key it holds, never from the server.
- It has twelve groups of five digits, made as for the call code, and changes with every
  epoch. A code that changed since it was shown does not count. It is twice the length of
  the call code because this mark lasts: someone in between, with a group on each side, has
  far longer to search for a pair of codes that match, so the call code's length is not
  enough here.

If the server showed either person the wrong entry, the two codes differ. People compare it
like the call code: by voice with someone they know, or better, somewhere other than Null9.
Both must do it, because each app remembers only what its own person confirmed.

Confirming is tied to exactly what was on screen with the code: the two device entries, the
user id, the names shown, and the code itself. If any of them changes before the person
confirms, the app starts the comparison again, so a name swapped at the last moment cannot
save a key under the wrong person. The app saves the name that was on screen.

The call code stays, for a quick look at whether everyone is in one group. Comparing it
marks devices for that call only, and never as verified.

### What the app remembers

All of it is in the key store, for one account on one server, and is never sent anywhere:

- **Verified devices:** the user id, the device key, the day, and both the display name and
  the username the person had then. They stay until the person removes them.
- **Seen devices:** the user id, the device key and the day it was last seen in a call. The
  app forgets one after 90 days. This list only serves to notice a new device. Being on it
  is never shown as a sign of trust. The app keeps the newest 1,000, so that a server
  can't fill the key store. It saves this list once for each call, because some key stores
  write everything again each time.
- **Removed devices:** the user id and the device key of each device whose verification the
  person removed. The app warns if one comes back, so that removing is not silently undone.

### What the app shows

| The device in the call | What the app says |
| --- | --- |
| Same user id and same key as a verified device | "Verified" |
| Same user id, another key, for someone with a verified device | A warning that this is not the device that was verified |
| A verified device's key, under another user id | The same warning, and never "verified" |
| The name matches a verified person, but no verified key does | A warning that this may not be that person |
| A key whose verification was removed, coming back | A warning that a removed device is back |
| Same user id and same key as seen before, never verified | "Code not compared" |
| Same user id, another key, for someone seen before but never verified | "On a new device", and "Code not compared" |
| Never seen, neither the person nor the key | "Code not compared" |

- The app looks all of this up by itself when someone connects and whenever a device joins,
  and shows a warning at once. It never asks anyone to compare codes in a normal call.
- "Code not compared" always stands in the window behind "Encrypted", one press away. Lists
  outside that window may leave it out, but never a warning.
- When more than one row fits, the most serious warning wins. "Verified" shows only when no
  row warns.
- "Seen before" means before this call. Otherwise the sign goes away as soon as the device
  is saved.
- Verifying a removed device again takes it off the removed list, so that "Verified" (which
  shows only when no row warns) is not shut off from it for good.
- The rule goes by user id and key together. A verified key under another user id is not
  verified, and gets the same warning.
- **The name match** compares the device's display name and username, ignoring case, spaces
  and look-alike letters, against both the name saved at verifying and the one shown now. A
  server can hand a new user id the name of someone verified, so a bare "code not compared"
  is not enough. The warning never turns into "verified"; only comparing a code does that.
- If the server now gives a verified person another name, the app shows the name they were
  verified under as well.
- One person's devices are verified one by one. No sign says "verified" for a whole call.
- Only the person can make something verified. The app never does that by itself, and
  nothing that a server sends can.
- The person can see everyone they verified, and remove each one. If someone says that they
  lost a device, removing it is what protects against that device together with a dishonest
  server. An honest server already refuses it once it is signed out.

[Whisper keys](whisper-keys.md) uses the same list for people in other channels. A whisper
group has person codes too, with the label `null9 whisper person code v1`.

### What this does not do

- The Null9 server keeps no list of device keys. It has no use for one, and apps would not
  believe it.
- Someone who can read the unlocked key store has the device key and can pretend to be this
  device.
- Approving a new device from an old one, and backing up keys, come later.

### How verifying is tested

1. Two people verify each other, both apps restart, and the next call shows both as
   verified. After one signs out and in again, the other app gives the warning.
2. A changed server gives another key under a verified name, a verified key under another
   user id, and a new name for a verified person. None is shown as plainly verified.
3. A changed server adds a device of its own and swaps the names of two people for one
   of the apps. Their call codes match, and their person codes do not.
4. All platforms work out the same person code, whoever is first in the group.
5. The key store is missing, refuses to save, holds a damaged entry, or comes back empty.
   The app says each time what was lost.
6. Signing out, deleting the account, and a sign-in that the server ended leave exactly what
   the table says.
7. The key is in no log, no file of the app outside the key store, and no message.

## What the Null9 server must do

The exact format is in [call-key-messages.md](call-key-messages.md).
All messages travel over the app's signed-in connection. MLS messages are opaque bytes
in the standard encoding.

| From | Message | Contents |
| --- | --- | --- |
| App | Join | Call, key package |
| Server | Create group, or wait to be added | Call, group id, the server's signing public key |
| Server | Proposals | Epoch, list of proposals |
| App | Group created | Group information and member tree, so that the server can follow the group |
| App | Commit | Epoch, commit, welcome if someone was added |
| Server | Commit accepted | Epoch, commit. When sent again, the proposals it refers to go first |
| Server | Welcome | Epoch, welcome, confirmation tag, to the new person only |
| App | Ready | Epoch |
| App | Rejected | Epoch, and whether it was a commit or a welcome |
| Server | Everyone ready | Epoch |
| App | Out of step | Epoch. For an app that missed messages. The server removes the device and lets it join again |
| App | Still in a call | Call, group id, epoch, confirmation tag. Sent on every reconnect |
| Server | Join again | Call, and the new group id if there is one |
| Server | Call ended | Call, and why. The app stops sending and playing |

The server must:

- take the sender's identity from the session, never from the message, and check that a
  key package carries that same identity
- follow the public side of the group with OpenMLS, and apply the same rules as the
  apps. Commits and proposals must use MLS's plain format, because OpenMLS encrypts them
  by default
- limit how often joins may change a call's epoch, and put joins and leaves that arrive
  close together in one change. Removals never count towards the limit and never wait
  for it
- accept a commit with no proposals only when the hourly key change is due
- save removals, strikes, and each group's public side with its latest commit and
  proposals, as described under "When the Null9 server restarts". This shows who was in the call, so
  delete it when the call ends
- show a moderator "not yet removed" until the epoch has changed and the media server has
  disconnected the person
- keep the commits of the current call, with their proposals, in memory, so that someone who reconnects can
  catch up, and delete them when the call ends
- limit key packages to 512 bytes, other messages to 64 KB, calls to 100 devices, and how
  often a device may join, report being out of step or reject a commit
- have one signing key per server, created on the machine and kept with its other secrets

## What this does not stop

- **Whoever runs the server** can see who is in a call, who speaks and when, and packet
  sizes. LiveKit reads a loudness value from each audio packet, so turning off quiet
  detection would not hide this. The app sends voice at a constant bitrate, which hides
  what packet sizes reveal. See [voice settings](voice-settings.md). A share in AV1 also shows
  which frames build on which others, and which ones are key frames.
- **People who can see the channel** can see who is in its call, who is talking, and who is
  muted or deafened, also without joining. They can't hear it. The Null9 server passes this on and keeps none of it.
- **A member faking another member.** Everyone in a call can work out every sender's
  key, so someone who also controls the media server could fake another member's audio
  or share.
- **A member disrupting a call.** Someone allowed into a call can interrupt it, with
  broken commits or false reports, until a moderator removes them. They cannot use this
  to listen after they are removed, or to hide.
- **Withheld removals.** Removing someone relies on an honest Null9 server. A hostile one
  can hold back the removal, and the person can keep decrypting if they still get the
  packets. They stay in the member list until they are really out.
- **A short overlap.** With honest servers, a removed person's keys stop being used about
  2 seconds after the commit, by everyone who receives it. The commit itself can take
  500 ms longer for each unresponsive person whose turn comes first.
- **People out of contact.** Someone who has lost the Null9 server uses the old keys until
  they are back. Then only the media server keeps the removed person from hearing them,
  by having disconnected that person. This fails if the media server is hostile, or while
  the Null9 server is down or cannot reach it.
- **Replays.** A hostile media server can repeat any packet while its key is still held,
  which can be over an hour, and can swap one person's tracks, such as microphone and
  screen sound.
- **Faking by a removed person.** With the media server's help, they could fake audio
  until the old keys are overwritten.
- **Blocking.** A hostile server can always refuse, delay or end a call.
- **Reading the app's memory.** OpenMLS's own store deletes old secrets without
  overwriting them first, so someone who can already read the app's memory might find
  them. Nothing is written to disk. The library overwrites its media keys. The app
  overwrites its own copies too, but Dart may have moved them and left others behind.
- A device that is already compromised, or a person who records the call.

## What gets built when

| Step 2 | Step 3 | Step 7 |
| --- | --- | --- |
| The group, commits, welcomes and recovery | Device keys remembered between calls | Outside security review |
| Keys for each sender, changed on every join and leave | Verifying a person once | Protection against future quantum computers, if the standard is ready |
| Member list from the group, call code, new-device warnings within a call, safe failure | Approving a new device from an old one | |
| The server messages above | | |

## How step 2 is tested

A throwaway program with OpenMLS 0.10.0 has already shown that the server can propose
changes, that two people committing at once is recoverable, that an app can refuse an
unapproved guest, and that keys change after a removal, with OpenMLS refusing to give
the removed person new ones. It also showed that a server can load its saved public side
of a group and follow the next change, and that a welcome into another group has a
different confirmation tag. It ran on one machine, with storage in memory and no media.

[Issue 9](https://github.com/Sinoffate/null9/issues/9) needs automated tests
for each rule under "Joining, leaving and being removed", "Media keys" and "Failing
safely", and a check that every platform works out the same key. They include:

- a commit with a broken membership tag, sent by one member of a call of four. The other
  three end up together in a new group that the sender did not create
- a commit that removes someone from a call of three, rejected by their friend. The new
  group does not include the removed person, who cannot decrypt anything sent in it
- a removal while one other person has lost the Null9 server but not the media server. The
  removed person hears nothing more from them, also after trying an old token again
- someone in a call of three who misses a proposal and its commit, then reconnects. They
  carry on, with no new group and no strike
- a first person adding a second, which starts no new group
- a welcome into a different group with the same id, which the new person refuses
- a person who returns with a different device key after the code was compared
- a Null9 server that restarts during a call, with and without a removal waiting, followed
  by a new person joining. Everyone ends up in one group, except the person removed
- the same restart while two members report an older epoch, which the server ignores
- someone who crashes while alone in a call and joins again

For [issue 13](https://github.com/Sinoffate/null9/issues/13), the security
engineer runs changed servers that try to:

1. record and play a call
2. tell the app that a track is not encrypted
3. add a device without the app showing it
4. put two people in separate groups and pass audio between them
5. send audio in someone else's name
6. keep a removed person's keys working after the commit that removes them

The attempts include changing what the server says about tracks and codecs, and forcing
reconnects. Test 5 has two parts. A server that pretends to be someone from the start must
be caught by comparing the call code. After that comparison, no server may be able to do
it without the app announcing a new device and showing the code as not compared.
