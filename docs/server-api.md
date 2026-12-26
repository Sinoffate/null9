# Null9 server interface

How apps talk to the Null9 server. The code is in `server/`.

## Basics

- Every address starts with `/api/v1`. Bodies are JSON, in both directions.
- Ids are UUIDs and times are RFC 3339 text.
- Except for `register` and `sign-in`, send `Authorization: Bearer <token>`. Send
  it on the WebSocket request too.
- Something the person may not see answers `404`, exactly as if it did not exist.
- A request body can be up to 64 KB, except when uploading a file.

Errors look like this. `message` is written for people. Check `code`, not the
wording:

```json
{ "error": { "code": "forbidden", "message": "You do not have permission to do that." } }
```

| Status | `code` | Meaning |
| --- | --- | --- |
| 400 | `invalid` | The request breaks a rule. `message` says which |
| 401 | `unauthorized` | Not signed in, or the session has ended |
| 403 | `forbidden` | Signed in, but not allowed |
| 404 | `not_found` | Does not exist, or the person may not see it |
| 409 | `conflict` | Clashes with how things are now, such as a taken username |
| 410 | `gone` | A shared file has been lost from the disk, such as after restoring a backup |
| 429 | `too_many_requests` | Slow down, then try again |
| 503 | `unavailable` | Busy, or a part such as calls is not set up |

## Accounts

| Request | Body | Answer |
| --- | --- | --- |
| `POST /register` | `invite`, `username`, `password`, `display_name`?, `device_name`? | `201`, `account` and `token` |
| `POST /sign-in` | `username`, `password`, `device_name`? | `account` and `token` |
| `POST /sign-out` | | `204` |
| `GET /me` | | The account: `id`, `username`, `display_name`, `is_admin` |
| `PATCH /me` | `display_name` | The account |
| `PUT /me/password` | `current`, `new` | `204`. Signs out every other device |
| `GET /me/sessions` | | Signed-in devices. `current` marks this one |
| `DELETE /me/sessions/{session}` | | `204`. Signs that device out |

- Registering needs an invite and joins that server.
- A username has 2 to 32 characters: `a` to `z`, digits, dots, dashes and
  underscores. A password has at least 10 characters.
- A session ends after 30 days without use.
- Keep the token in the system's secure storage. The server stores only its hash,
  so it cannot be shown again.
- `is_admin` means the account may create servers. It gives no access to servers
  that belong to someone else.

