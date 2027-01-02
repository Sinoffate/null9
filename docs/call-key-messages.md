# Call key messages

The exact messages behind [call-keys.md](call-keys.md), which explains why each one
exists and what must be checked. If the two disagree, `call-keys.md` wins. The library in
`call-keys/` makes and checks the contents. The Null9 server's half is built, in
`server/src/keys/`. The app does not send these messages yet.

## How messages travel

They use the same WebSocket as [live updates](server-api.md#live-updates), after the
`resume` message. Each is one JSON text frame with a `type`.

- **Binary values** are standard base64 with padding (RFC 4648, section 4).
- **MLS messages** are the bytes of one `MLSMessage` as defined in RFC 9420, section 6,
  and nothing after it. This covers key packages, group information, proposals, commits
  and welcomes. Proposals and commits are always a `PublicMessage`.
- **`group_id`** is a UUID. The MLS group id is its 16 bytes, in the usual order.
- **`confirmation_tag`** is the encoded `MAC` from RFC 9420, section 6.1: one byte for
  the length, then the 32 bytes of the tag.
- **`epoch`** is a JSON number, and always the epoch that the group is in when the
  message is made. A commit with `epoch` 7 ends epoch 7 and starts epoch 8.
- **One connection** speaks for a device in a call: the one that last sent `call_join`
  or `call_resume`. Call messages go only there. Others are answered with `not_in_call`.
- **`group_id` comes before `epoch`.** Epochs start again from zero in every group. An
  app ignores any message whose `group_id` is not the group it is in, or the one it was
  told to create or wait for. Only `call_create_group`, `call_wait`, `call_rejoin` and
  `call_ended` may name another one. The server refuses messages about another group as
  `stale`.
- The epoch in the JSON must be the same as the one inside the MLS message.
- The app never names itself. The server takes the identity from the session.
- Unknown fields and unknown types are ignored, so that newer servers can add some.

## Group settings

| Setting | Value |
| --- | --- |
| Cipher suite | `MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519` (`0x0001`) |
| Name of a member | Basic credential: `<user id>:<session id>` in lowercase, as UTF-8 |
| Wire format | Plain for everything sent and accepted |
| Proposals in a commit | By reference (their hash), never written out inside the commit |
| Key package and member extensions | None |
| Group extensions | `external_senders`, with exactly one entry, and no others |
| The external sender | Basic credential `null9-server`, with the key from `server_key` |
| Ratchet tree | Inside the group information and the welcome, as an extension |

`server_key` is the raw 32 bytes of the server's Ed25519 public key.

## From the app

Each also carries `channel_id`, or `conversation_id` for the call of a
[private conversation](direct-message-interface.md#calls). All but `call_join` and `call_leave` carry `group_id`.

| `type` | Carries | When |
| --- | --- | --- |
| `call_join` | `key_package` | To enter the call, or after `call_rejoin`. Always a new key package |
| `call_leave` | | Leaving on purpose |
| `call_group_created` | `group_info` | After `call_create_group` |
| `call_commit` | `epoch`, `commit`, `welcome`? | It is this app's turn. `welcome` if someone was added |
| `call_ready` | `epoch` | The app can use this epoch |
| `call_rejected` | `epoch`, `what`: `commit` or `welcome` | The app could not use it. `epoch` is as in the message it rejects |
| `call_out_of_step` | `epoch` | The app missed something and cannot carry on from here |
| `call_resume` | `epoch`, `confirmation_tag` | First thing about this call on a new connection |

`call_join` is separate from `POST /channels/{channel}/call`, which gives access to the
media server. Both need `connect`. The app may do them in either order, and sends
silence until it is in the group.

## From the server

Each also carries `channel_id` or `conversation_id`. All but `call_refused` carry `group_id`, which is `null`
in `call_rejoin` and `call_ended` when there is no group.

| `type` | Carries | What the app does |
| --- | --- | --- |
| `call_create_group` | `server_key` | Create the group within 10 seconds, alone in it |
| `call_wait` | `server_key` | Wait for a welcome into this group |
| `call_proposals` | `epoch`, `proposals`, `commit_after_ms` | See "Taking turns" |
| `call_commit` | `epoch`, `commit`, `proposals`? | See "Following commits" |
| `call_welcome` | `epoch`, `confirmation_tag`, `welcome` | Join. `epoch` is the one it leads into |
| `call_everyone_ready` | `epoch` | Start sending with this epoch's key |
| `call_resumed` | `epoch` | See "Coming back" |
| `call_rejoin` | `reason` | Stop sending and playing. Send `call_join` with a new key package |
| `call_ended` | `reason` | Stop sending and playing, and leave |
| `call_refused` | `about`, `code` | See below |

`reason` is for the text that the app shows: `new_group`, `out_of_step`, `rejected`,
`timed_out`, `removed`, `channel_deleted` or `server_problem`. An app treats one that it
does not know as `server_problem`.

An app **stops sending and playing before** it sends `call_rejected` or
`call_out_of_step`. The group may have moved on without it, and someone who was just
removed may know its old keys. From then on it ignores everything about that group, until
`call_rejoin`, `call_create_group` or `call_ended` arrives.

### Taking turns

`proposals` is always the complete list for this epoch, in the order to use them. When
the list grows, the server sends all of it again, and the new list replaces the old one.

`commit_after_ms` is how long to wait before committing, worked out by the server from
the member's place in the group. It is `null` for a device that must not commit. A new
list starts the wait again. An accepted commit ends it. If the last proposal is taken
back, the list is empty and `commit_after_ms` is `null`.

The hourly key change is an empty list with a number in `commit_after_ms`. The app then
makes a commit with no proposals.

### Following commits

- The server sends each accepted commit once to every member, **including its sender**.
  Until then the sender keeps its own commit pending. It then uses the pending one if
  the bytes are the same, and otherwise drops it and follows the accepted one.
- The app decides by `epoch`, never by the order of arrival:

| `epoch` of the commit | What the app does |
| --- | --- |
| The one it is in | Check it. What follows is in the next table |
| An earlier one | Ignore it. It was already used |
| A later one | Stop, then send `call_out_of_step` |

| The check says | What the app does |
| --- | --- |
| It works | Use it, and answer `call_ready` with the next epoch |
| It uses a proposal that the app never got | Stop, then send `call_out_of_step`. The sender did nothing wrong |
| It cannot be used, for example because a tag is broken | Stop, then send `call_rejected`. Come back with `call_rejoin` |
| It breaks a rule under "Joining, leaving and being removed" | Stop, send `call_leave`, and show that the call is not private. Only the person can then join again, whatever the server sends |

The last row can only happen when the server is dishonest or broken, because it checks
the same rules. So the app does not go by what that server says next.

- `call_everyone_ready` is a chance to switch sooner. The app starts using the new key at
  most 2 seconds after it got the commit, even if that message never comes. For a group
  that was just created, it also tells the creator that the server accepted the group.
- `proposals` is there only when the commit is sent again after a gap. The app takes
  those in first, because it may have missed them. The checks are the same as for a new
  commit, so the app needs no other rule for a repeated one.

An app that joins the same group again has to delete its old state of that group first,
because OpenMLS refuses to replace it.

### Coming back

After any lost connection, the app sends `call_resume` for a call that it is still in.
It has 30 seconds before it is removed. The server answers with one of these:

- `call_resumed`, with the epoch the group is in now. If that is later than the app's
  own, the missing commits follow in order, each with its `proposals`. Then come the
  `call_proposals` for the current epoch, if any are open.
- `call_rejoin`, when the app cannot catch up.
- `call_ended`.

**After a move to another network,** the app drops its connection to the server at once and makes a new
one. The call goes on with the same group and the same keys, but the app sends no sound and no picture
until `call_resumed` has come and it uses the keys of the epoch named there. Nobody else can know sooner
whether the keys changed during the gap. With a later epoch it changes over as soon as it has the commits,
without the usual 2 seconds, because the others have had theirs for a while. A share and
a whisper wait for the same answers as after any lost connection. If none comes for 30 seconds, the app
joins again.

After a restart of the server, `call_resumed` can take up to 10 seconds, and is limited to
one missing commit. The app carries on with its current keys while it waits.

### Refused messages

`about` is the `type` that was refused. A refusal changes nothing in the group. An app
whose `call_commit` is refused drops that commit, whatever the code.

| `code` | Meaning | What the app does |
| --- | --- | --- |
| `not_in_call` | This connection does not speak for a device in that call | Join, or resume |
| `forbidden` | No permission, blocked by a removal, or no such voice channel. Always the same answer, so that it does not give away a hidden channel | Leave |
| `stale` | Another commit won, the list of proposals has changed, or it is for another group | Go by the newest messages |
| `invalid` | Broken, or against a rule | Do not send it again |
| `too_large` | Over a limit | The same |
| `slow_down` | Too often | Wait at least 5 seconds |
| `full` | The call has 100 devices | Say so |
| `unavailable` | The server has a problem, or calls are not set up on it | Try again later |

A refusal never says more than this, and the server never logs the contents.

## Limits

| What | Limit, before base64 |
| --- | --- |
| `key_package` | 512 bytes. One is about 350 |
| `commit`, `welcome`, `group_info`, each | 64 KB |
| One frame from the app | 192 KB with base64, up from 64 KB today |
| One frame from the server | 256 KB with base64. The app closes the connection on anything larger |

With 100 devices, a list that adds the other 99 at once is 44 KB, its commit 4 KB and its
welcome 40 KB, measured with OpenMLS 0.10.0. The member tree in a welcome holds most of
each key package. The limit of 512 bytes keeps padded ones from pushing it over 64 KB,
after which nobody else could join.

A key package must also be valid for at least another 24 hours, because nobody can join
once a member's has expired. The default in OpenMLS is about 12 weeks.

## Whispers

The messages behind [whisper-keys.md](whisper-keys.md), planned for release 0.4. The server's
half is in `server/src/keys/whisper.rs` and the app's in `app/lib/call/whisper_agreement.dart`.
If the two documents disagree, `whisper-keys.md` wins.

Everything under "How messages travel" and "Group settings" applies here too, with these
differences:

- Every message carries `group_id`, and no other id unless it is listed. The app makes up
  the `group_id` for a new whisper group: a random UUID, never used before.
- Whisper messages go over the connection that speaks for the device in its call. Others
  are answered with `not_in_call`. After a lost connection, `call_resume` goes first.
- There is no ready message and no taking turns, because only the speaker sends sound and
  makes commits.
- The speaker makes the group with the `server_key` of its own call. A listener refuses an
  invite with another key than that of its call.
- The app refuses a `call_create_group` or `call_wait` that names a whisper group it is in,
  and an invite that names any group it is in.

A device is written as `<user id>:<session id>`, as in its credential.

### Whispers: from the app

| `type` | Carries | Who and when |
| --- | --- | --- |
| `whisper_start` | `channel_id`, `to`, `group_info`, `again`? | The speaker made a group, alone in it. `again` is `true` when the app does it by itself, because the last one ended |
| `whisper_choose` | `to` | The speaker chose other people, or the same ones again |
| `whisper_let_in` | `packages`: a list | The speaker's app checked these offered key packages |
| `whisper_commit` | `epoch`, `commit`, `welcome`? | The speaker, when `commit_now` is `true` |
| `whisper_accept` | `key_package` | The answer to `whisper_invite`. Always a new key package |
| `whisper_leave` | | A speaker ends the group. A listener refuses an invite, or leaves |
| `whisper_rejected` | `epoch`, `what`: `commit` or `welcome` | A listener could not use it |
| `whisper_out_of_step` | `epoch` | A listener missed something |
| `whisper_resume` | `epoch`, `confirmation_tag` | Everyone in the group, on a new connection |

`channel_id` is the voice channel where the listeners are. It must be in the same server
as the speaker's call. `to` is one of these:

- `{"people": ["<user id>", …]}`, at most 100
- `"everyone"`, for all who are in that channel's call, also those who join it later

The speaker's own devices are never listeners.

### Whispers: from the server

| `type` | Carries | What the app does |
| --- | --- | --- |
| `whisper_started` | | The speaker's group is in use |
| `whisper_invite` | `channel_id`, `speaker`: a device, `server_key` | See "Being invited" |
| `whisper_offer` | `device`, `key_package` | See "Letting someone in" |
| `whisper_offer_ended` | `device` | Stop asking the speaker about this device |
| `whisper_proposals` | `epoch`, `proposals`, `commit_now` | Only for the speaker. See "Changing the group" |
| `whisper_commit` | `epoch`, `commit`, `proposals` | Take in the proposals, then the commit, as in a call. The speaker gets its own back once it is accepted |
| `whisper_welcome` | `epoch`, `confirmation_tag`, `welcome` | As in a call |
| `whisper_resumed` | `epoch` | See "After a lost connection" |
| `whisper_ended` | `reason` | Stop sending or playing this whisper, and forget its keys |
| `whisper_refused` | `about`, `code` | See "Refused whispers" |

### Being invited

The server invites a device that is in the group of its channel's call, if the speaker
chose its owner and the owner accepts whispers from the speaker.

- The app answers with `whisper_accept`, or with `whisper_leave` if its own settings
  refuse whispers from this person.
- `speaker` is only the server's word. Once the app has joined, the first member of the
  group must be that device, and must have signed the welcome. Otherwise the app sends
  `whisper_leave` and plays nothing.
- After `whisper_rejected` or `whisper_out_of_step`, the app forgets the group and ignores
  everything about it until it is invited again, with the same `group_id`.

### Letting someone in

Every accepted invite reaches the speaker's app as a `whisper_offer`. The app checks the
device as `whisper-keys.md` says, and asks the person where that is needed. Then it
sends `whisper_let_in`. Only after that does the server propose the device.

- **`packages` names key packages, not devices.** Each is the `KeyPackageRef` of RFC 9420,
  section 5.2, in base64. One that is no longer on offer is ignored without an answer.
- **Letting in counts for that one key package, once.** It ends when the device is removed
  or its owner is no longer chosen. The app then forgets it.
- **What the person confirms is the device key on the screen.** A newer offer for the same
  device never takes over a confirmation, unless it has the same device key.
- An offer that is not let in holds up nothing, and the server never repeats it, except
  after `whisper_resumed`.

**The server never says why someone is missing.** Nobody by that id, someone offline,
someone in another channel or in one that the speaker cannot see, and someone who does
not want whispers all look the same: no offer comes. The app shows "not available" for
everyone chosen of whom no device is in the group or on offer after 3 seconds. That wait
starts at `whisper_started`, `whisper_choose`, or when someone leaves the group.

### Changing the group

- `proposals` is always the complete list for this epoch, as in a call. With `commit_now`,
  the speaker's app commits it at once. An empty list with `commit_now` is the hourly key
  change. An empty list without it means that the last proposal was taken back.
- The app refuses a list that adds a key package it did not let in, or one that it let in
  and used before. No honest server sends that. The app ends the group, says that
  whispering is not private, and leaves starting again to the person.
- From a list with a removal until that commit is accepted, the app sends no whisper.
- **The app does not wait for the server to drop someone.** Once the person chooses fewer
  people, or takes back a confirmation, the app sends no whisper until nobody else is in
  the group. If that takes 10 seconds, it ends the group and starts a new one.
- If a removal or another change is not committed within 10 seconds, the server ends the
  group.
- Every listener's app refuses a commit from anyone but the first member.

**When a commit or welcome does not work.** The server removes the device and invites it
again. If half or more of the people who were already listening reject the same commit, the
server ends the group. A device that rejects twice is left out, and so is one that sent
`whisper_leave`. This lasts until the speaker chooses again with `whisper_choose`, or
starts a group without `again`. Otherwise one listener could stop a whisper for good.

**When the call changes.** Whenever someone joins the group of their call, both sides check
the members of their whisper groups against it again. If a device is in both with another
device key, the speaker's app stops sending and ends the group, and a listener's app stops
playing and leaves it.

**When the speaker moves.** The groups stay if the speaker is in another call of the same
server within 10 seconds. Until then the app can't change them, and sends no whisper.

### After a lost connection

A device has 30 seconds to come back before it is removed. If it is the speaker, the group
ends. The answer to `whisper_resume` is one of these:

- `whisper_resumed`, with the epoch that the group is in. If the app missed one commit,
  that commit comes next. After it, the speaker gets all open offers again, and then always
  `whisper_proposals`, even if the list is empty. The speaker's app sends no whisper before
  it has that list.
- `whisper_ended`. A listener who missed more than one commit, or who is not in the group
  any more, may be invited again after it.

After a restart of the server, every whisper group is gone, because they are only kept in
memory. The server never logs who whispers to whom, or when.

### Whispers that end

| `reason` | Meaning | What the speaker's app does |
| --- | --- | --- |
| `over` | The group is gone, or this device is not in it | Start a new group |
| `rejected` | It did not work for half or more | The same |
| `timed_out` | A change was not committed in time | The same |
| `not_in_call` | The speaker is not in a call any more | Nothing |
| `removed` | The speaker may not whisper there | Nothing, and say so |

A listener is always told `over`, whatever the reason was. The app treats a reason that it
does not know as `removed`. It starts a new group by itself at most once a minute for each
key that the person set up. After that, the person has to press it again.

### Refused whispers

| `code` | Meaning |
| --- | --- |
| `not_in_call` | This connection does not speak for a device in a call |
| `forbidden` | No permission to whisper there, a call in another server, or no such voice channel. Always the same answer, so that it does not give away a hidden channel |
| `stale` | Made for an earlier epoch or list, or the sender has no such part in a group with that id |
| `invalid`, `too_large`, `slow_down`, `unavailable` | As in a call |
| `full` | The speaker has 10 groups, or whispers to 4 channels besides those it is in |

### The extra connection

`POST /channels/{channel}/whisper` returns `url`, `room` and `token` for whispering to a
channel that the device is not in. It has no body. It works only while the device is the
speaker of a whisper group for that channel that somebody listens to. Nobody there can see
the connection before that. The token allows sending microphone tracks, and neither other
tracks nor receiving anything. It lasts 5 minutes, and the app asks for a new one each time
it has to connect again.

- Each group has its own key, so it needs a track of its own.
- The server disconnects the extra connection when its last group for that channel ends, or
  when the speaker may not whisper there any more. A changed app that comes back with an
  old token is disconnected again each time, within about a second.
- An app that moves into the channel closes the connection first, then sends
  `whisper_leave`, and only then asks for the token of the call. The server also makes sure
  that the old connection is gone before it gives out that token. Both have the same
  identity, so a late disconnect would end the call.

### Limits for whispers

The sizes under "Limits" apply. Besides those: 10 groups for each speaking device, in at
most 4 channels besides those it is in, 100 devices in a group with the speaker, and 50
groups that one device listens to. Devices over the last two limits are not invited.

## Watching a share

The messages behind [watch-keys.md](watch-keys.md). The server's half is in
`server/src/keys/watch.rs`, and the app's in `app/lib/call/watch_agreement.dart`. If the two disagree, `watch-keys.md` wins.

Everything under "How messages travel" and "Group settings" applies here too, with these
differences:

- Every message carries `group_id`, and no other id unless it is listed. The sharer's app
  makes up the `group_id`: a random UUID, never used before.
- `watch_start` goes over the connection that speaks for the device in its call. After a lost
  connection, `call_resume` goes first. With `outside`, which needs a `stream_id`, it goes over
  any connection of the device, and the share goes on whether the device is in the call or not.
  A viewer needs no call. The connection that last sent `watch_ask` or `watch_resume` speaks
  for it.
- The sharer makes the group with the `server_key` of its call. For a stream, it is in the
  answer to [making the stream](server-api.md).

A device is written as `<user id>:<session id>`, as in its credential.

### Watching: from the app

| `type` | Carries | Who and when |
| --- | --- | --- |
| `watch_start` | `channel_id`, `group_info`, `without`?: user ids, `stream_id`?, `outside`?: boolean | The sharer made a group, alone in it. `without` has those whom the person took out of this share before. `stream_id` is the running stream of this device in that channel that this is the picture of |
| `watch_start_terminal` | `channel_id`, `group_info`, `without`? | The same for a [terminal](#sharing-a-terminal) |
| `watch_ask` | `key_package`, `formats`?: a list, `points`?: boolean | Someone wants to watch, or can't follow the group any more. Always a new key package. `formats` has what the app can play besides H.264 and VP8: `h265`, `av1`. `points` says that the app can point at the picture |
| `watch_let_in` | `packages`: a list | The sharer's app checked these offered key packages |
| `watch_take_out` | `user_id` | The person who shares takes someone out, with all their devices |
| `watch_commit` | `epoch`, `commit`, `welcome`? | The sharer, when `commit_now` is `true` |
| `watch_ready` | `epoch` | A viewer can use this epoch |
| `watch_sending` | `epoch` | The sharer's picture uses the key of this epoch from now on |
| `watch_leave` | | The sharer ends the share. A viewer stops watching, or stops asking |
| `watch_resume` | `epoch`, `confirmation_tag` | Everyone in the group, on a new connection |
| `watch_let_point` | `device`?, `message`? | The sharer: the server passes on the dots of this viewer only, or nobody's without `device`. `message` says the same to everyone, encrypted. It is missing while the group changes, and then follows with the next epoch |
| `watch_point` | `message` | The viewer who may point: where the dot is, encrypted. At most 20 a second |

### Watching: from the server

| `type` | Carries | What the app does |
| --- | --- | --- |
| `watch_started` | | The sharer's group is in use |
| `watch_offer` | `device`, `key_package`, `formats`: a list, `points` | The sharer's app checks it as `watch-keys.md` says, and then sends `watch_let_in`. `formats` has the names from `watch_ask` that the server knows, and is empty for older apps. `points` is `false` for apps that can't point |
| `watch_offer_ended` | `device` | Stop asking the person about this device |
| `watch_proposals` | `epoch`, `proposals`, `commit_now`, `taken_out` | Only for the sharer. See below |
| `watch_commit` | `epoch`, `commit`, `proposals` | Take in the proposals, then the commit. The sharer gets its own back once it is accepted |
| `watch_welcome` | `epoch`, `confirmation_tag`, `welcome`, `sharer`: a device, `server_key` | Join, and then make the checks below |
| `watch_everyone_ready` | `epoch` | To the sharer: everyone who watched before can use this epoch, or is gone |
| `watch_sending` | `epoch` | To those who joined with this epoch or before, once: subscribe to the picture |
| `watch_resumed` | `epoch` | As for whispers |
| `watch_pointing` | `message` | To everyone in the group but the sender: who may point, or a dot. The app decrypts it, and then goes by [the rules for pointing](watch-keys.md#pointing) |
| `watch_ended` | `reason` | Stop sending or showing the picture, and forget the keys |
| `watch_refused` | `about`, `code` | See "Refused messages about watching" |

### How a share runs

- The `group_id` of each share is in [`presence`](server-api.md#live-updates).
- "Letting someone in" and what "Changing the group" says about lists apply as for whispers.
  An offer stays until the viewer stops asking or loses the connection.
- **A viewer's app checks the welcome.** `sharer` and `server_key` are only the server's word.
  The first member must be `sharer`, must have signed the welcome, and must belong to the
  person whose share the viewer chose. If the viewer is in a call, `server_key` must be that
  of the call. Otherwise the app sends `watch_leave` and shows nothing.
- **When `taken_out` is `true`,** someone in the list may not watch any more. The sharer uses
  the new key as soon as the server has accepted the commit. Otherwise it waits for
  `watch_everyone_ready`, for 2 seconds at most.
- The server proposes a removal like that at once. All other changes wait until 2 seconds after
  the last commit, unless they can go along with such a removal.
- **When someone can't use a commit or a welcome,** or missed something, their app sends
  `watch_ask` again. The server has the device removed first. Only then does it pass on the
  offer, and the device is added as anyone else. If the sharer's
  app can't go on, it starts a new group. The server then ends the old one.
- If a change is not committed within 10 seconds, the server ends the group.
- A device has 30 seconds to come back after a lost connection. If it is the sharer, the group
  ends.
- After a restart of the server, every watch group is gone, because they are only kept in
  memory. The server never logs who watches what, or when.

### Shares that end

| `reason` | Meaning | What the app does |
| --- | --- | --- |
| `over` | To a viewer: the share ended. To the sharer: the stream ended, by another device or a newer stream | Say so |
| `gone` | The group is gone, or this device can't be in it any more. The share may go on | A sharer starts a new group. A viewer asks again, with the newest group of that person in `presence` |
| `full` | No place is free for someone outside the call, or in the group | Say so |
| `taken_out` | The person who shares took this one out | Say so |
| `removed` | To a viewer: they may not watch. To the sharer: they may not share there | Say so |
| `not_in_call` | To the sharer: they are not in the call any more. To the viewer of a terminal: they are not in the call, or not in its group yet | Stop the share, or stop showing the terminal |

`gone` is also the answer to asking for a share that does not exist, or that is in a channel
the person can't see. The app treats a reason that it does not know as `removed`. It tries
again by itself at most three times a minute, and gives up when a viewer has seen no new group
for 10 seconds.

### Refused messages about watching

| `code` | Meaning |
| --- | --- |
| `not_in_call` | To `watch_start` and `watch_start_terminal`: this connection does not speak for a device in the group of that call |
| `forbidden` | No permission to share there, no such voice channel, or not a running stream of this device there |
| `stale` | Made for an earlier epoch or list, or the sender has no such part in a group with that id |
| `invalid`, `too_large`, `slow_down`, `unavailable` | As in a call |
| `full` | The device watches 4 shares already, or 1000 people have been taken out |

### Limits for watching

The sizes under "Limits" apply. Besides those: one share for each device, 100 devices in a group
with the sharer, and 4 shares that one device watches. The host sets how many devices outside
the call may watch a share, with `max_viewers`. Those who still wait to be let in count too.

A message about pointing has at most 512 bytes. A session may send 40 dots at once and 25 a second
after that. The server drops the rest, and dots from anyone who may not point, without an answer.

### Sharing a terminal

[Sharing a terminal](shared-terminal.md) uses a watch group too, with all the messages above. The
differences:

- **`watch_start_terminal` starts it,** not `watch_start`. A server from before doesn't know it and
  gives no answer. So a terminal never becomes a picture there by mistake. The app says that the
  server is too old if nothing came after 10 seconds.
- **Only devices in the call can watch.** The server answers `watch_ask` with `watch_ended` and
  `not_in_call` unless the call's group has the device. Whoever leaves the call, or is taken out, is
  removed at once, with `taken_out` set to `true`. `max_viewers` doesn't count.
- A device can share one terminal besides its screen, and `watch_start_terminal` ends only the
  terminal from before. It counts as one of the 4 shares that a device watches.
- The groups are in `terminals` in [`presence`](server-api.md#live-updates), and never in
  `watch_groups`. They give no token for the media server.
- There is no `watch_sending`, because there is no track to subscribe to.
- What is on the screen goes over a [connection of its own](server-api.md#the-connection-of-a-terminal).

## Recording

The server passes on who records a call on their own device, and whose app shows that.
[call-keys.md](call-keys.md#recording-a-call) has the rules for the app. The server's half
is in `server/src/keys/recording.rs` and the app's in `app/lib/call/recording_agreement.dart`.
Every message has `channel_id`.

| From the app | Other fields | When |
| --- | --- | --- |
| `call_record` | `recording_id` | To start, with a random UUID that was never used before. Then every 3 seconds, to say that it goes on |
| `call_record_stop` | `recording_id` | Once the file is closed |
| `call_record_seen` | `recording_id` | The app shows the sign, and its sound was heard. Again after each `call_recordings` that still has it |

| From the server | Other fields | Meaning |
| --- | --- | --- |
| `call_recordings` | `recordings`: a list of `recording_id`, `user_id`, `session_id` | Everyone who records now. It replaces the list from before. A device that joins gets it before any keys, unless nobody records. It gets it again if a recording ended before the device was in the call |
| `call_record_seen` | `recording_id`, `seen`: a list of devices | Only for the device that records: whose app shows the sign. It answers each `call_record`, and comes after each change |

- Only a device in the call can start one. Otherwise `call_refused` says `not_in_call`, or
  `forbidden` where the owner asks people not to record.
- A recording ends when its connection closes, when its device leaves the call, when the owner
  switches recording off, or after 15 seconds without `call_record`.
- The recording app stops by itself when it loses the connection, gets no answer for 8
  seconds, or is missing from `call_recordings`. It never starts again by itself.
- A device leaves `seen` when it leaves the call or joins anew. It stays there through a short
  loss of its connection, because its app goes on showing the sign.

## An example

Ann is alone in a call when Bob joins. `channel_id` and `group_id` are left out.

| From | To | Message |
| --- | --- | --- |
| Bob | Server | `call_join` with his key package |
| Server | Bob | `call_wait` with `server_key` |
| Server | Ann | `call_proposals`, `epoch` 0, one proposal to add Bob, `commit_after_ms` 0 |
| Ann | Server | `call_commit`, `epoch` 0, with a welcome |
| Server | Ann | `call_commit`, `epoch` 0: her own, so she uses it |
| Server | Bob | `call_welcome`, `epoch` 1, with the confirmation tag |
| Ann, Bob | Server | `call_ready`, `epoch` 1 |
| Server | Ann, Bob | `call_everyone_ready`, `epoch` 1 |
