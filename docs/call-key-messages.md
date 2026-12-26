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

Each also carries `channel_id`. All but `call_join` and `call_leave` carry `group_id`.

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

Each also carries `channel_id`. All but `call_refused` carry `group_id`, which is `null`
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