## Servers and members

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers` | | |
| `POST /servers` | `name` | `is_admin` |
| `GET /servers/{server}` | | Membership |
| `PATCH /servers/{server}` | `name`?, `screen_limits`? | `manage_server` |
| `DELETE /servers/{server}` | | Being the owner |
| `PUT /servers/{server}/owner` | `user_id` | Being the owner |
| `GET /servers/{server}/members?after=` | | Membership |
| `DELETE /servers/{server}/members/{user}` | | `kick_members`, or yourself to leave |
| `GET /servers/{server}/bans` | | `ban_members` |
| `PUT /servers/{server}/bans/{user}` | `reason`? | `ban_members` |
| `DELETE /servers/{server}/bans/{user}` | | `ban_members` |
| `GET /servers/{server}/invites` | | `create_invites`. Others' need `manage_server` |
| `POST /servers/{server}/invites` | `expires_in_hours`? (168), `max_uses`? (1) | `create_invites` |
| `DELETE /servers/{server}/invites/{invite}` | | Your own, or `manage_server` |
| `POST /invites/accept` | `code` | |

`GET /servers/{server}` returns everything needed to draw the server: `name`,
`owner_id`, `seq`, `screen_limits`, `threads`, the caller's `permissions`, `roles`, channel `groups`, and the
`channels` they can see. `max_file_bytes` is the largest file that can be shared, or
`null` when file sharing is off. Each channel has `name`, `topic`, `group_id`, `position`,
`kind`, `permissions`, `read_seq`, `unread` and `mentions`. The
counts leave out threads and stop at 100. `threads` says how many followed threads have
unread replies (`unread`) and unread mentions (`mentioned`).

Members come 200 at a time, ordered by id. For the next ones, pass the last id as
`after`.

## Roles and permissions

| Request | Body |
| --- | --- |
| `POST /servers/{server}/roles` | `name`, `permissions`? |
| `PATCH /servers/{server}/roles/{role}` | `name`?, `permissions`?, `position`? |
| `DELETE /servers/{server}/roles/{role}` | |
| `PUT` or `DELETE /servers/{server}/members/{user}/roles/{role}` | |

All of these need `manage_roles`. Permissions are lists of names:

| For the whole server | Also settable for one channel |
| --- | --- |
| `administrator`, `manage_server`, `kick_members`, `ban_members`, `create_invites` | `view_channel`, `send_messages`, `manage_messages`, `manage_channels`, `manage_roles`, `connect`, `speak`, `share_screen` |

- Every member has the role at position 0. A higher position outranks a lower one.
- People can only change, give or take roles below their own highest role, and only
  kick or ban members ranked below them. The owner outranks everyone.
- Nobody can give away or take away a permission that they lack. For giving, taking or
  deleting a role, that includes what the role allows or denies in single channels.
- `administrator` and the owner can do everything, in every channel.

## Channels

| Request | Body | Needs |
| --- | --- | --- |
| `POST /servers/{server}/channels` | `name`, `kind`, `topic`?, `group_id`?, `position`?, `overrides`? | `manage_channels` |
| `PATCH /channels/{channel}` | `name`?, `topic`?, `group_id`?, `position`? | `manage_channels` |
| `DELETE /channels/{channel}` | | `manage_channels` |
| `GET /channels/{channel}/overrides` | | `manage_roles` |
| `PUT /channels/{channel}/overrides/{role}` | `allow`?, `deny`? | `manage_roles` |
| `POST /servers/{server}/groups` | `name`, `position`? | `manage_channels` |
| `PATCH` or `DELETE /servers/{server}/groups/{group}` | `name`?, `position`? | `manage_channels` |

- `kind` is `text` for messages, or `voice` for calls and screen shares. A channel keeps
  its kind. A new server starts with one of each.
- An override changes what one role may do in one channel. The one for everyone
  applies first, then those for the person's other roles, where an allow beats a
  deny. Without `view_channel`, nothing else in the channel is allowed.
- To make a private channel, send `overrides` while creating it:
  `[{ "role_id": "<everyone>", "deny": ["view_channel"] }]`.
- `position` orders channels and groups. Equal positions fall back to age.

## Messages

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/messages?before=&after=&limit=` | | `view_channel` |
| `GET /messages/{message}/replies?before=&after=&limit=` | | `view_channel` |
| `POST /channels/{channel}/messages` | `body`?, `nonce`, `thread_root_id`?, `file_ids`? | `send_messages` |
| `PATCH /messages/{message}` | `body` | Being the author |
| `DELETE /messages/{message}` | | Being the author, or `manage_messages` |
| `PUT /channels/{channel}/read` | `seq` | `view_channel` |
| `GET /servers/{server}/threads?before=&limit=` | | Membership |
| `PUT /messages/{message}/follow` | `following` | `view_channel` |
| `PUT /messages/{message}/read` | `seq` | `view_channel` |
| `POST /servers/{server}/search` | `query`, `channel_id`?, `author_id`?, `before`?, `limit`? | Only finds what the person can see |

- **Order.** `seq` orders messages within a server. Page with it: `before` for
  older, `after` for newer. Pages hold 50 messages, or up to 100 with `limit`.
  `has_more` says whether to ask again. History is oldest first and search is newest
  first.
- **Sending safely.** Make a new UUID for each message and send it as `nonce`. If no
  answer comes, send the same thing again: the server answers `200` with the first
  copy instead of posting twice.
- **Text.** Up to 8,000 characters, stored as typed. The app does the formatting and
  must treat the text as untrusted.
- **Mentions** are written `<@user id>`.
- **Threads.** A reply names the message that started the thread. Replies are not
  in the channel's own list, which shows `reply_count`, `last_reply_at` and
  `last_reply_by` instead.
- **Followed threads.** People follow a thread when someone first replies to their
  message, when they reply, and when a reply mentions them. They can stop with
  `follow`, until they reply or are mentioned again. Nobody is told about a thread in a
  channel that they cannot see. The list puts the thread with the
  newest reply first. Each has its `root` message, `last_seq`, `read_seq`, `unread` and
  `mentions`. Page with the last thread's `last_seq` as `before`.
