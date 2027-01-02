# Direct connections

How calls, messages and files between two people go straight from one device to the other, without
passing through the Null9 server. Planned for release 0.5.0. The server's part is built, and the app sends
messages and files this way. Calls still go through the server. This adds to
[direct messages](direct-messages.md): keys, codes, devices, blocking and history stay as they are there.
[Decision 0017](decisions/0017-direct-connections.md) has the choices behind it.

The project owner decided on 2026-12-30:

- Private calls and messages go directly between the people's devices. They should not be stored on the server,
  or use its bandwidth.
- When someone is away, the server holds a sealed copy of the message until they are back, and deletes it once
  it is delivered.
- When two networks don't allow a direct connection, that call goes through the server, sealed, and the app says so.

## What goes where

| What | Between two people | In a group of up to 10 |
| --- | --- | --- |
| Voice, cameras, shared screens | Directly. Through the server only if no direct connection works | Through the server |
| Messages and files | Directly if every device of both is connected. Otherwise the server holds them | The server holds them until everyone has them |
| Who joins and leaves, in small sealed or signed steps | Through the server | Through the server |
| Ringing, and finding each other | Through the server | Through the server |

**Why the server still takes part:** two devices can't find each other alone, and somebody has to say which change to a
conversation came first. That stays with the server, which can read none of the messages.

