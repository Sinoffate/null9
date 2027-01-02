# Direct message interface

The exact messages behind [direct-messages.md](direct-messages.md), which explains why each one
exists and what must be checked. If the two disagree, `direct-messages.md` wins. Planned for
release 0.5.0, for the server ([#481](https://github.com/Sinoffate/null9/issues/481)) and the
app ([#482](https://github.com/Sinoffate/null9/issues/482)) to be built side by side. The server's part
is built.
That includes the server's part of [direct connections](direct-connections.md).

## Basics

- The [basics of the server interface](server-api.md#basics) apply: addresses start with
  `/api/v1`, bodies are JSON, and errors have a `code`.
- Binary values, MLS messages, `group_id`, `epoch` and `confirmation_tag` are written as in
  [call-key-messages.md](call-key-messages.md#how-messages-travel). So are the
  [group settings](call-key-messages.md#group-settings), with these differences:

| Setting | Value |
| --- | --- |
| Wire format | Plain for proposals and commits. Private for messages |
| Proposals in a commit | By reference: every open one of the line, which is a member's own leaving or a removal by the server. Written out: additions, and removals of one's own other devices or of someone taken out |
| Key package extensions | None, or `last_resort` alone |
| Member extensions | None. A member's capabilities may name `last_resort` |
| Padding | Messages are filled up to a multiple of 256 bytes |
| Past epochs | None are kept |

- **Unknown things are ignored:** fields, live messages and kinds of content that an app doesn't know.
- The server takes the device from the session, never from the body.
- A conversation that the person isn't in answers `404`, as if it didn't exist.
- **Only devices that have sent key packages** get anything described here. So an app of 0.4 never does.

## This device

| Request | Body | Answer |
| --- | --- | --- |
| `GET /me/direct` | | See below |
| `PUT /me/direct` | `who_may_write`?, `connect_directly`? | `204`. What is missing stays as it is |
| `PUT /me/key-packages` | `packages`?: a list, `last_resort`? | `left`, the number of unused ones |
| `POST /me/direct/ask` | | `204`. This device wants to be approved |
| `POST /me/direct/start` | `group`, `nonce`, `start_over`?, `password`?, [proof](server-api.md#two-factor-sign-in)? | `201`, the own conversation |
| `POST /me/direct/devices/{session}/approve` | | `204`. From an approved device, for one that is in the own group |

`GET /me/direct` returns:

| Field | Meaning |
| --- | --- |
| `server_key` | The key that the server makes proposals with, the same as for calls |
| `who_may_write` | `ask` at the start, `everyone` or `nobody`. Friends can write with each of them |
| `connect_directly` | `null` until the person chose, then `true` or `false`. Only `true` counts as on |
| `state` | Of this device: `new`, `waiting` or `approved` |
| `own_conversation` | An id, or `null` if the person never started |
| `devices` | The person's devices: `session_id`, `name`, `state` |
| `packages_left` | Unused key packages of this device |

- **Key packages:** at most 50 unused ones for each device, 512 bytes each, valid for at least another
  24 hours. A new `last_resort` replaces the old one. The server deletes all of them when the
  sign-in ends.
- **`start`** makes the own group, with this device alone. It then counts as approved. The app does this
  by itself on someone's first device. While the person has an approved device, it answers `409`,
  unless `start_over` is `true`. That needs `password` and the second step.
  The server then makes a new own conversation, and the other devices become `new`. They stay in their
  conversations, where they can still read, write and leave, and make the commits that writing needs. They can't start
  conversations, fetch key packages, or commit in an own group. A smart card signs this with purpose 5, next to
  [the others](server-api.md#two-factor-sign-in).
- **Another device key** in the key packages of the same sign-in makes the device `new`. The server deletes the packages
  with the old key, and proposes to remove the old member everywhere.
- **An approved device without a valid key package** stays approved. It is only not handed out, and waits again in
  its person's conversations once it has sent new ones.
- **Approving:** the approved device adds the waiting one to the own group with a commit. Both
  screens show the code. Once the person has confirmed it there, that device sends `device_approved` in the own conversation
  for every approved device, itself and the new one included,
  and then `approve`. Only now does the server give out key packages of that device, and list it as
  waiting in the person's conversations.
- **A device that was approved before** and comes back with the same device key is added and approved
  without a code, unless its key was [revoked](direct-messages.md#a-lost-device).
- "Not mine" is `DELETE /me/sessions/{session}`, and `device_revoked` for a key that the own group had approved.

**The code** has twelve groups of five digits, made as the
[person code](decisions/0008-saved-device-key-and-person-code.md), with the label
`null9 own device code v1`.

## Conversations

| Request | Body | Answer |
| --- | --- | --- |
| `GET /conversations` | | `conversations` |
| `GET /conversations/{id}` | | One |
| `POST /conversations/key-packages` | `user_ids` | `devices` |
| `POST /conversations` | `kind`, `user_ids`, `group`, `nonce` | `201`, the conversation |
| `POST /conversations/{id}/key-packages` | `user_ids`? | `devices`: all that wait here and that this person may add, and those of new people |
| `POST /conversations/{id}/group` | `group`, `nonce` | `204`. Only while `needs_group` is `true` |
| `POST /conversations/{id}/accept`, `/decline` | | `204` |
| `POST /conversations/{id}/leave` | `nonce`, `group_id`?, `epoch`?, `proposal`? | `number`, `sent_at`. The device's own removal. The person is no longer in the conversation |
| `PUT /conversations/{id}/read` | `number` | `204` |
| `PUT /conversations/{id}/notifications` | `level`: `all` or `nothing` | `204` |
| `GET /me/blocks`, `PUT` or `DELETE /me/blocks/{user}` | | The one list of blocked people |

A conversation:

```json
{
  "id": "<conversation id>",
  "kind": "group",
  "people": ["<user id>", "<user id>"],
  "run_by": "<user id>",
  "state": "open",
  "group_id": "<group id>",
  "epoch": 12,
  "last_number": 340,
  "last_message": 339,
  "read": 331,
  "level": "all",
  "waiting": [{ "user_id": "<user id>", "session_id": "<session id>", "reason": "new" }],
  "needs_group": false,
  "direct": true
}
```

- `kind` is `own`, `pair` or `group`. `user_ids` never has the person themselves. The server keeps
  at most one pair for two people: `POST` answers `200` with the one that is there, and ignores `group`.
- `state` is `open`, `request` (this person hasn't accepted yet), or `closed` (nobody can write).
  The server doesn't say why something is closed.
- `people` has everyone, also the person themselves. The server doesn't tell who hasn't accepted yet.
- `run_by` made the group, and is `null` in the other kinds.
- `last_message` is the last entry that counts as unread.
- `direct` says whether [signals](#direct-connections) are passed on. That takes a pair that is open and that both accepted, with
  `connect_directly` on for both. It is `false` in the same way for every reason. `direct_changed` comes when someone's setting
  changed it, but not when it was a block or the other person accepting. So look again before connecting.
- `reason` is `put_back` if the device asked for it, otherwise `started_over` if no approved device of its person is in the
  group, otherwise `new`. It is a hint only. The app decides by who may
  add whom, and by the device key.
- **`/me/blocks`** answers with `blocked`, a list of user ids, for every server and device of the person.
  It is the list in `whisper_blocks`. The old address, `/me/whispers/blocked/{user}`, keeps working for older
  apps on that same list. Every change sends `blocks_changed`, and `whispers_changed` as before. `PUT` answers `204`
  for an id that isn't in use too, at both addresses, and stores nothing.
- **`devices`** is a list of `user_id`, `session_id` and `key_package`, with only approved devices. A
  person whom the caller may not write to answers `403` with `not_reachable`, whatever the reason:
  blocked, a setting, no key packages yet, no server in common, a deleted account, or an id that never
  was. The server does the same work for each, and never answers `404` here.
- **Handing out** a single-use key package deletes it in the same transaction.
- **`decline`** ends a request for good. In a pair, the server goes on taking what the other one sends, up to
  the usual 3 messages, and throws it away. In a group, use `leave`, which everyone sees.
- **In a new group for a conversation of the kind `group`,** the app leaves out people who had left the last one. A restored server may have
  them in its list again. Everyone who comes has to come with every approved device, otherwise the answer is `409` with `stale`.
  Whoever was left out is in `waiting`. A pair always needs both people.
- **`needs_group`** is also `true` when no signed-in device is left in the group that hasn't asked to be put back. In an own
  conversation, only an approved device may make the new group. An app that was never in the
  group before has no list to compare, so it treats every device as one that it never saw. If it has a copy, it still
  leaves out those who had left.
- **`leave` without `group_id`, `epoch` and `proposal`** is only for when the group is lost, or no device of this
  person is in it, not counting those that the server already proposed to remove. Otherwise the answer is `409` with `stale`.
- **In a closed pair** the server takes `leave`, and makes its own proposals, but takes no commits. They come before the
  next message if the pair opens again.
- **Before someone accepts,** the limit of 3 messages holds in pairs only. In a group others may have accepted, so
  writing goes on. Whoever hasn't accepted gets one notice, for the request, and no calls. The app covers the text and files.

**`group`** starts a group, and adds everyone at once:

| Field | Meaning |
| --- | --- |
| `group_id` | A random UUID, never used before |
| `group_info` | Of the group at epoch 0, with only this device in it |
| `commit`, `welcome` | Adds every device from `devices`, also the person's own others. Missing if there is nobody to add |

The server checks that it holds exactly the key packages it gave out for this, and all of them. Then
the commit is the first entry, with the `nonce` of the request. Sending the same `nonce` again starts nothing, and gets the answer that
the first request would get now, with `200` in the place of `201`.

## The line

| Request | Body | Answer |
| --- | --- | --- |
| `GET /conversations/{id}/entries?after=&limit=` | | `entries`, oldest first, up to 200, and `has_more` |
| `GET /conversations/{id}/welcome` | | See below |
| `POST /conversations/{id}/messages` | `nonce`, `group_id`, `epoch`, `message`, `quiet`?, `file_ids`? Or [`sha256` and `size`](#direct-connections) in the place of `message` | `number`, `sent_at` |
| `POST /conversations/{id}/commits` | `nonce`, `group_id`, `epoch`, `commit`, `welcome`?, `taken_out`?: user ids | `number`, `sent_at` |
| `POST /conversations/{id}/have` | `number` | `204`. This device has stored everything up to there |
| `POST /conversations/{id}/put-back` | `group_id`, `number` | `204`. This device can't use that entry |

An entry:

```json
{
  "number": 340,
  "kind": "message",
  "group_id": "<group id>",
  "epoch": 12,
  "from": { "user_id": "<user id>", "session_id": "<session id>" },
  "nonce": "<the nonce of the sender>",
  "sent_at": "2026-12-30T08:00:00Z",
  "data": "<base64>",
  "file_ids": []
}
```

- **Numbers** start at 1 for each conversation and have no gaps in what a device gets, starting from
  where it joined. A gap means that the app must ask again. Only a new
  group may start with a higher number. Someone put back or added later starts
  behind their welcome.
- **`erased`** is what is left of a waiting message when its author's account is deleted: `data`, `nonce` and `from` are `null`, and
  `file_ids` is empty. Commits and proposals are never erased, because nobody could go on without them. The app says
  "The server erased a message here", because it has only the server's word for the reason.
- `kind` is `proposal`, `commit`, `message`, `erased`, or `ended`, for [a place that stayed empty](#direct-connections). `from` is `null` for a proposal by the server. For everything
  else it is only the server's word. The app goes by what is in the MLS message.
- **`epoch`** is the one that the entry was made in, and must be the one that the line is in now. Otherwise the
  answer is `409` with `stale`. A message is also `stale` while a proposal is open.
- **`nonce`** is a new UUID for each thing to send. The server looks at it before anything else: if it
  has that nonce from this device, it answers `200` with the first `number` and `sent_at`, also after
  the epoch has changed. It remembers nonces for 30 days. The first entry of a new group has the `nonce` that came with `group`.
- **After `stale`:** read the entries, drop the own commit, or encrypt the message again. Keep the `nonce`.
- **Own messages** come back in the line like any other. MLS can't open one's own, so the app knows
  them by their `nonce`, and compares the bytes. One of this device that it doesn't know
  means that its file is an old copy: stop, and send `put-back`.
- **Leaving** with several devices: the app first commits the removal of the person's other devices, then sends `leave`.
  Signing a device out does this in every conversation. If the app can't reach the server, the server proposes the removal
  once the sign-in has ended.
- **`taken_out`** says that the removals in this commit are of people and not only of devices. The server takes it only from `run_by`, and checks that it fits the commit. Everyone in it once.
- **`have`** never goes backwards. Send it only after everything is stored, at most once a second.
- **`quiet`** is `true` for what should not notify or count as unread, such as a reaction or a correction.

**The welcome.** A device that was added finds `group_id`, `epoch`, `confirmation_tag`, `welcome` and
`number`, the entry of the commit that added it. It answers `404` until then. The server deletes it
after `have` reaches `number`. The app makes the
[checks for a new group](call-keys.md#checks-when-a-group-starts), and compares its owner's
devices with the own group.

### Adding a device that waits

1. The app sees `waiting`, and asks for `key-packages`. It adds no device of its own person while sending is held back there.
2. For a device of its own person: it checks that the own group approved this device key, and commits at once.
3. For someone else's: it leaves `new` alone, because that is for their own device. For
   `started_over` and `put_back` it waits a random 5 to 30 seconds and looks again. If the device
   still waits, it commits. For `started_over`, or another device key than before, each app then holds back what
   it would send there until its person has decided. The device has to be in the group for that, because
   the code to compare comes from it.
4. Whoever wants to write does step 3 first, without the wait.

The server refuses a commit that adds a device which doesn't wait there, except those of new
people, or uses a key package that it didn't give to this device within the last 10 minutes.

### What the server checks in a commit

Everything under [The rules for a group](direct-messages.md#the-rules-for-a-group). Also that new
people can be reached by whoever adds them, that the limits hold, and that a commit with nothing in it is the first by
that device, or 6 days after its last. It follows the public side of each group in the database, in
the transaction that adds the entry.

## Direct connections

How two devices use these is in [direct-connections.md](direct-connections.md).

| Request | Body | Answer |
| --- | --- | --- |
| `POST /conversations/{id}/signal` | `to`: a session id, `connection`: a UUID, `data`: text of up to 16 KB | `204`, also if it was not passed on |
| `POST /conversations/{id}/messages` | `sha256` and `size` of the sealed message in the place of `message` | `number`, `sent_at` |
| `PUT /conversations/{id}/entries/{number}/message` | The sealed bytes themselves, not JSON | `204`, or `409` with `stale` when the place has ended |
| `POST /files/{file}/have` | | `204`. This device has the file, or doesn't want it |

- **A signal** can go to any other device in the conversation, also to one of the same person, because a message goes directly only if
  it reaches all of them. It goes only to the device in `to`, if it is connected, and is never stored. Both devices must be approved, and `direct`
  must be `true`. The answer is `404` only to someone who isn't in the conversation.
- **A place** is an entry without contents: `data` is `null`, and it has `sha256` and `size`. While `direct` is `false`, the answer is
  `409` with `stale`: load the conversation again, and send the message itself.
- **Bringing the contents:** only the device that took the place can, and only bytes with that size and hash.
  Every device that hasn't sent `have` for it then gets the entry again, with `data`. Doing it twice is fine.
- **A place ends** when it is still empty after 30 seconds, or at once with a commit or a new group. Its kind becomes `ended`, with `data`,
  `sha256` and `size` left out or `null`, and everyone gets it as `direct_entry` again, also whoever had the contents. Its number stays, so send
  `have` for it as for any other. It no longer counts as unread. The device that took it sends the message again, with the same
  or a new `nonce`, and may name the same files.

## Inside a message

The plain text of an MLS message is JSON in UTF-8, up to 40,000 bytes:

```json
{ "v": 1, "id": "<message id>", "count": 17, "sent_at": "2026-12-30T08:00:00Z", "kind": "text", "body": "Dinner at eight?" }
```

- `id` is a new UUID. `count` goes up by one with each message of this device in this
  conversation, across groups. It is the same when a message is encrypted again.
- The author is the member of the group who sent it.
- `quiet` is `true` in here too when the request said so. The entry doesn't pass that on, and an app that doesn't know the
  `kind` needs it. If the two differ, this one counts, because the sender signed it.
- An app ignores an `id` that it has already.

| `kind` | Other fields | `quiet` |
| --- | --- | --- |
| `text` | `body`?, `reply_to`?: a message id, `files`?: up to 10, `voice`?: `true` for a voice message, `length_ms`? | no |
| `edit` | `of`, `body`. Only by the author of `of` | yes |
| `delete` | `of`. Only by the author | yes |
| `react` | `of`, `emoji`, `on` | yes |
| `name` | `name`: the group's, up to 100 characters. Only in a group | yes |
| `nothing` | Nothing. For taking a place in the line | yes |
| `device_approved` | `user_id`, `session_id`, `device_key`. Only in the own conversation, from an approved device | yes |
| `my_devices` | `device_keys`: a list. The author says that these devices in the conversation are its person's. Only keys that the own group approved, and only of members with the author's own user id | yes |
| `device_revoked` | `device_keys`: a list of the author's person's devices that nobody should trust any more. In the own conversation and in every other one | yes |
| `backup` | `key`: the backup key, or `null` when it was turned off or waits for a new code. Only in the own conversation, from an approved device | yes |
| `history` | `session_id`: the device it is for, `file`. Only in the own conversation, from an approved device | yes |
| `history_files` | `session_id`: the device they are for, `files`: up to 10 of `{ "id", "sent_as" }`. Only in the own conversation, from an approved device | yes |

An app shows "This needs a newer version of Null9" for an unknown `kind` that isn't `quiet`, and also for
a higher `v`. Something about a message that the app doesn't have is kept for when it arrives.

**A file** in `files` is `{ "id", "name", "size", "type", "key" }`. `size` is that of the readable file,
`type` its media type, which the app doesn't rely on, and `key` 32 bytes.

## Files

As for [channels](server-api.md#files), with these differences:

| Request | Body |
| --- | --- |
| `POST /conversations/{id}/files` | `size` of the sealed file. No name |
| `PUT /files/{file}/content`, `GET /files/{file}`, `DELETE /files/{file}` | As for channels. The sender may delete it also after sending |

- A file belongs to the conversation once an entry names it in `file_ids`. Only people in it can load it.
- **Until when:** each device sends `POST /files/{file}/have` once it has stored a file, or when it doesn't want it. The
  server deletes the file when every other device that was in the conversation has done so, and 30 days after it was announced at the latest.
  While the message is a [place](#direct-connections) without contents, the file stays.
  A device says so as well for the files of a message that it had already.
- **A file that goes directly** is announced first, because its id is in the sealed message. A place may name it before its
  contents are on the server. If a device doesn't get it, the sender uploads it later, and `direct_file` tells the others.
- `name` is left out everywhere. The server gives the download a name made from its id.
- A file named by an entry in the own conversation is deleted by the app of the device it is for, once it has stored what is in it.
  Otherwise the server deletes it after 7 days. The server keeps which devices still need a file, but not who loaded it.

**The sealed form,** version 1: the byte `0x01`, then the pieces. Each piece has 65,536 bytes of the file, and the
last one has 0 to 65,536. Each is sealed with AES-256-GCM and grows by a tag of 16 bytes. The nonce has
12 bytes: 7 zero bytes, the number of the piece from 0 as 4 bytes with the highest first, and `1` for the
last piece, otherwise `0`. That is `EncryptorBE32` in `aead-stream`. The zero bytes are safe because a
key seals one file, once. Sealing anything again takes a new key.

**The history file** holds one JSON text for each line, sealed like any other file. The first line is `{"v": 1}`. An app refuses
a higher `v`, and says that it needs a newer version. Then each conversation has one line about itself, before its messages:

```json
{ "conversation_id": "<id>", "kind": "pair", "people": ["<user id>", "<user id>"], "number": 340, "seen_at": 1798617600000, "read": 331, "missing": [] }
{ "conversation_id": "<id>", "number": 1, "sent_at": 1798617600000, "from": { "user_id": "<user id>", "session_id": "<session id>" }, "device_key": "<base64>", "message": "{\"v\":1, ...}" }
{ "conversation_id": "<id>", "number": 12, "sent_at": 1798617600000, "news": "taken_out", "by": "<user id>", "about": ["<user id>"] }
```

- Times are in milliseconds since 1970.
- `kind` is `pair` or `group`, never `own`. `people` is empty for a group.
- `number` is the last entry that the old device knows of, `seen_at` its time, and `read` how far the person has read.
- `missing` has what the old device doesn't have itself: `first` and `last`, the entries, `until`, and `since`, which is `null`
  if that device wasn't there before.
- `message` is the text that was in the MLS message, letter for letter. `doubtful` is `true` for one from a device that nobody
  vouched for, if it would change something older. It is left out otherwise.
- Only messages that people see go along, and what corrects, deletes or reacts to them. Deleted ones don't.
- `news` says who came and went in a group: `added`, `taken_out` or `left`. `by` did it, or is the one who left, and is `null` for the
  server. `about` has the others that it happened to. Several can have the same number, and their order counts.
- The new device takes `news` only for entries that it said were missing, and ignores any other word there.
- The new device skips ids and numbers that it has. It ignores a line without `kind`, `message` and `news`. Anything else
  that doesn't fit makes the whole file unusable.

**Files of older messages** follow the history file, if the person wants that. The old device uploads the sealed file that it
keeps once more, byte for byte, as a file of the own conversation. A `history_files` entry then says which one it is: `id` is the
file's id in the older message, and `sent_as` the new one, which is also in `file_ids`. It holds no key.

- The new device first takes every `history` that waits. It then keeps a file only if a message that it has names `id`, and
  the key in that message opens all of it. Anything else it drops. Either way it then deletes `sent_as` from the server.
- The old device has at most 500 MB waiting there at once. It learns with `HEAD /files/{file}` which ones are gone.

## The locked backup

Explained in [direct-messages.md](direct-messages.md#the-locked-backup). For approved devices only.

| Request | Body | Answer |
| --- | --- | --- |
| `GET /me/direct/backup` | | `version`, `index`, `updated_at`, `size`. `404` without one |
| `POST /me/direct/backup/parts` | `size` | `201`, `id` |
| `PUT` or `GET /me/direct/backup/parts/{id}/content` | The sealed part | As for files |
| `PUT /me/direct/backup` | `replaces`, `index`, `parts`: the ids of all parts | `version` |
| `DELETE /me/direct/backup` | | `204` |

- **`replaces`** is the `version` that the app saw, or 0 if there was none. If another device was faster, the answer is `409` with
  `stale`: read the new index and try again. `version` goes up by one each time, also after `DELETE`.
- The server puts the new index in place and deletes the parts that only the last one named, in one transaction. A part that no index has
  named yet stays for 24 hours, so another device can still use it. `DELETE` takes those too.
- **Without a backup,** also after `DELETE`, `replaces` is 0, and the next `version` goes on from the last one.
- **`parts`** must be uploaded already. If one is missing, for example because it waited too long, or is there twice, the answer is
  `400` with `invalid`.
- `size` in the answer is that of the index and all parts together, sealed.
- The parts are not reached under `/files`, and nobody else can load them.

**The keys.** The code is 20 random bytes, written in Crockford's Base32 as 32 characters. When reading it, the app ignores
spaces, hyphens and capitals, and takes an O for a 0 and an I or L for a 1. All keys are made with HKDF-SHA256, and have 32 bytes:

| Key | Secret | Salt | Info |
| --- | --- | --- | --- |
| Backup key | The 20 bytes of the code | None | `null9 backup v1`, then the 16 bytes of the user id |
| Key of the index | Backup key | The 32 random bytes in front of it | `null9 backup index v1` |
| Key of a part | Backup key | The 32 random bytes in front of it | `null9 backup part v1` |

No slow function for passwords is needed, because nobody chooses the code and 160 random bits can't be guessed.

**The sealed form,** version 2, for the index and each part: the byte `0x02`, 32 random bytes, then the pieces as in version 1. The
random bytes are new each time that anything is sealed, so no key seals two things.

**A part** has the lines of the history file. **The index** is one JSON text, with every part:

```json
{ "v": 1, "parts": [{ "id": "<part id>", "sha256": "<base64>", "size": 16433, "numbers": { "<conversation id>": [[1, 340]] }, "deleted": { "<conversation id>": [[17, 17]] } }] }
```

- `sha256` and `size` are those of the sealed part.
- `numbers` are the entries that the part covers, as a list of `[from, to]` for each conversation. That includes entries without a
  line in it, such as commits.
- Lines with `news` go with the entry of their `number`, like messages.
- `deleted` are those among them that the part leaves out because they were deleted. It is left out when empty.
- The line of a conversation about itself can come more than once in a part. `numbers` counts instead of its `number` and `missing`.

- Both are filled up with spaces to a multiple of 16 KB before sealing. The app refuses a part whose `sha256` or
  `size` doesn't fit, and one with an entry that `numbers` doesn't have.
- An app adds only entries that it has itself and that no part covers. An entry that it couldn't read isn't covered,
  so that another device can add it.
- A part ends at 8 MB, so that little has to be sent again for one deletion.
- No part changes. To pack one again, the app loads it and makes a new one from it. It does that with small parts when there are more
  than 100, which become one, and with up to 5 at a time that still have a message that was deleted.
- **The key for the person's other devices** goes through the own conversation as `backup`, also after each `device_approved`. The
  last one from an approved device counts. A key never counts again once another one, or `null`, came after it, nor does a key that a
  device sent which is revoked now. An app that sent such a key in the same moment sends what counts now once more.
- `null` goes out also while an unapproved device is in the own group. A key waits until it is gone or approved.

## Live updates

On [`/live`](server-api.md#live-updates), without numbers of their own:

| `type` | Carries | What the app does |
| --- | --- | --- |
| `direct` | `conversations`: a list of `id` and `last_number` | Comes once after `ready`. Fetch what is missing |
| `direct_entry` | `conversation_id`, `entry` | Use it if it is the next number. Otherwise fetch |
| `direct_changed` | `conversation_id` | Load that conversation again. It may be new, or gone |
| `direct_read` | `conversation_id`, `number` | Another device read up to there |
| `direct_device` | `session_id`, `name`, `state` | One of the person's devices changed. Ask the person if it is `waiting` |
| `direct_started_over` | `session_id`, `name` | Warn loudly. A device of this account started over |
| `blocks_changed` | | Load `GET /me/blocks` again |
| `direct_signal` | `conversation_id`, `from`: a session id, `connection`, `data` | [Another device](#direct-connections) wants to connect. Check that `direct` is `true`, and whose device it is |
| `direct_file` | `conversation_id`, `file_id` | The contents of a file came after its message. Fetch it if it is missing |

On the [quiet connection for phones](server-api.md#the-quiet-connection-for-phones), next to
`notices`, for devices that are approved:

```json
{ "direct": [{ "conversation_id": "<id>", "kind": "pair", "author_name": "Ann", "number": 340, "request": false }] }
```

- `direct` is everything to show now, with one entry for each conversation, for messages from the last day. It is left out
  when there is none.
- `author_name` is empty for a request. An app without the 0.5 parts ignores all of this.

## Calls

The rules are in [Calls in a conversation](direct-messages.md#calls-in-a-conversation). The server's part is built, and the
app's part follows with [#484](https://github.com/Sinoffate/null9/issues/484).

**A call is there as long as someone is in its key group,** so this works the same when the sound goes directly between two
devices. An app that only needs the keys never asks for a way into the media server.

- **Keys:** the [call key messages](call-key-messages.md) and `watch_start` carry `conversation_id` in the place of
  `channel_id`. The first `call_join` makes it ring.
- **Who may join:** a device in the group that the conversation has now, with a sign-in, that isn't about to be taken out. Its person
  has accepted the conversation, and a pair isn't `closed`. Anyone else gets `forbidden`. The server looks again every second. Whoever may
  not be there any more gets `call_ended` with `removed`, is disconnected from the media server, and the others get new keys.
- **The media server:** `POST /conversations/{id}/call`, `/share`, `/share-voice` and `/watch` answer as those under
  `/channels/{channel}`, but without `screen_limits` and `has_signs`. Whispers, streams, raised hands and moderation don't exist here.
- `voice_state` on `/live` takes `conversation_id` as well.

`direct_call` on `/live` says how a call stands:

```json
{
  "type": "direct_call", "conversation_id": "<id>", "call_id": "<id>", "from": "<user id>",
  "state": "ringing", "called_at": "2026-12-31T00:05:46Z", "ends_at": "2026-12-31T00:06:31Z"
}
```

| `state` | The app of someone who is called | The app of the caller |
| --- | --- | --- |
| `ringing` | Rings, at most until `ends_at` | Shows that it calls |
| `answered` | Stops ringing. Shows that a call goes on, which it can join | The same |
| `over` | Stops ringing, or the call has ended | Everyone declined, or the call has ended |
| `missed` | Stops ringing. Stores that a call was missed | "No answer", whatever the reason |

- `answered` carries `people`: everyone in the call by user id, as in [presence](server-api.md#live-updates). It comes again when that changes, at most
  about once a second. The parts about sharing and cameras are only there for what goes through the media server.
- After each connection, the app hears of every call that rings or goes on, and of every missed one that it hasn't stored. It
  forgets any other call that it knew of.
- `POST /conversations/{id}/call/have` with `{ "call_id": "<id>" }`: this device has stored the missed call. Until then the server
  keeps it, for 30 days at most, and the newest 100 for each device.
- `POST /conversations/{id}/call/decline` stops the ringing for all devices of this person. The caller hears of it once
  everyone has declined.
- Someone with "Do not disturb", or who muted the conversation, hears nothing while it rings, and `missed` after it. Someone who
  hasn't accepted, or who blocked the caller in a group, hears nothing at all. The caller can't tell these apart from
  someone who doesn't answer.
- A restart of the server ends no call. One that was ringing counts as missed.
- **Limit:** one person can ring one conversation 5 times, then once a minute, and 10 times in all, then once a minute. After that,
  `call_join` gets `slow_down`.

The [quiet connection](server-api.md#the-quiet-connection-for-phones) carries `calls`, at once and without the usual 3 seconds:

```json
{ "calls": [{ "conversation_id": "<id>", "kind": "pair", "call_id": "<id>", "from": "<user id>", "from_name": "Ann",
  "state": "ringing", "called_at": "2026-12-31T00:05:46Z", "ends_at": "2026-12-31T00:06:31Z" }] }
```

- `state` is `ringing` or `missed`. A missed call is there for a day, or until the person opens that conversation on any device, which sends
  `PUT /conversations/{id}/read`. It is left out when there is none.
- An app shows `from_name` on a locked phone only if the person allowed names there.

## Errors

Besides the usual ones:

| Status | `code` | Meaning |
| --- | --- | --- |
| 403 | `not_approved` | This device isn't approved yet |
| 403 | `not_reachable` | You can't write to this person now. Never says why. Also for messages and commits in a pair that is `closed` |
| 409 | `stale` | The line has moved on, a removal has to come first, a place has ended, or the two can't connect directly |
| 409 | `needs_group` | The conversation needs a new group before anything else |
| 403 | `not_accepted` | Three messages are waiting already. The same after `decline` |
| 409 | `full` | Too many people, devices or conversations |
| 400 | `invalid` | Broken, or against a rule. Don't send it again |

An answer never says more, and the server logs neither the contents nor which conversation it was.

## Limits

| What | Limit |
| --- | --- |
| Key package, `message`, and `commit`, `welcome` or `group_info`, before base64 | 512 bytes, 44 KB, and 64 KB each |
| Body of a request with a commit or a group | 300 KB |
| Conversations made by one person | 20, then 1 every 5 minutes |
| New key packages from one device | 20 requests, then 1 every 10 seconds |
| Messages by one person | 20, then 2 a second, together with channels |
| Commits by one device | 200, then 1 a second, so that a new device can be added everywhere |
| Asking for key packages of one person, by one person | 10, then 1 an hour. After that, only the last resort ones |
| Changing `/me/direct`, by one person | 20, then 1 every 10 seconds |
| Signals by one device | 60, then 2 a second |
| `put-back` by one device in one conversation | 3, then 1 an hour |
| Starting over, by one person | 3 a day |
| Locked backup of one person | 500 MB in all, 50 MB for each part, 1 MB for the index before base64. Not counted towards the space for files. Parts that no index names yet have the same limit of their own, so that a new backup fits next to the old one. The space of the whole server still counts |
| Parts of a locked backup | 1,000 in the index, and 1,000 that it doesn't name yet |
| Changing the locked backup, by one person | 10, then 1 every 5 minutes |

## What the server keeps

Every row goes when the account or the conversation goes, as in
[Deleting an account, and backups](direct-messages.md#deleting-an-account-and-backups).

| What | Until | In a backup |
| --- | --- | --- |
| Conversations and who is in them, accepted or not, read marks, levels | Everyone has left | Yes |
| `who_may_write`, `connect_directly`, blocks | The account is deleted | Yes |
| Sealed files, and which devices still need them | Every device has them, 30 days pass, or the sender deletes them or the account | Yes, as other files. After restoring, no device waits for them, so the server deletes them within an hour |
| Signals for direct connections | Never kept | No |
| Locked backup, its version and time | Its owner turns it off, or deletes the account | Yes |
| Whether a device is approved | The sign-in ends | No |
| Public side of each group | A new group, or the end of the conversation | No |
| Entries | Every device in the group sent `have`, or 30 days | No |
| Welcomes | The device has it, or 30 days | No |
| Key packages | Used, expired, or the sign-in ends | No |
| Which key packages a device was given | 10 minutes | No |
| The nonces of what a device sent | 30 days, or the sign-in ends | No |
| That a device asked to be put back | It is back, or the sign-in ends | No |

After a restart nothing is lost, because all of it is in the database. After restoring a backup,
every conversation has `needs_group`, and numbers go on 1,000,000 higher, so that no app mistakes a new
entry for an old one.