- **Deleting** erases the text at once. A deleted message that still has replies
  stays in the list with `deleted` set and an empty `body`.
- **Reading** never moves backwards, and is shared by all of a person's devices.
- **Search** matches whole words, `"exact phrases"` and `-excluded` words, without
  regard to case. It is a `POST` so that searches do not end up in web server logs.

## Files

| Request | Body | Needs |
| --- | --- | --- |
| `POST /channels/{channel}/files` | `name`, `size` in bytes | `send_messages` |
| `PUT /files/{file}/content` | The file itself, not JSON | Having announced it |
| `GET /files/{file}` | | `view_channel` |
| `DELETE /files/{file}` | | Having announced it, and not sent it yet |

To share a file:

1. Announce its name and size. The answer holds its `id`. This fails at once when the
   file is too large, or the person or the server has no space left.
2. Upload the contents, which must be exactly that size. If the connection drops,
   upload again from the beginning.
3. Send a message with the id in `file_ids`, up to 10 for each message. `body` may then
   be left out.

- A message lists its `files`, each with `id`, `name` and `size`.
- Only the person who uploaded a file can see it before it is sent. Up to 20 can wait
  like that for each person, with 5 uploads at once. Unsent files are removed after a day.
- Deleting a message, channel or server removes its files from the disk, and stops
  downloads that are still running.
- A download can ask for part of a file with `Range`, for example to resume.
- The server always sends files as unknown data to be saved, whatever they contain. The
  app may preview a file, but must treat the name and contents as untrusted.

## Calls

`POST /channels/{channel}/call` works in voice channels and needs `connect`. It returns
`url`, `room`, `token` and `screen_limits`. Pass `url` and `token` to LiveKit.

The token is a normal LiveKit access token that lasts 5 minutes, which is enough to
connect. `room` is the channel id. The identity is `<user id>:<session id>`, so one
person can join from two devices. `speak` allows a microphone, and `share_screen` a
screen with its sound. LiveKit's own data messages are off for everyone. The Null9
server never sees call keys.

`screen_limits` holds `max_height`, `max_fps` and `max_kbps`, the most to send when
sharing a screen. `null` means no limit, and all three start that way. The app must
apply them before a share starts, and again when `server_updated` arrives. They spare
the owner's connection, but a changed app could ignore them: the media server cannot
see inside encrypted video. Setting `screen_limits` replaces all three.

**Losing access during a call.** About once a second, the server compares everyone in a
call with what they may do now:

- Someone who was kicked, banned or signed out, or who lost `connect`, is disconnected.
  So is everyone in a deleted channel. Coming back with an old token does not last.
- Someone who lost `speak` or `share_screen` stays, but their microphone or screen stops.
  LiveKit tells the app about its new permissions. Getting one back works the same way.
- This also works after either server restarts. While LiveKit cannot be reached, the
  server keeps trying.

LiveKit must be used by Null9 alone: people whom Null9 did not let in are removed from
any room that is named like a channel.

## Live updates

Open a WebSocket at `/live` and send one message within 10 seconds:

```json
{ "type": "resume", "cursors": { "<server id>": 1042 } }
```

A cursor is the `seq` of the last thing the app knows about in that server, either
from `GET /servers/{server}` or from the last live event. Servers without a cursor
start from now. The server then sends:

| `type` | Meaning | What the app does |
| --- | --- | --- |
| `ready` | Updates have started, from `cursors` | Show that it is connected |
| `event` | Something changed in `server_id` | See below, then store `seq` |
| `resync` | Too much was missed | Load the server again, and any open channel |
| `joined` | The person joined `server_id` | Load it |
| `removed` | They left, or it was deleted | Forget it |
| `presence` | Who is `online` and in `calls` in `server_id` | Replace what it showed before |
| `channel_read` | Another device read `channel_id` up to `seq` | Update its unread marks |
| `thread_read` | Another device read the thread `root_id` up to `seq` | The same |
| `thread_followed` | `following` changed for the thread `root_id` | Add or remove it |