**Why not groups:** each person would have to send everything to everyone else. By the
[estimates for a server](self-hosting.md#how-much-upload-speed-you-need), a share to nine people takes 45 Mbit/s of upload from
the person who shares. A group of ten also needs 45 direct connections, and all of them would have to work.

## The internet address

A direct connection shows each device the other's internet address. That tells roughly where someone is, and
lets the other person flood their connection. Through the server, nobody but the server sees it. So:

- **Only between people who accepted each other.** A request, someone new, a blocked person or a group never
  leads to a direct connection.
- **In a call, only after answering.** Ringing, declining and missing a call show nothing. An app doesn't even collect its
  addresses before its person answered.
- **Outside a call,** an app connects only when its person opens that conversation or sends something there, and the other
  device agrees only if its person accepted the first one. This does tell the other device that this one is online.
- **The app asks first.** Before the first direct connection of all, it says: "Tess will be able to see your internet
  address." The choices are "Connect directly" and "Always use the server". Until the person chose, nothing connects directly.
  So this keeps to [safe settings first](childrens-privacy.md#rules-for-every-feature).
- **The choice is a setting,** "Connect directly", for everyone they accepted, now and later. If either person has it off, everything between
  them goes through the server. The other one isn't told why.
- **No outside company is asked.** An app learns its own address from the Null9 server on port 3478, as in every call.
- Addresses are never logged, by the app or the server, and never shown on a screen. The other device could still
  read them, so the app never promises that it hides them.

## How two devices connect

1. One app sends an **offer** through `/live`: what it can send, a fingerprint for the connection, and its addresses. The
   server passes it to the other person's device and stores nothing.
2. The other app checks the rules above and answers. A refusal, an old app and a device that is off look the
   same: no answer.
3. Both try all pairs of addresses at once, IPv6 and the local network too. That is ICE, in the WebRTC library that
   the app has already.
4. When the network changes, they try again through the server without ending what is going on.

**The server could lie here,** and pass on its own fingerprint to stand in the middle. So nothing may depend on this
connection being private:

- Sound and pictures are sealed with the media keys of the call's own MLS group, exactly as in a call through the server.
- Messages are the same sealed MLS messages. Files are sealed with their own key.
- Everything else that comes over the connection is dropped unread.
- So a server in the middle gets what it would get if it carried the call: sealed bytes, sizes and times.

No new cryptography is needed, and no new library.

## Calls between two people

- **Ringing** is as in [direct messages](direct-messages.md#calls-in-a-conversation). The device that answers connects to the
  device that called. The server makes the MLS group for the call and orders its changes, as for a channel.
- **One device each.** Someone who joins from a second device moves the call there.
- Both devices also check that the other is in the group of the conversation, before any key is used. They go by its current epoch, and check
  again with each new one. A device that was taken out of the conversation gets no keys, and a call with it ends at once.
- **If there is no connection after 5 seconds,** or one breaks and doesn't come back in 5 seconds, both join a call on the
  media server, as in a channel. The keys and the group stay the same. The app shows "Through the server", and why: no
  direct way was found, or someone turned it off.
- A call that moved to the server stays there until it ends. Moving back and forth would interrupt it each time.
- **Nothing is sent or played** until the encryption of that direction is on, on both ways, as in every call.
- **If the Null9 server goes down,** a direct call goes on. Nobody can join and keys don't change until it is back.
- **Leaving, a block and a revoked device:** the server can't cut a direct connection. The app of whoever blocks or hangs up
  closes it at once. For anything else, each app closes it when the group of the call says that the other device is out.
- **Quality:** the same settings for voice as in a call through the server. Pictures follow what the connection can take. The app
  shows ping, lost packets and jitter as in a channel.

**Shared screens:** the [share part](../app/share_part/README.md) uses a connection of its own, with LiveKit's kit. It has to
learn to connect directly too. Until then, a screen in a direct call is shared by the app itself, which means the
processor encodes it.

## Messages between two people

A message keeps its place in the conversation's [line](direct-messages.md#does-mls-work-for-people-who-are-offline). Only its
contents take the direct way.

1. The app seals the message once, as it does now, and stores it in its outbox.
2. If every device of both people is connected directly, it sends the server a **place**: the number that the message will
   have, and the SHA-256 of the sealed bytes, without the bytes. Otherwise it sends the sealed message itself, as described in
   [direct messages](direct-messages.md), and the server holds it until each device has it.
3. After the server gave the place a number, the app sends the sealed bytes directly. Each device checks the hash, waits until it has
   everything before that number, stores the message and then says `have`.
   It says so to the server as always, and to the sender directly, too. Only then does the sender's app show the
   message as sent.
4. If a device hasn't said so after 5 seconds, the sender uploads the same bytes for that number. The outbox keeps them until
   every device has them or the upload is done, also after a restart.

**The hash is not what makes this safe.** It only finds damage early. What counts is that each device checks the MLS message itself, with
its signature and epoch, when it opens it.

**What stays true:** one order for everyone, a removal before the next message, no keys of earlier epochs, unread counts, and
a sign when something is missing.

- **A place can stay empty** if the sender's device goes away between the steps. The server ends such a place after 30 seconds, or at once when
  a commit comes, so that nobody can hold up a removal. The others go on. The sender then sends the message again under a new number, with the same id. Whoever had it
  already ignores the second one. So this message can stand a few places apart on the two devices.
- **A place whose contents are missing holds up nobody who writes.** If only messages come after it, an app goes on
  sending, also a removal, and reads on once the contents are there or the place has ended.
- **An ended place leaves no sign.** If its message never comes again, the count in the sender's next message shows that one is missing.
- **The server checks for an old place** in the same lock as the next request in that conversation, not only by a timer. The number of a
  place that ended stays, and every device says `have` for it, also one that got the contents.
- **The server saves storage, not much traffic, for text.** A place is about 200 bytes, and a short sealed message about 320. For
  files, all of the traffic is gone.
- **A phone that sleeps isn't connected.** So a message to someone with a phone usually waits on the server, sealed, until
  that phone has fetched it. The quiet connection says that there is something, as in
  [Notifications](direct-messages.md#notifications).

**Files:** the same, with the file's id. The sender offers the sealed file, and each device fetches it in pieces and can go on
where it stopped.

- A device that isn't there gets it from the server, which deletes it once every device has it, and after 30 days at the latest. Before this
  design, files stayed on the server until someone deleted them.
- So apps fetch files by themselves and keep them on the device: up to 25 MB each at once, larger ones when the person
  presses Load. The app says until when a larger one is there.
- A file that nobody began to fetch within 30 seconds goes to the server. So does one whose connection ended, and one that is
  still only on the sender's device when the app starts again. The app fetches by itself only from people whose request was accepted.
- A device says that it has a file only after it opened all of it, because the server then deletes it.
- A device that is added later can fetch files from any other device in the conversation that has them, while they are connected. The
  [copy of the history](direct-messages.md#history-on-a-new-device) brings the messages with the keys, and the files too if the person wants that. The
  [locked backup](direct-messages.md#the-locked-backup) holds the keys of files but not the files, so it brings back text, and
  only those files that are still on the server.

## What the server still learns

It knows who writes to and calls whom, when, and how large a message is, as in
[What the server learns](direct-messages.md#what-the-server-learns). In a direct call it doesn't see how
much is said or shown. It knows both internet addresses, because both apps are connected to it.

## What this does not stop

- The other person can read your internet address with a changed app or a network tool.
- A direct call between two homes takes the upload of both. Someone with a slow connection may do better through the server,
  and can turn direct connections off.
- Whoever watches one of the two networks sees that these two addresses talk to each other.

## Messages between app and server

These add to the [interface](direct-message-interface.md). An app that doesn't know them ignores them, and everything then goes through
the server.

| Request | Body | Answer |
| --- | --- | --- |
| `GET /me/direct`, `PUT /me/direct` | One more field, `connect_directly`: `null` until the person chose, then `true` or `false` | |
| `POST /conversations/{id}/signal` | `to`: a session id, `connection`: a UUID, `data`: up to 16 KB | `204`, always the same |
| `POST /conversations/{id}/messages` | `sha256` and `size` in the place of `message` | `number`, `sent_at`, or `409` with `stale` while `direct` is `false` |
| `PUT /conversations/{id}/entries/{number}/message` | The sealed bytes. Only from the device that has that place, and only with that hash | `204`, or `409` with `stale` when the place has ended |

- [The interface](direct-message-interface.md#direct-connections) has the details, and what was added when it was built.
- `POST /files/{file}/have` says that a device has a file or doesn't want it. The server deletes the file after the last one.
- A file is announced before the message is sealed, because its id is inside. If its contents reach the server later than the message,
  `direct_file` on `/live` tells the devices.
- An entry whose contents travel directly has `data: null`, `sha256` and `size`. One that ended has the kind `ended`.
- `direct_signal` on `/live` carries `conversation_id`, `from`: a session id, `connection` and `data`. It is never stored. `POST` answers
  `204` whether or not it was passed on, so it says nothing about blocks or who is there.
- A signal can also go to another device of the same person in that conversation, because a message goes directly only if every device
  is connected.
- The server passes a signal on only in a pair that is open, that both accepted, and where both have `connect_directly` on. Both
  devices must be approved. The app checks the same. At most 60, then 2 a second.
- A conversation has `direct`: whether the server would pass signals on. It is `false` in the same way for a block, a closed pair and either
  person's setting, and never says why.

## Between the devices

Each piece over the connection starts with one byte for its kind and 8 bytes for the number of an entry, the highest first.

| Kind | Then | Meaning |
| --- | --- | --- |
| `1` | The sealed message | The contents of that entry |
| `2` | Nothing | This device has stored that entry, which came directly |
| `3` | The id of a file, 16 bytes. The number is a place in the sealed file | Send me what is there, up to 65,511 bytes |
| `4` | The same id and number, then the bytes | What was asked for, or nothing if it isn't here |
| `5` | The id of a file. The number is 0 | This device has all of that file |

- Contents count only if they come from the device that the server names for that entry and have its hash. At most 64 of each
  device wait for something before them. Anything else is dropped.
- A file is given only to devices of the conversation that its message is in. The one that fetches asks for 16 pieces at a time, so
  it decides how fast they come, and it writes nothing that it didn't ask for. After 10 seconds without a piece it asks elsewhere.
- An app connects to every other device in the conversation when its person opens it, starts to write or sends. After a
  device didn't answer, it waits 30 seconds, and twice as long each time up to 8 minutes. After 5 minutes in
  which nothing is written, the connections end.
- If both ask at once, the offer of the device with the lower session id counts.
- Nothing connects while a device in the conversation is one that nobody confirmed.

## What was tried

A throwaway test on 2026-12-30 in the app's own media library, `flutter_webrtc` 1.8.0, with the settings of
[call keys](call-keys.md#media-keys). Two connections in one program on one Linux machine, without LiveKit's kit:

| Question | Result |
| --- | --- |
| Can the app seal and open voice on a connection that LiveKit's kit didn't make? | Yes |
| What is heard with a key that the receiver doesn't have? | Nothing. The packets arrive, and none is decoded. As in calls, the library doesn't report it |
| Does the sound come back once the receiver has that key? | Yes |
| What is sent without a key? | No packets at all |
| Can a file go over the same connection? | Yes. 20 MB arrived whole in 4.6 seconds, and sound was decoded afterwards |

An app takes only addresses in numbers from the other side, because the media library would look up a name at somebody outside.

The part of the app that connects two devices, `app/lib/direct_connection/`, has shown more in its own tests, on Linux:

- **WebRTC notices a break only after 5 seconds.** It then came back within 1.5 seconds once the network did. That is fine for messages. A call has to
  notice sooner, by the sound that stops arriving, or people hear nothing for 10 seconds before it goes through the server.
- **When UDP is blocked,** the two devices find each other over TCP if their networks let them.

Four devices of two people, in one program on one Linux machine with a real Null9 server, wrote to each other on 2026-12-30. The
server's database had only places without contents, apart from the message to a device that was off. All four had the same order, also
with 40 messages written at once. A file of 20 MB reached the three others without going to the server. When one of the devices was
off, the file was uploaded once and fetched once, and then the server had none left.

Not tried yet, and the first steps of the build:

- Windows and Android, pictures, two machines, and real networks between them.
- Moving a running call to the media server without losing more than a second of sound.
- Sound while a file is being sent. The file must not crowd it out.
- How many calls connect directly between real homes and phones. In
  [one large sample of Chrome calls](https://medium.com/@fippo/what-kind-of-turn-server-is-being-used-d67dbfc2ff5d), 17.7% needed a relay.

## Order of the build

1. The rest of the trial above.
2. The server: signals, places and `connect_directly`.
3. Messages and files, after direct messages work through the server.
4. Voice calls, then cameras and shared screens, with [#484](https://github.com/Sinoffate/null9/issues/484).
5. The share part.

## How it is tested

1. Two apps on two networks call each other. The media server gets no traffic, counted on its port.
2. With direct traffic blocked between them, the call still works, through the server, and the app says so.
3. The direct way is cut in the middle of a call. It goes on through the server.
4. A changed server swaps the fingerprint and stands in the middle. It gets no sound, picture, text or file name.
5. A changed server passes on a signal from a stranger, a blocked person, before an answer, or with the setting off. The app sends no
   address.
6. A message sent directly: a search of the database finds a place and no contents.
7. The sender's app is killed at each step. No message is lost or doubled, and everyone has the same order.
8. A member who is about to be taken out sends places without contents. The removal isn't held up.
9. Someone's second device is off. It gets everything when it is back, and then the server holds nothing.
10. With the Null9 server stopped, a direct call goes on.
11. During a direct call, the other device is taken out of the conversation. The app ends the call and sends nothing more.