| `kind` of event | Carries | What the app does |
| --- | --- | --- |
| `message_created`, `message_updated` | `message` as it is now | Show it. A deleted one has `deleted` set |
| `member_joined`, `member_left` | `user_id` | Update the member list |
| `server_updated`, `channels_changed`, `access_changed` | | Load the server again |

- After losing the connection, connect again with the stored cursors. Nothing is
  missed for up to 7 days away. Wait a little longer after each failed attempt.
- `seq` skips numbers when something happens that the person may not see.
- The last three messages in the first table have no number, and are not repeated after
  a lost connection. Load the server again to get the current unread state.
- An event can arrive twice, so apply it by message id.
- Answer pings, which WebSocket libraries do by themselves. The server drops an app
  that is silent for 75 seconds.

`presence` always holds everything about its server, at most once a second:

```json
{
  "type": "presence",
  "server_id": "<server id>",
  "online": ["<user id>"],
  "calls": { "<channel id>": { "<user id>": { "sharing_screen": true } } }
}
```

- After `ready`, take everyone to be away until the first one arrives.
- Channels without a call, or that the person cannot see, are left out.
- Someone is online while an app of theirs is connected. After a lost connection that
  can take 75 seconds to end.
- `sharing_screen` is true if any of the person's devices is sharing.
- This comes from the media server and is for the channel list only. During a call, the
  app shows who can listen from the call's own member list, as in
  [call-keys.md](call-keys.md).

| Close code | Meaning |
| --- | --- |
| 1012 | The server is restarting. Connect again |
| 1013 | Something failed. Connect again after a pause |
| 4000 | The first message was not a valid `resume` |
| 4001 | The session has ended. Sign in again |

## Limits

| What | Limit |
| --- | --- |
| Failed sign-ins from one address for one username | 10, then 1 a minute |
| Failed sign-ins from one address | 50, then 1 every 5 seconds |
| Registrations from one address | 20, then 1 a minute |
| Requests by one person | 200, then 20 a second |
| Messages and edits by one person | 20, then 2 a second |
| Searches by one person | 10, then 1 a second |
| Files announced by one person | 50, then 1 a second |
| Live connections by one person | 20 |

The first limit counts each address alone, so that a stranger cannot lock someone out
of their account. It also means that guesses from many addresses are not stopped
together, which is one reason to use a long password.

## Running it

The server needs PostgreSQL 16 or newer and updates its own tables when it starts.
Put HTTPS in front of it: it speaks plain HTTP only.

| Setting | Meaning |
| --- | --- |
| `DATABASE_URL` | Such as `postgres://user:password@127.0.0.1/null9` |
| `NULL9_LISTEN` | Address to listen on. `127.0.0.1:8080` unless set |
| `NULL9_TRUSTED_PROXIES` | IP addresses of your HTTPS proxy, separated by commas |
| `NULL9_FILES_DIR` | Folder for shared files. File sharing is off without it |
| `NULL9_MAX_FILE_MB` | Largest file, in MB. 100 unless set |
| `NULL9_MAX_FILES_GB` | Space for all files together, in GB. 10 unless set |
| `NULL9_MAX_PERSON_FILES_GB` | Space for each person's files, in GB. 2 unless set |
| `LIVEKIT_PUBLIC_URL` | Where apps reach LiveKit, such as `wss://voice.example` |
| `LIVEKIT_URL` | Where this server reaches LiveKit. `http://127.0.0.1:7880` unless set. Not encrypted, so use only the same machine or a private network |
| `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` | The same as LiveKit's. The secret needs 32 characters or more |

- Add `_FILE` to any name to read the value from a file, such as
  `DATABASE_URL_FILE`.
- The server needs to be able to write to the files folder. In Docker, mount a volume
  at `/files` and set `NULL9_FILES_DIR=/files`.
- Back up the files folder together with the database, the database first. Everything
  else keeps working if a file is missing. A file that the database does not know is
  never served. It only takes up space, and does not count towards the limit.
- Without the three `LIVEKIT_` settings, everything but calls works.
- Set `NULL9_TRUSTED_PROXIES` when there is a proxy. Otherwise everyone seems to
  come from one address and shares one sign-in limit.

Create the first account on the machine itself. The password is read from standard
input:

```sh
null9-server create-admin ann
null9-server reset-password ann
null9-server healthcheck
```

`GET /healthz` answers `200` when the server and its database work.
