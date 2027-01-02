# Null9 server interface

How apps talk to the Null9 server. The code is in `server/`.

## Basics

- Every address starts with `/api/v1`. Bodies are JSON, in both directions.
- Ids are UUIDs and times are RFC 3339 text.
- Except for `about`, `setup`, `register`, `sign-in`, `guest/look`, `guest/join` and what starts with [`own-login/`](#the-hosts-own-login-service), send `Authorization: Bearer <token>`. Send
  it on the WebSocket request too.
- Every answer has a random number in the header `x-request-id`. The server's
  [log](debug-logs.md) has it on every line about that request, so it helps to find a fault. The
  server ignores such a header in a request.
- Something the person may not see answers `404`, exactly as if it did not exist.
- A request body can be up to 64 KB, except when uploading a file or a
  [picture](#profiles), a [banner](#name-effects-frames-and-banners), a [theme](#themes), a
  [sound pack](#sound-packs), an [emoji](#emoji), a [GIF](#gifs), a
  [preview of a link](#messages), the [background](#backgrounds) of a channel or the picture of a
  game on the [shelf](#game-shelf),
  [testing the upload](#testing-the-upload), or [moving in](#moving-in) with
  `POST /servers` or `move-in`. A change to someone's [games](#games-in-common) can be up to 1 MB.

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
| 403 | `two_factor_needed`, `two_factor_wrong`, `security_key_wrong`, `certificate_wrong` | See [two-factor sign-in](#two-factor-sign-in) |
| 429 | `too_many_requests` | Slow down, then try again |
| 403 | `joining_paused`, `read_only` | See [lockdown](#lockdown) |
| 403, 409 | `rules_needed`, `approval_needed`, `not_let_in`, `new_here`, `rules_changed`, `already_let_in`, `already_refused` | See [checks for new members](#checks-for-new-members) |
| 429 | `slow_mode` | See [slow mode](#slow-mode) |
| 409 | `ai_off`, `ai_not_here` | See [the host's own AI](#the-hosts-own-ai) |
| 429 | `ai_waiting`, `ai_busy`, `ai_too_many` | The same |
| 400, 409, 403 | `form_wrong`, `form_changed`, `form_only` | See [forms](#forms) |
| 429 | `clearing_limit` | See [what takes up space](#what-takes-up-space) |
| 429 | `deletion_limit` | See [deleting many at once](#deleting-many-at-once) |
| 503 | `unavailable` | Busy, or a part such as calls is not set up |
| 503 | `not_in_charge` | [Another machine](#several-machines) is in charge, or is about to be |

[Private messages](#private-messages), [guests](#guests), [taking over](#taking-over) and [the host's own login service](#the-hosts-own-login-service) have a few codes of their own.

## Who runs the server

`GET /about` needs no account, so that people can read it before they make one:

```json
{ "host_name": "Ann", "host_contact": "ann@example.org", "youngest_age": 16, "privacy_url": null,
  "needs_setup": false, "spares": 1, "login_service": { "host": "login.example.org", "is_open": false } }
```

- `host_name`, `host_contact` and `privacy_url` are `null` when the host left them out.
- They are the host's own words. An app must check them again, show the first two as plain
  text, and say that the server says so. It opens `privacy_url` only when someone asks.
- The app states `youngest_age` and never asks for an age. It never fills in an age that a
  server does not give. Nothing about anyone's age is sent or stored.
- `needs_setup` is `true` while the server has a setup code and no accounts. Then the app
  offers to [make the first one](#accounts). Older servers leave it out.
- `spares` says how many other machines hold a copy of everything that this server can read. The app shows
  it, so that members know. Older servers leave it out.
- `login_service` is there if people can sign in with [the host's own login service](#the-hosts-own-login-service), and otherwise `null`.
  With `is_open`, someone new needs no invite. Older servers leave it out.
- A server from before this answers `404`.

## Accounts

| Request | Body | Answer |
| --- | --- | --- |
| `POST /setup` | `code`, `username`, `password`, `display_name`?, `device_name`? | `201`, `account` and `token` |
| `POST /register` | `invite`, `username`, `password`, `display_name`?, `device_name`? | `201`, `account` and `token` |
| `POST /sign-in` | `username`, `password`, `device_name`?, [`code`, `security_key` or `certificate`](#two-factor-sign-in)? | `account` and `token` |
| `POST /sign-out` | | `204` |
| `GET /me` | | The account: `id`, `username`, `display_name`, `is_admin`, `about`, `picture`, `join_sound`, [`status`](#status), [`shares_games`](#games-in-common), [`name_effect`, `frame`, `banner`](#name-effects-frames-and-banners), `moves_in`, `moves_in_inner_groups` and `moves_in_ready_made` |
| `PATCH /me` | `display_name`?, `about`? | The account |
| `GET /version` | | `version`, such as `0.3.0`, `released` and `update`. Needs `is_admin` |
| `POST /version/update` | `password`, [proof](#two-factor-sign-in) | `204`. [Starts an update](#updating-the-server). Needs `is_admin` |
| `GET /health`, `GET /health/history` | | [How the machine does](#health-of-the-machine), now and in the last 7 days. Need `is_admin` |
| `PUT /me/password` | `current`, `new` | `204`. Signs out every other device |
| `GET /me/sessions` | | Signed-in devices. `current` marks this one, and [`says_here`](#a-stand-in-for-the-owner) those whose app can tell that someone uses it |
| `DELETE /me/sessions/{session}` | | `204`. Signs that device out |
| `POST /me/delete` | `password`, or [a fresh sign-in](#serious-steps) and proof | `204`. [Deletes the account](#deleting-an-account) |

- `setup` makes the first account, with `is_admin`. It needs the setup code that the owner
  of the machine has. A wrong code answers `403`. Once there is any account, everything
  answers `409`. Capitals, spaces and dashes in the code make no difference.
- Registering needs an invite and joins that server.
- A username has 2 to 32 characters: `a` to `z`, digits, dots, dashes and
  underscores. A password has at least 10 characters.
- A session ends after 30 days without use.
- Keep the token in the system's secure storage. The server stores only its hash,
  so it cannot be shown again.
- `is_admin` means the account may create servers. It gives no access to servers
  that belong to someone else.
- `released` is false for a build from before the release of `version`, such as a test
  build. A server from before `GET /version` answers `404`.

### Updating the server

`update` in `GET /version` is `null` unless the host turned on updates from the app and the
helper that installs them runs. Older servers leave it out.

| Part | Meaning |
| --- | --- |
| `channel` | `stable` or `test`: which versions the helper installs |
| `state` | `idle`, `working`, `done` or `failed` |
| `detail` | One word for the step or the reason. Show a general sentence for one you don't know |
| `version` | The version it is about, or empty |
| `at` | When it said this, in seconds since 1970 |
| `change_seconds` | How long the change of the database took on a copy. Missing until the version was tried, and with older helpers |

- While `working`, `detail` is `looking`, `downloading`, `checking`, `stopping`, `backing-up`,
  `installing`, `starting` or `going-back`.
- After `failed`, it is `machine`, `failed`, `download`, `nothing-newer`, `not-trusted`,
  `database`, `space`, `database-version`, `check-failed`, `check-space`, `did-not-start`,
  `interrupted`, `stuck`, `too-soon` or `proxy`.
- `check-space` means that there was no space to try the version on a copy of the database. Say
  that asking again goes on without that, because it does.
- `POST /version/update` answers a wrong password or proof like the changes to
  [two-factor sign-in](#two-factor-sign-in), and `409` if updates are off or one is on its way.
- `204` only means that the helper was asked. Read `GET /version` every few seconds to follow
  it, and expect the server to be away for some minutes.

### Health of the machine

The server looks at the machine it runs on once a minute. `GET /health` answers what it found last:

| Part | Meaning |
| --- | --- |
| `at` | When it looked |
| `files`, `database` | The disk with shared files, and the one with the database: `used`, `free` and `state` |
| `same_disk` | Whether both are the same disk |
| `memory` | The same three as for a disk. `free` is what programs can still get, as "available" in `free` |
| `processor` | `used`, in percent since the last look, and `state` |
| `network` | `sent` and `received` in bytes a second since the last look, `most` that the host said the line can send, and `state` |
| `backups` | How the [nightly backups](#nightly-backups) do. `null` while they are off |
| `calls` | How many `people` are in calls, and how many `streams` run, with shared screens |
| `warnings` | See below |

- `state` is `fine`, `watch` or `act`. Without `most`, the network is always `fine`.
- A part is `null` where the server can't tell. `processor` and `network` need a second look,
  so they are missing in the first minute. Until the first look, the answer is `503`.
- Disks are counted like `df` does. The network is the machine's connection to the internet,
  with everything else that uses it. It is `null` on a machine that reaches the internet only over IPv6.
- `GET /health/history` is a list, oldest first, with a row for every 10 minutes: `at`,
  `files_free`, `database_free`, `memory_free`, `processor_used`, `sent`, `received`, `people` and
  `streams`. The disks and the memory are as they were at that moment, the processor and the network the average, and
  the last two the most at once. It never says who was in a call.

| `about` | `watch` | `act` | Over again |
| --- | --- | --- | --- |
| `files`, `database` | 15% free or less | 5% or less | 17% or more |
| `memory` | 10% free or less for 10 minutes | 5% or less for 10 minutes | 15% or more for 10 minutes |
| `upload` | 85% of `most` or more for 10 minutes | 95% or more for 10 minutes | 75% or less for 10 minutes |
| `backup` | The last try failed | None for 3 days | The next good backup |
| `backup_copy` | The last copy to the second folder failed, or one there is damaged | None for 3 days | The next good copy, or no second folder |
| `backup_test` | The test could not be done: `none`, `space`, `start` or `no_answer` | The backup did not pass | The next good test |

Each warning has `about`, `id`, `level`, which is `watch` or `act`, and `at`. It keeps its `id`, also after a
restart, until it is over or gets worse. So an app shows each `id` once. If both disks are the same one, only
`database` comes. Devices of accounts with `is_admin` hear of warnings at once, over `/live` and the
[quiet connection](#the-quiet-connection-for-phones). If no `health` message follows `ready`, there are no
warnings, so forget the ones from before. More kinds of `about` can come, so leave out the ones that an app doesn't know.

#### Nightly backups

`backups` in the answer of `GET /health` has:

| Part | Meaning |
| --- | --- |
| `last` | When the last good backup was made, or `null` |
| `problem` | Why the last try failed, or `null` |
| `last_test` | When a backup last passed the weekly test, or `null` |
| `test_problem` | Why the last test failed, or `null` |
| `copy` | The second folder: `last` and `problem`. `null` without one, and then a broken disk takes the backups with it |
| `lost_files` | How many shared files the server itself was missing at the last good backup |

A problem is one of these words. A newer server can have more.

| Word | Meaning |
| --- | --- |
| `space` | Not enough space on the disk |
| `database` | The database did not answer |
| `write` | It could not be written |
| `missing` | The second folder's disk is not there |
| `open` | Others on the machine could read the second folder |
| `none` | There is no backup to test or copy |
| `damaged` | The backup is damaged |
| `file_damaged`, `file_missing` | A shared file in the backup is damaged or missing |
| `start` | The database for the test did not start |
| `restore` | The backup could not be restored |
| `counts` | It does not have as many rows as the server had |
| `server` | The Null9 server does not run on it |
| `no_answer` | The server's own check did not answer |
| `other` | Anything else |

### Several machines

A host can keep a copy on a [second machine](self-hosting.md#keep-a-copy-on-a-second-machine), which can take the
place of the first. [A spare server](spare-server.md) has the rules for apps and machines, and why they are so. Without
other machines, everything here but `spares` in [`about`](#who-runs-the-server) answers `404` with the code `no_spare`.

| Request | Who | What it does |
| --- | --- | --- |
| `GET /machines` | Everyone signed in | `group`, `key` and `machines`, each with its `number` and `address`. One with `moved` is where the server [was before](#a-server-that-moved), or moved to: a record may name it, and it is no spare. The app keeps them, and goes to no other address |
| `GET /machines/last-takeover` | Everyone signed in | `takeover`: `machine`, `at`, `planned`, `copied_until` and `moved`, or `null`. With `moved`, the whole server [moved to this machine](#a-server-that-moved). What was written after `copied_until` may be missing. Accounts with `is_admin` also get `user_id` and `name` of who pressed the button, unless it was the command |
| `GET /machines/has?change=…` | Everyone signed in | Where a [removal](#removals-and-copies) is by now |
| `GET /takeover` | Anyone | How this machine stands, see below |
| `POST /takeover/record` | Anyone | Shows this machine a `record`. If it is higher than the one it knows, it takes that, and shuts if it was in charge. It answers like `GET /takeover`, and `400` to a record that no machine of the group signed |
| `POST /takeover/start` | Accounts with `is_admin`, on a spare | [Taking over](#taking-over) |
| `POST /takeover/hand-over` | The other machines | A spare asks the main to stop. It signs the `nonce` of the main, so nobody else can |

For accounts with `is_admin`, each machine in `GET /machines` also has `is_reached`, and a spare that waits has `copied_until`
and `follows`.

`GET /takeover` answers in every state of a machine:

```json
{ "group": "…", "machine": 2, "state": "waiting", "record": null,
  "copied_until": "2026-12-30T21:13:52Z", "follows": true, "nonce": null }
```

| `state` | Meaning |
| --- | --- |
| `starting` | It asks the other machines whether one took over, for up to 30 seconds |
| `in_charge` | It serves everyone |
| `waiting` | A spare. `copied_until` is the last sign of life of the main in its copy, and `follows` says whether more comes in |
| `opening` | It took over, and still has something to do before it serves. Or the server moved here, and the host has not opened it yet |
| `closed` | Another machine took over. Or one asked it to stop, and then it goes on after a minute if nobody took over |

- In every state but `in_charge`, a machine answers only `/about` and `/takeover`. Everything else answers `503` with the code
  `not_in_charge`, and live connections are closed.
- **The record** is a JSON Web Token with `alg` `EdDSA` and `typ` `null9-takeover+jwt`. Its claims are `group`, `term`,
  `machine` and `iat`. `key` is the Ed25519 public key in base64url. Take only a record with this signature, this
  `typ`, your `group`, and a `machine` from your list. The higher `term` counts, and for the same term the lower `machine`. It never runs out.
- `record` is `null` before the first takeover. Then machine 1 is in charge.
- **An app that has a record under which it got its numbers, and then gets a higher one, loads everything again.**

#### Taking over

`POST /takeover/start` takes `username`, `password`, `main_is_off`, and a [second step](#two-factor-sign-in) if the account has one,
the same way as `/sign-in`. A certificate signs it with its own purpose. The answer is `200` with the new `record`. The door
opens a little later: ask `GET /takeover` until it says `in_charge`.

| Status | `code` | Meaning |
| --- | --- | --- |
| 401 | `unauthorized` | Wrong username or password |
| 403 | `forbidden` | This account doesn't run the server |
| 403 | `two_factor_needed` and the others | See [two-factor sign-in](#two-factor-sign-in) |
| 409 | `copy_too_old` | The copy is more than an hour old. Only the command on the machine is left |
| 409 | `main_not_reached` | The spare can't reach the main. Ask whether it is switched off or without a network, say what happens if not, and send all of it again with `main_is_off` and a new second step |
| 409 | `copy_behind` | The main stopped, but the copy didn't catch up within 30 seconds. Nothing changed, and the main goes on within a minute |
| 409 | `taking_over` | A machine is already taking over, or the main is about to serve: it is just starting, or stopped for a spare that didn't catch up. Try again in a minute |
| 429 | `too_many_requests` | No tries left |

If the main answers, `main_is_off` changes nothing: it stops first, and nothing is lost. Only the
[command](#running-it) on the spare can go past a machine that answers, when that one hangs while it takes over.

#### A server that moved

`deploy/move.sh` takes a server [to another machine](self-hosting.md#move-to-another-machine). To apps, that is a planned takeover by
a machine with the same address. The old one answers `closed` with the record, and everything else with `not_in_charge` and
"This server moved to another machine."

For a day after the door opened, the new one goes on asking the old one, at its address on the network and at the
server's name. It asks over HTTPS, and the certificate has to be for that name.

#### Removals and copies

After a kick, a ban, a timeout, taking someone out of a call, ending a sign-in, any change to a password or second step, deleting an
account, a change to a role, an owner or the permissions of a channel, deleting an invite or a guest pass, taking someone off a list of [shared costs](#shared-costs) or deleting one, refusing someone who asks to be let in, changing the [checks for new members](#checks-for-new-members), ending a [stand-in](#a-stand-in-for-the-owner), calling off that they step in, taking a server back, and starting or
changing a [lockdown](#lockdown), a server
with spares waits up to 5 seconds until one has it. Nobody else waits for that. The answer then has two headers:

| Header | Meaning |
| --- | --- |
| `null9-change` | What this change is called, such as `0.1.0/16B3D48` |
| `null9-copied-to` | The numbers of the spares that have it, separated by commas. Empty if there is none yet: "Not on the spare yet" |

The change counts at once in any case. Without the headers, nobody knows whether a spare has it.

`GET /machines/has?change=0.1.0/16B3D48` answers `in_charge` and `machines`. `in_charge` is `false` if another machine took over
without this change. Then the app offers to do it again. `machines` are the spares that have it by now.

### The host's own login service

A host can let people sign in with the login service that they have for everything, such as Authentik. [The
design](own-login.md) says why each step is there. `about` says whether there is one, and which host it is on. Without
one, everything here answers `404` with `no_login_service`.

| Request | Body | Answer |
| --- | --- | --- |
| `POST /own-login/attempts` | `secret_hash`, `back`, `device_name`?, `newcomer`? | `attempt` and `url`. Needs no account |
| `POST /own-login/sign-in` | `attempt`, `secret`, `ticket`?, `newcomer`?, `tie_code`?, [proof](#two-factor-sign-in)? | `account` and `token`. Needs no account |
| `GET /me/own-login` | | `tied_at`, `is_last_host` and `rests_at` |
| `POST /me/own-login/attempts` | `secret_hash`, `back`, `device_name`?, `aim` | `attempt` and `url` |
| `POST /me/own-login/tie` | `attempt`, `secret`, `ticket`?, `password`, [proof](#two-factor-sign-in)? | `token`, the new one of this device |
| `POST /me/own-login/confirm` | `attempt`, `secret`, `ticket`, `aim` | `204`. For a [serious step](#serious-steps), before its last button |
| `GET /own-login/accounts` | | Who is tied: `user_id`, `username`, `tied_at`, `is_resting`. Needs `is_admin` |

Browsers and the login service use `/own-login/back`, `/own-login/press` and `/own-login/logout`. An app never does.

#### Going through the browser

1. The app makes a random secret and keeps it. `secret_hash` is its SHA-256, in base64url without padding.
2. `back` is `{ "port": 40123 }`, where the app listens on `127.0.0.1`, or `"android"`. `device_name` is shown on a page and shortened to 40 characters.
3. The app opens `url` in the system's browser. **It must be `https` and on the `host` from `about`,** or the app stops. The app shows that host before.
4. The person signs in there and presses a button on a page of the Null9 server. The browser then goes to `http://127.0.0.1:40123/?ticket=...`, or on Android to
   `null9://<the server's own name>/signed-in#...` with the ticket after the `#`. That can take 10 minutes.
5. The app hands in the `attempt`, the `secret` and the `ticket`, within a minute.
6. If something is missing, the answer says what. The app then sends all of it again within 5 minutes, **without `ticket`,** as that works only once.

#### Signing in

- Someone new sends `newcomer`, with `username`, `display_name`? and `invite`. An open server needs no invite. `knows_checks` is as for [an invite](#checks-for-new-members). The app sends it when it starts, to hear early what would
  fail, and again with the ticket. Only the second time counts.
- `tie_code` is from the host, after they changed the login service. The app asks for it after `no_account`, and sends it only with or after the ticket.
- **A session that rests:** send its old token as `Authorization`. If the same person signed in, the session goes on with a new token, and private messages stay.
  In every other case it is a new session.

| Status | `code` | Meaning |
| --- | --- | --- |
| 403 | `sign_in_over` | Too late, used already, or not from the app that started it. Start again |
| 403 | `no_account` | Nobody here is tied to this login. Offer to make an account, to enter a code, or to sign in with a password and tie it |
| 403 | `wrong_code` | The `tie_code` is wrong, was used, or is older than 7 days |
| 409 | `username_taken` | Pick another. The browser isn't needed again |
| 409 | `login_has_account` | This login has another account already |
| 503 | `login_service_down` | It doesn't answer |

`forbidden` means that the invite is missing or not valid. `joining_paused` is for a new account during a [lockdown](#lockdown).

#### Tying an account

`aim` is `tie`. It takes the password, and the second step if there is one. After it:

- **The password is gone,** and `PUT /me/password` answers `409`.
- **Every other session is over.** This one goes on with the `token` in the answer. The old one is dead at once, also on the live connection. If the answer gets lost, the person signs in
  as on a new device.

`409` with `last_host` means that this is the only account with `is_admin` that has a password. It can't be tied or deleted. `is_last_host` says so ahead.

#### Serious steps

Wherever a signed-in person sends their `password` to show that it is really them, a tied account sends `fresh_sign_in` in its place, with `attempt`, `secret` and `ticket`. These are updating the server,
deleting the account, each change to [two-factor sign-in](#two-factor-sign-in), [starting over](#private-messages) with private messages, [giving a server away](#giving-a-server-away), [deleting a server](#deleting-a-server), and everything about a [stand-in](#a-stand-in-for-the-owner) that asks who is there. The second step is asked as well, for all of them.

- `aim` says for what: `update_server`, `delete_account`, `change_second_step`, `start_over`, or one with the id of the server: `{ "give_server": "<its id>" }`, and in the same way `delete_server`, `pick_stand_in`, `accept_stand_in`, `step_in` and `take_back`. It counts for one step of that kind, for the session that started it and, with an id, for that server only.
- The ticket lasts a minute. So the app sends it to `POST /me/own-login/confirm` as soon as the browser is back. That does nothing by itself, and the person then has 5 minutes for the
  last button in the app. The step itself gets `fresh_sign_in` without `ticket`.
- Without it, the answer is `403` with `fresh_sign_in_needed`. With another login than the account's, it is `someone_else`.

#### When a session ends or rests

These come with `401`, in place of `unauthorized`:

| `code` | Meaning |
| --- | --- |
| `session_resting` | The login service hasn't confirmed this sign-in for 24 hours. **Keep the token.** The session goes on when the service answers again. Try now and then, and offer to sign in anew |
| `login_service_ended` | The login service ended it. It doesn't say whether the person was removed or signed out |
| `account_tied` | The account was tied on another device |
| `login_service_changed` | The host changed the login service. The person needs a code from them |

The live connection closes with `4003` when the session rests, and with `4001` when it ended. In the last hour before it rests, the live connection sends `sign_in_rests`, and `rests_at` is set.

### Two-factor sign-in

A person can add a second step to signing in: a code from any authenticator app that follows
TOTP ([RFC 6238](https://www.rfc-editor.org/rfc/rfc6238)), [security keys](#security-keys), or
[certificates on smart cards](#certificates). Any one of those that they added will do.

| Request | Body | Answer |
| --- | --- | --- |
| `GET /me/two-factor` | | `is_available`, `is_on`, `has_app`, `recovery_codes_left`, `are_security_keys_available`, `security_keys`, `are_certificates_available`, `certificates` |
| `POST /me/two-factor` | `password`, proof | `key`, in base32 |
| `POST /me/two-factor/confirm` | `code`, `sign_out_others`? (`false`) | `recovery_codes`. Turns it on |
| `POST /me/two-factor/recovery-codes` | `password`, proof | `recovery_codes`. The earlier ones stop working |
| `POST /me/two-factor/off` | `password`, proof | `204`. Removes every kind of second step |
| `POST /me/two-factor/app/remove` | `password`, proof | `204`. Leaves the other kinds on |
| `POST /me/two-factor/security-keys` | `password`, proof | `challenge_id` and `publicKey` |
| `POST /me/two-factor/security-keys/confirm` | `challenge_id`, `credential`, `name`, `sign_out_others`? (`false`) | `recovery_codes`. Adds the key |
| `POST /me/two-factor/security-keys/{key}/remove` | `password`, proof | `204` |
| `POST /me/two-factor/certificates` | `password`, proof | What a [card has to sign](#certificates) |
| `POST /me/two-factor/certificates/confirm` | `challenge_id`, `public_key`, `signature`, `name`, `sign_out_others`? (`false`) | `recovery_codes`. Adds the certificate |
| `POST /me/two-factor/certificates/{certificate}/remove` | `password`, proof | `204` |

- **Proof** is a `code`, a `security_key` or a `certificate`, for an account that has a second step already.
- An account that is tied to [the host's own login service](#the-hosts-own-login-service) has no password. It sends [a fresh sign-in](#serious-steps) in its place.
- **Signing in:** the right password without proof answers `403` with `two_factor_needed`.
  The `error` then has `second_step`: `has_app`, and `security_key` and `certificate`, which are
  `null` or what a [security key](#security-keys) or a [card](#certificates) has to sign. Send
  all of it again with the proof. A wrong or used code answers `two_factor_wrong`, a wrong key
  `security_key_wrong`, and a wrong certificate `certificate_wrong`. A wrong password answers
  `401` as always, so nobody learns from it that there is a second step. The changes above ask in
  the same way.
- `is_on` says whether there is any kind of second step, and `has_app` whether there is an
  authenticator app. Removing the last kind also removes the recovery codes.
- `recovery_codes` is empty when a kind is added to an account that has another. The codes it
  has stay good.
- **Turning it on:** the app shows the key as a QR code of
  `otpauth://totp/Null9:<username>%40<address>?secret=<key>&issuer=Null9&algorithm=SHA1&digits=6&period=30`
  and as text. Nothing changes until `confirm` gets a code. Starting again replaces the key.
- There are 8 recovery codes, and each works once wherever a `code` is asked for, apart from
  `confirm`. They are shown only in that answer. Capitals, spaces and dashes make no difference.
- A code works once. The one before and the one after the current code count too, for clocks
  that are a little off.
- Wrong codes are limited for each account, from all addresses together: 10 at once, then one
  every 5 minutes. After that, even the right one answers `429`. Recovery codes are limited
  only with the other sign-ins from an address.
- `is_available` is `false` without `NULL9_TWO_FACTOR_KEY`. Then turning it on answers `503`,
  and so do codes from an app that was added before. Recovery codes still work.
- A server from before this answers `404`. One from before security keys leaves out `has_app`,
  `are_security_keys_available`, `security_keys` and `second_step`. One from before certificates
  leaves out those.

#### Security keys

These are FIDO2 keys, such as a YubiKey. `publicKey` and `credential` have the JSON form of
[WebAuthn](https://www.w3.org/TR/webauthn-3/), with bytes in base64url. `security_key` has the
`challenge_id` and the `credential`.

- **The app must use the host that it is connected to as the RP ID,** over HTTPS with a valid
  certificate. It must never take the one in `publicKey`, and stops if the two differ. In a
  browser, the browser sees to that. Here only the app can, or a harmful server could pass on
  what another server asks and sign in there.
- The server's own name is in `NULL9_DOMAIN`. Keys stop working when it changes, and don't work
  through another name or an IP address. People then need another second step or a recovery code.
- A challenge is for one account and one purpose. It ends with the first answer, after
  5 minutes, or when the server restarts. For a change or an update of the server, it is also
  for one session. For [giving a server away](#giving-a-server-away), [deleting it](#deleting-a-server) and the
  steps about a [stand-in](#a-stand-in-for-the-owner), it is for one session and that server.
- `security_keys` has the `id`, `name`, `created_at` and `last_used_at` of each, up to 10. A name
  has 1 to 60 characters.
- Wrong answers do not count towards the limit for codes, because nobody can guess one. The
  limits for each address and session still hold.
- `are_security_keys_available` is `false` without `NULL9_DOMAIN`. Then adding one or using one
  answers `503`, and `second_step` does not ask for one.

#### Certificates

These are on a smart card, or on the PIV side of a YubiKey. Only the public key counts. Who issued
the certificate, when it ends and whether it was revoked make no difference. The app sends only
that key, because the rest often has the person's real name. All bytes below are in base64url
without padding.

- What a card has to sign comes as `challenge_id`, `host`, `account_id`, `challenge` and `keys`: the
  account's certificates, each with an `id` and its `public_key_hash`, which is the SHA-256 of the
  public key. When adding one, these are the ones that the account has already.
- `certificate`, as a proof, has the `challenge_id`, the `certificate_id` and the `signature`.
- `public_key` is a DER `SubjectPublicKeyInfo`. It decides the one kind of signature that counts:

  | Key | Signature |
  | --- | --- |
  | ECDSA with P-256 | With SHA-256. `r` and `s`, 32 bytes each |
  | ECDSA with P-384 | With SHA-384. `r` and `s`, 48 bytes each |
  | RSA with 2048 to 4096 bits | PSS, with SHA-256 also for MGF1, and a salt of 32 bytes |

  Every other kind of key answers `400`. ECDSA signatures in DER are refused.
- The card signs these parts, in this order, with nothing between them. Numbers are big-endian.

  | Part | Bytes | Content |
  | --- | --- | --- |
  | Label | 27 | `Null9 certificate check v1` in ASCII, then one zero byte |
  | Purpose | 1 | 1 to sign in, 2 for a change to the second step, 3 to add this certificate, 4 to update the server, 5 to [start over](#private-messages) with private messages, 6 to let a [spare take over](#taking-over), 7 to [delete](#deleting-an-account) a tied account, 8 to [tie an account](#tying-an-account), 9 to [give a server away](#giving-a-server-away), 10 to [delete a server](#deleting-a-server). About a [stand-in](#a-stand-in-for-the-owner): 11 to ask someone, 12 to say yes, 13 to step in, 14 to take the server back. |
  | Host length | 2 | Length of the next part |
  | Host | 1 to 253 | The server's name in lower case and ASCII (punycode), without a port or a last dot |
  | Account | 16 | `account_id` |
  | Key | 32 | SHA-256 of the public key |
  | Challenge | 32 | `challenge` |

- **The app must use the host that it is connected to,** over HTTPS with a valid certificate, and
  stop if `host` differs. That is the same rule as for security keys, for the same reason.
- An example: to sign in at `voice.example.org`, with account
  `00000000-0000-0000-0000-000000000001`, the text `key` in place of the public key, and a challenge
  of the bytes 0 to 31, the message has 127 bytes. Its SHA-256 is
  `c1f85605dd2b4132114bd17444dd08b1a7703d9e9c270b578a331382cc2f0ce8`.
- Challenges, `certificates`, the limits, the names and `are_certificates_available` work as they do
  for security keys. There is no counter.

### Profiles

| Request | Body | Answer |
| --- | --- | --- |
| `GET /users/{user}` | | `id`, `username`, `display_name`, `about`, `picture`, [`status`](#status), and [`name_effect`, `frame`, `banner`](#name-effects-frames-and-banners) |
| `GET /pictures/{picture}` | | The picture |
| `PUT /me/picture` | The picture itself, not JSON | The account |
| `DELETE /me/picture` | | The account |
| `PUT /me/look` | [`name_effect`?, `frame`?](#name-effects-frames-and-banners) | The account |
| `GET /banners/{banner}` | | The [banner](#name-effects-frames-and-banners) |
| `PUT /me/banner` | The picture itself, not JSON | The account |
| `DELETE /me/banner` | | The account |
| `GET /join-sounds/{sound}` | | The [join sound](#join-sounds) |
| `PUT /me/join-sound` | The samples themselves, not JSON | The account |
| `DELETE /me/join-sound` | | The account |
| `PUT /me/status` | [`availability`, `emoji`?, `words`?, `ends_at`?](#status) | The account |

Only the person and people who share a server with them get a profile or a picture. For
everyone else, neither exists.

- `about` is plain text of up to 300 characters and 10 lines, and empty at first. It is
  untrusted, like a message. An app opens no link in it by itself.
- `picture` is an id, or `null` without one. A new picture has a new id, and the old id
  stops working. The list of members has `picture` too.
- `member_updated` says that something in a profile changed.
- **What a picture is.** The app draws whatever the person chose again and sends the result,
  so nothing else from the file they picked can come along. The server refuses anything
  but the two forms below, and up to 1,000,000 bytes. Send `Content-Length`.
- It never decodes a picture. An app must check one in the same way before it does, because
  a server may not have. If the check fails, or the picture turns out to be damaged, it
  shows the person's first letter.
- A new name, text, look, picture, banner or join sound, and something new that one [can help
  with](#who-can-help-with-what), counts towards one limit: 10 at once, then one a minute.
- A picture proves nothing about who someone is, because anyone can copy one. Apps leave
  them out where people check each other's devices, and show the username in a profile.

| | Still | Moving |
| --- | --- | --- |
| Size | 256 × 256 pixels | 128 × 128 pixels |
| Format | PNG with 8 bits each of red, green, blue and opacity, not interlaced | The same, as an APNG |
| Parts, in this order | `IHDR`, one or more `IDAT`, `IEND` | `IHDR`, `acTL`, and for each frame `fcTL` and its `IDAT` (first frame) or `fdAT`, then `IEND` |
| Frames | | 2 to 100, each for at least 40 ms. The first covers the whole picture |

### Name effects, frames and banners

How someone's name and picture look to others. The account, the profile and the list of members
have all three, each `null` without one.

- **`name_effect`** is the color or gradient of the name: `sky`, `violet`, `rose`, `sand`,
  `ocean`, `dusk`, `orchid` or `frost`.
- **`frame`** goes around the picture: `ring`, `double`, `dots`, `waves`, `leaves`, `petals`,
  `stars` or `pixels`.
- `PUT /me/look` replaces both, and one that is left out or `null` is taken away. The server
  refuses any other word. An app has the drawing for each, and shows the plain name or picture
  for a word it doesn't know.
- **What an app must keep to:** the color of a role comes first, and an effect shows only where
  there is none. Names stay readable, and signs beside them, such as away or muted, stay
  visible. The screens where people compare codes show plain names.
- **`banner`** is an id, and works like `picture`: a new one has a new id, and the old id stops
  working. It is the same kind of picture as [in a theme](#themes): a still PNG with 8 bits each of
  red, green and blue, not interlaced, and up to 1600 pixels on each side. It can have up to
  1,000,000 bytes. Send `Content-Length`. An app must check one in the same way before it decodes it.
- **Turning one off:** `PUT /servers/{server}/members/{user}/banner/off` turns off someone's
  banner on one server, also one that they choose later, and `DELETE` allows it again. It takes
  `turn_off_banners` and ranking above them. `banner` in that server's list of members is `null`
  meanwhile. `banner_off` there is `true` only for the person and for people with
  `turn_off_banners`. Leaving the server ends it.
- A profile belongs to no single server. Its `banner` is `null` for someone else once it is off on
  every server that both are in. So for a profile opened from a server, take `banner` from
  that server's list of members.

### Join sounds

A sound of up to 10 seconds that everyone in a voice channel hears when the person joins, and
they do too. Each app in the call loads it and plays it for itself, so it is not part of the
call. Like a picture, the server can read it.

- It is one channel of signed 16-bit samples, the low byte first, 48,000 a second, with
  nothing around them. So it has an even number of bytes, from 2 to 960,000. Send
  `Content-Length`. The app makes that from the file that someone picks.
- `join_sound` in the account and in the list of members is an id, or `null` without one. A
  new sound has a new id, and the old id stops working. `member_updated` announces a change.
- Only the person and people who share a server with them can load it.
- An app must check the size itself, and hold back a sound that is too loud, because neither
  is certain.
- **Turning one off:** `PUT /servers/{server}/members/{user}/join-sound/off` turns off someone's
  sound on one server, also one that they choose later, and `DELETE` allows it again. It takes
  `turn_off_join_sounds` and ranking above them. `join_sound` in the list of
  members is `null` meanwhile. `join_sound_off` there is `true` only for the person and for
  people with `turn_off_join_sounds`. Leaving the server ends it.
- **Who may use one:** people without `use_join_sound` on a server have none there:
  `join_sound` in its list of members is `null`. Everyone has it at first.

### Status

What someone says about themselves for now. The person and people who share a server with them
see it, in the account, the profile and the list of members:

```json
{ "availability": "away", "emoji": "🍜", "words": "Lunch, back at two", "ends_at": "2026-12-30T14:20:00Z" }
```

- It is `null` while someone set nothing. An account without the key comes from a server that is
  too old for this, so leave it out of the app's menus there.
- `availability` is `online`, `away` or `do_not_disturb`. It stays until the person changes it.
- `words` is one line of up to 128 characters, with the same rules as a display name. `emoji` is a
  single emoji. Each is empty without one. They are untrusted, like a message, and an app opens no
  link in them.
- `ends_at` is when the emoji and the words end, up to a year ahead, or `null` if they stay. The
  server leaves them out from then on, and erases them within seconds. No app has to run for that.
- `PUT` replaces all of it. `online` without an emoji and words removes it.
- `do_not_disturb` also turns on [do not disturb](#notifications) on all of the person's devices,
  and another choice turns it off. Turning that off by itself makes the status `online` again.
  Turning only that on is private, and changes nothing here.
- `member_updated` announces a change.
- Show `away` and `do_not_disturb` only for someone who is online. Someone who is `online` can also
  be [away because they use no device](#using-no-device).

### Deleting an account

`POST /me/delete` ends the account at once and cannot be undone. A wrong password answers
`403`. The answer is `409` while the person owns a server, unless it goes back to [whoever owned it before](#a-stand-in-for-the-owner), and for the last account with
`is_admin` that has a password. If no answer arrives, the account may be gone: signing in shows which.

- The username, display name, profile, name effect, frame, picture, banner, join sound, status, password hash, two-factor sign-in, sessions, memberships and invites go before
  the answer. Their live connections close with `4002`, and calls go on without them, with
  new keys. Someone else can take the username.
- What others typed that the person said, and what they asked others about, goes from the [quote book](#quotes) at the same time.
- Their [days](#celebrations) go before the answer too, also from the messages about them.
- Their answers to [events](#events) and their part in the [stats](#stats) go with the memberships.
- The server then erases messages, files, reactions, quotes from messages, what they drew on [whiteboards](#whiteboards), the titles of [tasks](#tasks), the lines of [decisions](#decisions) and the titles and part names of [game clubs](#game-clubs) that they wrote, what they typed into the timelines of [something broken](#something-broke), the events they planned and the [tournaments](#tournaments) they made, a few hundred at a time. A deleted
  message that still has replies stays as an empty one. Its `author_id` is
  `00000000-0000-0000-0000-000000000000`, its `author_username` is empty and its
  `author_name` is "Deleted account".
- A picture that they chose as the [background](#backgrounds) of a channel goes in the same way.
- Other people get `resync` for each server once that is done, and load it again.
- Whiteboards that they opened stay, without their name and picture. If they chose the name, the board is
  called "Board" after that.
- Bans, timeouts, mutes and removals on the person go too. Those they gave stay, and
  `banned_by`, `given_by` or `set_by` becomes `null`.
- On lists of [shared costs](#shared-costs), only one sum for each other person stays, and the names of lists and costs that they wrote are
  emptied.
- The log keeps its entries with `actor_id` or `user_id` set to `null`, and without the
  `reason` in entries about them.
- What other people wrote stays as it is. A mention then holds an id that leads to nobody.
- What they wrote on the [game shelf](#game-shelf) goes, with their files and pictures there. If a
  section was theirs last, the newest text of someone else counts again, and only people with
  `edit_shelf` see it until one of them opens it: it may hold an old password. If there is no
  such text, the section goes.
- Every save and copy that they made in a [shared world](#shared-worlds) goes. The newest one of someone else
  counts again. A world that they had is free.
- Private conversations between two people go at once, for both. In a group the person is gone at
  once, and an empty entry takes the place of each message that some device had not fetched yet. Their
  devices stay in the list of the group until someone's app has made the next commit.

## Servers and members

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers` | | |
| `POST /servers` | `name`, `move_in`? | `is_admin`. `move_in` is what [moves in](#moving-in) |
| `POST /servers/{server}/move-in` | [See below](#moving-in) | A permission for each kind of thing in it |
| `GET /servers/{server}` | | Membership |
| `PATCH /servers/{server}` | `name`?, `screen_limits`?, `max_viewers`?, `camera_limits`?, `recording_allowed`?, `link_previews`?, `away`?, `seerr_address`?, `temporary_role_id`?, `celebrations_channel_id`? | `manage_server` for the name, `link_previews`, Seerr's address, the [role for temporary channels](#temporary-channels) and the channel for [celebrations](#celebrations), `limit_shares` for the limits, viewers and cameras, `switch_recording`, and `set_away_channel` |
| `POST /servers/{server}/delete` | `password` or [a fresh sign-in](#serious-steps), [proof](#two-factor-sign-in)? | Being the owner. [See below](#deleting-a-server) |
| `PUT /servers/{server}/owner` | `user_id`, `password` or [a fresh sign-in](#serious-steps), [proof](#two-factor-sign-in)? | Being the owner. [See below](#giving-a-server-away) |
| `GET /servers/{server}/members?after=` | | Membership |
| `DELETE /servers/{server}/members/{user}` | | `kick_members`, or yourself to leave |
| `GET /servers/{server}/can-help?after=` | | Membership. [See below](#who-can-help-with-what) |
| `PUT /servers/{server}/can-help` | `topics`, `not_now` | Membership |
| `DELETE /servers/{server}/members/{user}/can-help/{topic}` | | `manage_messages`, or nothing for one's own |
| `PUT`, `DELETE /servers/{server}/members/{user}/join-sound/off` | | `turn_off_join_sounds` |
| `GET /servers/{server}/bans` | | `view_bans` |
| `PUT /servers/{server}/bans/{user}` | `reason`?, `minutes`? | `ban_members`. To make a ban end sooner, `undo_bans` too |
| `DELETE /servers/{server}/bans/{user}` | | `undo_bans` |
| `GET /servers/{server}/invites` | | `create_invites`. Others' need `manage_invites` too |
| `POST /servers/{server}/invites` | `expires_in_hours`? (168), `max_uses`? (1), `role_id`?, `skips_approval`? (false) | `create_invites`. With a role, also being allowed to give it. With `skips_approval`, also `let_in_members` |
| `DELETE /servers/{server}/invites/{invite}` | | Your own, or `manage_invites` |
| `POST /invites/accept` | `code`, `knows_checks`? (false) | |
| `GET /me/joining` | | |
| `POST /servers/{server}/joining/rules` | `rules_id` | Being on the way in. [See below](#checks-for-new-members) |
| `POST /servers/{server}/joining/request` | `answer`? | Being on the way in |
| `DELETE /servers/{server}/joining` | | Being on the way in |
| `POST /servers/{server}/joining/seen` | | |
| `GET /servers/{server}/newcomers` | | `let_in_members` |
| `PUT /servers/{server}/newcomers/{user}` | | `let_in_members`. Lets them in |
| `DELETE /servers/{server}/newcomers/{user}` | | `let_in_members`. Refuses them |
| `GET /servers/{server}/newcomer-checks` | | Membership |
| `PUT /servers/{server}/newcomer-checks` | `has_rules`, `rules`?, `needs_approval`, `question`?, `wait_minutes`? | `edit_welcome` |
| `GET /servers/{server}/timeouts` | | `time_out_members` |
| `PUT /servers/{server}/timeouts/{user}` | `minutes`, `reason`? | `time_out_members` |
| `DELETE /servers/{server}/timeouts/{user}` | | `time_out_members` |
| `POST /servers/{server}/lockdown` | `minutes`, `read_only`? (false) | `lock_down` |
| `PATCH /servers/{server}/lockdown` | `minutes`?, `read_only`? | `lock_down` |
| `DELETE /servers/{server}/lockdown` | | `lock_down` |
| `GET /servers/{server}/joined-lately?hours=&before=` | | `lock_down` |
| `GET /servers/{server}/history/{user}?kind=&before=` | | `time_out_members`, and ranking above them. [See below](#the-history-of-a-person) |
| `GET /servers/{server}/log?before=&actor_id=&user_id=&action=&place_id=&since=&until=` | | `view_log` |

`GET /servers/{server}` returns everything needed to draw the server: `name`,
`owner_id`, `seq`, `screen_limits`, `recording_allowed`, `link_previews`, `threads`, the caller's `permissions`, [`limits`](#limits-for-roles) and `timed_out_until`, `roles`, channel `groups`, and the
`channels` and [`spacers`](#spacers) they can see. `max_file_bytes` is the largest file that the caller can share, or
`null` when file sharing is off. `has_tournaments` is `true` on servers that know [tournaments](#tournaments). `has_permission_parts` is `true` on servers that know the
[parts of the broad permissions](#parts-of-broad-permissions), and missing on older ones. So are
`has_pins`, for servers with pinned messages, `has_copies`, for those that know about [saving a copy](#saving-a-copy), `has_polls`, for [polls](#polls), `has_players`, for servers where people can [ask for players](#asking-for-players), which also takes calls, `has_spots`, for those that know [spots](#spots), `has_game_votes`, for those with [votes on a game night](#votes-on-a-game-night), `has_forms`, for [forms](#forms), `has_free_times`, for [finding a time](#finding-a-time), `has_events`, for servers with [events](#events), `has_stream_plans`, for those with [planned streams](#planned-streams), `has_tasks`, for those with [tasks](#tasks), `has_decisions`, for those with [decisions](#decisions), `has_later`, for those that know [for later](#for-later), `has_counters`, for those with [counters](#counters), `has_costs`, for those with [shared costs](#shared-costs), `has_clubs`, for those with [game clubs](#game-clubs), `has_picks`, for those that know [who picks next](#who-picks-next), `has_waiting_list`, for those with a [waiting list](#waiting-list-for-a-full-team), `has_game_news`, for those that know [news of games](#news-of-games), `has_celebrations`, for those with [celebrations](#celebrations), `has_predictions`, for those with [predictions](#predictions), `has_stand_ins`, for those that know a [stand-in](#a-stand-in-for-the-owner), `has_can_help`, for those that know [who can help with what](#who-can-help-with-what), `has_history`, for those with the [history of a person](#the-history-of-a-person), `has_videos`, for those where people can [watch a video together](#watching-a-video-together), `has_inner_groups`, for those with [groups in groups](#groups-in-groups), `has_role_previews`, for those that [show what several roles would see](#seeing-what-permissions-lead-to), also before a change is saved, `deletes_many`, for those that can
[delete many at once](#deleting-many-at-once), `has_stream_reactions`, for
[reactions to a stream](#reactions-to-a-stream), `has_shared_list`, for those with the
[list of files and links](#files-and-links-of-a-channel), and `has_clearing`, for those where
[old files can be cleared](#what-takes-up-space). `has_incidents` is `true` on those that know [something broke](#something-broke). `has_shelf` is there for servers with a [game shelf](#game-shelf), `has_shared_worlds` for those with [shared worlds](#shared-worlds), and `has_dice` is
there for servers that [roll dice](#dice-and-turns), in calls and in messages. [`quotes`](#quotes) is missing on servers without a quote book. `away` is the [away channel](#away-channel).
`lockdown` is the [lockdown](#lockdown) that is on, or `null`, and missing on older servers.
`newcomer_checks` says which [checks for new members](#checks-for-new-members) are on, and is missing
on older servers. `writes_in_seconds` is how long the caller can still only read because of them, or `null`.
`owner_change` is [who took over from whom](#a-stand-in-for-the-owner) lately, or `null`.
`ai` is [the host's own AI](#the-hosts-own-ai), or `null`.
`seerr_address` is [where members ask for films and series](#requests-for-films-and-series).
`temporary_role_id` is the [role that whoever makes a temporary channel gets in it](#temporary-channels),
or `null`. Each channel has `name`, `topic`, `group_id`, `position`,
`kind`, `emoji`, `color`, `sound`, `allows_visitors`, `follows_group`, `permissions`, `read_seq`, `unread`, `mentions`,
`slow_mode_seconds` and `slow_mode_wait` for [slow mode](#slow-mode), `forms` and `form_only` for [forms](#forms), and `ai`, which says whether
[the AI is allowed](#the-hosts-own-ai) there. `muted`,
`camera_stopped` and `removed` say whether a moderator has [muted the caller, stopped their
camera or taken them out](#moderating-a-call) there. `incident` is there for a channel where
[something broke](#something-broke). A group has
the caller's `permissions` in it too, and is left out when they can neither see a channel in it nor
manage it. The
counts leave out threads and stop at 100. `threads` says how many followed threads have
unread replies (`unread`) and unread mentions (`mentioned`).

Members come 200 at a time, ordered by id. For the next ones, pass the last id as
`after`.

### Giving a server away

Whoever gives a server to another member can't take it back, so `PUT /servers/{server}/owner` asks
again who is there. It takes the `password`, or [a fresh sign-in](#serious-steps), and a proof from an account with a
[second step](#two-factor-sign-in), which the server asks for in the same way as for a change to that
step.

- Without either, as from an app from before this, it answers `400` with a sentence that says to
  update Null9. The server keeps its owner.
- A wrong password answers `403` with `forbidden`. Tries count together with those for other changes
  that take the password: 5 at once, then one a minute.
- Someone who is not a member gets nothing: the answer is `404`, and the code still works.

### Deleting a server

`POST /servers/{server}/delete` deletes every channel, message and file in it, for everyone. It takes
the `password` or a fresh sign-in, and the proof, in the same way as [giving a server away](#giving-a-server-away), with
the same limits. An answer from a key or a card for one of the two doesn't count for the other.

`DELETE /servers/{server}` is what apps from before this send. It deletes nothing, and answers the
owner with `400` and a sentence that says to update Null9.

### A stand-in for the owner

The owner picks a member who gets the server if the owner is away for months. [The design](stepping-in.md) says why each rule is
there. `has_stand_ins` in `GET /servers/{server}` is `true` on servers that know this.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /me/stand-ins` | | Everything about it that concerns the caller, on all servers here |
| `POST /me/here` | | `204`. Someone uses the app |
| `PUT /servers/{server}/stand-in` | `user_id`, `days` (30, 60 or 90), who is there | Being the owner. Asks that member |
| `POST /servers/{server}/stand-in/accept` | Who is there | Having been asked, and a second step |
| `DELETE /servers/{server}/stand-in` | | Being the owner or the stand-in, or having been asked. Ends it, or says no |
| `POST /servers/{server}/stand-in/step-in` | Who is there | Being the stand-in, with a second step, once the time is over |
| `DELETE /servers/{server}/stand-in/step-in` | | Being the stand-in. Calls it off |
| `POST /servers/{server}/stand-in/seen` | | Being one of the two, or the old or new owner |
| `POST /servers/{server}/take-back` | Who is there | Having owned the server before, for 30 days |

**Who is there** is the `password`, or [a fresh sign-in](#serious-steps), and a proof from an account with a [second step](#two-factor-sign-in),
as for [giving a server away](#giving-a-server-away). All of them answer `204`. A refusal that an app acts on has one of these codes, with `409`:

| `code` | Meaning |
| --- | --- |
| `not_yet` | The owner was not away for long enough. It comes before the password is checked, and never says how long it takes |
| `second_step_first` | The stand-in has no second step. Offer to turn one on |
| `app_too_old` | This device never sent `POST /me/here`, so nobody can pick a stand-in on it |
| `way_back` | The old owner can still take the server back. Comes for removing or banning them, for deleting the server, for giving it to anyone else, and for picking a stand-in |

- **`POST /me/here`** has no body. The app sends it when someone presses a key, clicks or touches in its window while that is in front: the first
  time after it started or came to the front, and then once an hour at most. If it doesn't arrive, the app tries again. It never sends it by itself. It counts for every server that the
  person owns here.
- **These count as a sign of the owner too:** signing in, every step that took the password or a fresh sign-in, sending a message in a channel, and joining a call. Nothing else does, and no `GET`, `/live` or quiet connection.
- **`says_here`** in `GET /me/sessions` is `false` for a device that never said it. The page for picking lists those.
- **`stand_ins`** has an entry for each server where the caller has a `part`: `owner`, `stand_in` (also when only asked) or `administrator`. Each has `server_id`, `server_name`, `owner` and `stand_in`, both with `id`,
  `username` and `display_name`, and `phase`: `asked`, `waiting` or `stepping`.

  | Field | For whom | What |
  | --- | --- | --- |
  | `days` | The owner | What they chose |
  | `days_gone` | The owner, while it waits | How many of those are over |
  | `days_left` | Everyone in the list | Until the question ends, or the server changes hands. Missing while it waits |
  | `can_step_in` | The stand-in | Whether the button is there |
  | `ended` | Everyone in the list | How the last try to step in ended: `owner_is_back`, `called_off` or `started_anew`. Missing without one |
  | `is_news` | The owner and the stand-in | They haven't read `ended` yet |
  | `ask_again` | The owner | After a restored backup or a change of machine: ask "Ben is your stand-in. Is that still right?" once |

  Administrators get an entry only while the last 14 days run, and after a try that ended.
- **`ways_back`** has an entry for the old and the new owner, with `server_id`, `server_name`, `old_owner`, `new_owner`, `days_left` and `is_news`.
- **`POST …/stand-in/seen`** says that the caller read the news. For the owner, it also answers `ask_again` with yes. No is `DELETE …/stand-in`.
- **Days** are 24 hours in which the server ran, so they can take longer than that.
- **Asking** works 5 times a day, and for one member at a time. A question ends after 14 days.
- **After the 14 days** the server changes the owner by itself. If the stand-in has a timeout, no second step or no device that is signed in, it waits until that is over.
- **For everyone,** `owner_change` in `GET /servers/{server}` has `old_owner`, `new_owner` and `by_host` for 30 days after that, or `null`. `by_host` means that the host did it [on the machine](#running-it), and then there is no way back.
- **If the new owner deletes their account** in the 30 days, the old one owns the server again. Leaving the server or deleting their account ends the way back for the old one.
- `stand_ins_changed` says that something changed. Load `GET /me/stand-ins` again. Nobody but the owner is told when the count starts again while it waits.

### Who can help with what

Members can list what they can help with, such as "sound under Linux". Each server has its own list,
and the server never adds anything by itself.

- `GET /servers/{server}/can-help` has everyone who listed something, 200 at a time, ordered by
  `user_id`. For the next ones, pass the last `user_id` as `after`. Each has `user_id`, `not_now`, `topics` and
  `taken_off`. Both are lists, the oldest first, of an `id` and its `words`. The names are in the list of members.
- `PUT` replaces all that the caller listed, and answers with it as above. `topics` are the words, up to 10 of 1 to 40
  characters, without links, and no two the same but for capital letters. What stays keeps its `id`.
  To offer what others wrote already, an app counts the words in the list.
- **`not_now`** takes the person off the list for everyone else, also for moderators, and keeps the
  words. Only the person gets `true`.
- **`DELETE` takes one off.** With `manage_messages` in the whole server, it takes off anyone's, and
  rank does not matter, as with messages. The log then says who did it to whom, but not what it said. The
  person can write it again.
- **`taken_off`** has what moderators took off, the last 10, and is empty for everyone but the person. Once
  they have read it, their app sends the same `DELETE` for it, and then it is gone.
- During a timeout, or a [lockdown](#lockdown) that leaves writing to moderators, nobody can add
  anything or come back to the list. Taking away and `not_now` always work.
- `member_updated` announces a change. Leaving the server deletes all of it.
- The words are untrusted, like a message. An app shows them as plain text, and makes no link of anything in them.
- **For a message,** an app offers only people who can see the channel, whom `GET
  /channels/{channel}/people` lists.

### Bans

With `minutes`, a ban ends by itself after that time, at most 5,256,000 (10 years). Without,
it lasts until someone undoes it, as every ban from before does. In the list of bans, `until`
is when it ends, or `null`.

- A ban that has ended is gone from the list. The person may come back with an invite.
- Banning someone again replaces the reason and the end. Making it end sooner is a way of
  undoing it, so that needs `undo_bans` too.

### Invites that give a role

An invite with a `role_id` also gives that role to whoever joins with it.

- Whoever makes one must be allowed to give the role, and still be allowed when it is
  used. If not, for example because the role has become stronger, the person joins
  without the role and the log says so.
- Someone who is already a member does not get the role.
- In the list of invites, `code` is `null` for anyone who could not give the role.
- An invite with uses left also works for someone who was kicked, or who had the role
  taken away and left. They come straight back with the role. Delete the invite, or ban
  them, to prevent that. Apps should keep one use as the default, and offer to delete such
  invites when someone is kicked or loses the role.
- Deleting the role leaves an ordinary invite. When a member leaves or is removed, the
  invites they made are deleted.

### Timeouts

Someone who is timed out can only read. Everything that takes a permission other than
`view_channel` is refused, in the channels and in the server as a whole. They can still
leave, and delete their own messages.

- A timeout lasts from 1 minute to 28 days (40,320 minutes) and ends by itself. `until`
  is when. Giving another one replaces it, and `DELETE` ends it early.
- Only someone who ranks above a person can time them out, or end their timeout. Ranks
  count when it is given: it stays if whoever gave it leaves or loses their role.
- Leaving the server and coming back does not end it.
- `GET /servers/{server}` has `timed_out_until` for the caller, or `null`. No live event
  announces that the time is up, so the app loads the server again at that moment.

### Lockdown

Against a raid, a server can stop taking new people for a while, and leave writing to
moderators.

- It lasts from 1 minute to 3 days (4,320 minutes) and ends by itself, also after the server was
  restarted. `POST` starts one, and answers `409` if one is on already. `PATCH` changes it, with
  `minutes` counted from now. `DELETE` ends it early. Without one, both answer `404`.
- **Joining** is always paused, for new accounts and [guests](#guests) too. It answers `403` with the code
  `joining_paused`, and invites and guest passes are neither used up nor deleted. Guests who are in a call stay. Someone who is banned, or whose
  invite doesn't work, hears that instead. The answer never says why joining is paused or until when.
- **Writing** is left to moderators if `read_only` is true: people with `manage_messages` in the
  channel, administrators and the owner. For everyone else, `send_messages` and `attach_files`
  are missing from `permissions` as long as it lasts, and `access` gives `lockdown` as the reason.
  Messages, replies, edits, files, themes, new streams, whose title is a message, and
  [planned streams](#planned-streams) answer `403` with the code `read_only`. So does changing the
  [welcome page or the message of the day](#welcome-page-and-message-of-the-day). Someone who could
  not write in a channel before can still stream there, and plan it. Votes in [polls](#polls) and [on a game night](#votes-on-a-game-night),
  answers to [finding a time](#finding-a-time), words with a [knock](#knocking) and
  [the line on a voice channel](#the-line-on-a-voice-channel) are refused the same way for everyone but
  moderators. So are saying to be in for [a game](#asking-for-players), standing by for its [spots](#spots) and changing them, and joining, changing or finishing a part in a
  [game club](#game-clubs). Anyone can still take a vote or an answer back. Reading, reactions, deleting one's own messages, calls, sharing a screen in them and
  streams that are running go on. So do [pokes](#pokes), which can carry words but go to one person
  who can block them, and making temporary channels and
  [events](#events), for those who may. Changing the [game shelf](#game-shelf) goes on too, because a
  raid can be why a password has to change. It takes `edit_shelf`, which nobody has by accident.
- Roles and overrides stay as they are, so its end brings back exactly what was there.
- `lockdown` in `GET /servers/{server}` has `until`, `read_only` and `started_by`, for every
  member. `started_by` is `null` for anyone without `lock_down`, and after that account was deleted.
- `server_updated` and `access_changed` announce that it started, changed or was ended early. No
  live event announces that the time is up, so the app loads the server again at that moment.

`joined-lately` lists members who joined within `hours`, up to 168 (a week), which is also what
leaving it out means. Newest first, 50 at a time, as `joined` and `has_more`. For the next ones,
pass the last `seq` as `before`. Each has `user_id`, `username`, `display_name`, `joined_at`,
`seq`, and the `invite_id` they used and who made it, `invited_by`. Those two are `null` if it isn't
known, as for whoever made the server.

### Checks for new members

A server can ask something of people who join. Each check is off until someone with `edit_welcome` turns it on,
and counts for people who use an invite after that. Nobody who is in already is asked anything,
and neither is a [guest](#guests).

| Setting | Meaning |
| --- | --- |
| `has_rules`, `rules` | People accept these words first. Up to 4,000 characters |
| `needs_approval`, `question` | Someone with `let_in_members` lets each person in. The question is up to 200 characters, and can be empty |
| `wait_minutes` | For how long new members only read, from 1 minute to 1 day (1,440), or `null` |

**Until someone is in, they are no member.** They see no channel, no list of members, no call and nothing else of the
server but its name, the rules and the question. Every request about it answers `404`, except those here, and
`GET /servers/{server}`, which says why with one of the codes below.

**Joining.** An app that knows this sends `knows_checks: true` with an invite. The answer is `server_id` and `step`:

| `step` | What to show |
| --- | --- |
| `in` | Nothing. They are a member |
| `rules` | The rules, to accept |
| `ask` | The question, and a button to ask to be let in |
| `waiting` | That a moderator has to let them in |
| `refused` | That they were not let in, and until when they can't ask again |

- The invite counts as used from then on. The same person can use it again to see where they are.
- `GET /me/joining` lists every server that the person is on their way into, each with `server_id`, `server_name`,
  `step`, `until`, and when it is their turn `rules` (`id` and `text`) or `question`. `until` is when a request is deleted,
  or when someone who was refused can ask again. A server that let them in lately is there
  with `in` for a day, or until `joining/seen`.
- `joining/rules` and `joining/request` answer with the same as one entry of that list. Accepting
  sends the `id` of the rules that were read. If they have changed since, the answer is `409` with the code `rules_changed`.
  An answer to the question has up to 300 characters, and may be left out.
- `DELETE …/joining` gives up. The invite stays used. It answers `409` after a refusal.
- Registering works the same, also with a login service: `knows_checks` goes in the same request. The account is made in any case, so look at `GET /me/joining` after it.

**Older apps** don't send `knows_checks`, and get an error with a sentence that they can show. They can't ask to be let
in, so the server does that for them, without an answer.

| Status | `code` | Meaning |
| --- | --- | --- |
| 403 | `rules_needed` | There are rules to accept. Only a newer app can show them |
| 403 | `approval_needed` | A moderator has to let them in |
| 403 | `not_let_in` | They were refused lately |
| 403 | `joining_paused` | A [lockdown](#lockdown) is on. Nobody can accept rules, ask, or be let in as long as it lasts |

**Letting people in.** `GET …/newcomers` has the `count` of those who asked, and the `people`, the oldest first and 100 at
most. Each has `user_id`, `username`, `display_name`, `picture`, `asked_at`, `until`, `question` (as it was when they answered),
`answer`, `role_id`, `invite_id` and `invited_by`. The last two are `null` for anyone who can't see the invite.

- Of two moderators who decide at once, the second gets `409` with `already_let_in` or `already_refused`.
- Someone who was refused can ask again after 7 days, and only that it happened is kept until then. A request that nobody
  answers is deleted after 14 days. Someone who used an invite has a day to accept the rules and ask, and needs
  an invite again after that. A lockdown doesn't count towards either.
- Someone who waits can be banned like anyone else. To them it reads like any other ban.
- At most 500 people can wait for a moderator at one time. After that asking answers `409`, and so does an invite from an older app, which isn't used up.
  Up to 2,000 more can have used an invite without asking yet. They take no place from those who ask. After them any new person's invite answers `409`.

**An invite with `skips_approval`** lets people in without a moderator. They still accept the rules. It counts only as long
as whoever made it has `let_in_members`, and helps someone who is waiting already. Once it is deleted, or its maker leaves, it
no longer counts for those who used it and are not in yet. In the list of
invites, its `code` is `null` for anyone who can't let people in.

**The time before writing.** For `wait_minutes` after they get in, people can only read, as in a [timeout](#timeouts). What is
refused answers `403` with the code `new_here` and `wait_seconds`, and `access` gives `new_here` as the reason. No
role helps, but the owner is never stopped. `writes_in_seconds` in `GET /servers/{server}` is how long it still takes. No live event
announces that the time is up, so the app loads the server again at that moment. Like a timeout, it is for the server only,
and not for [private messages](#private-messages).

**Changing the checks.** `PUT …/newcomer-checks` replaces all of them. What is switched off can stay there as a draft, which only
people with `edit_welcome` are shown.

- Turning a check off lets in whoever waited only for that one, and answers `409` during a lockdown if there is anyone.
  If it would let anyone in, it takes `let_in_members` too, and answers `403` without it.
  For people with `let_in_members`, `waiting` in `GET …/newcomer-checks` says how many have asked.
- Without `wait_minutes`, everyone who still waited can write at once. Another time counts for those who get in from then on.
- New rules ask nothing of those who have accepted the old ones.

### Themes

People share looks for the app with everyone on a server.

| Request | Body | Answer |
| --- | --- | --- |
| `GET /servers/{server}/themes` | | The themes, the newest first: `id`, `name`, `size` in bytes, `shared_by`, `created_at` |
| `POST /servers/{server}/themes` | The [theme file](../app/README.md#theme-files) itself | The theme, as in the list |
| `GET /servers/{server}/themes/{theme}` | | The file, as it was sent |
| `DELETE /servers/{server}/themes/{theme}` | | |

- Every member can load them. Sharing takes `send_messages` and `share_themes` for the whole
  server. Whoever shared a theme can take it out, and so can anyone with `remove_themes`.
- A file can have up to 1,000,000 bytes with a picture, and 65,536 without. Send
  `Content-Length`.
- The server refuses a file with any part it does not know. Colors are codes such as
  `#0d2b2f`, and choices are single words of lower-case letters. A theme can't hold an address.
- A picture is part of the file, in base64, and only in version 3. It is a PNG with 8 bits
  each of red, green and blue, not interlaced, with 1 to 1600 pixels on each side. Its parts
  are `IHDR`, one or more `IDAT`, and `IEND`. The server checks that and never decodes it.
- An app must check a theme in the same way before it uses it, because a server may not have.
- There can be 100 themes in a server, and 10 from one person. Someone can share 10 at once,
  then one a minute.
- No live event announces a change. Load the list when someone opens it.

### Sound packs

People share sets of the app's own sounds, such as those for muting and joining, with everyone
on a server.

| Request | Body | Answer |
| --- | --- | --- |
| `GET /servers/{server}/sound-packs` | | The packs, the newest first: `id`, `name`, `size` in bytes, `shared_by`, `created_at` |
| `POST /servers/{server}/sound-packs` | The [file of the pack](../app/README.md#sound-packs) itself | The pack, as in the list |
| `GET /servers/{server}/sound-packs/{pack}` | | The file, as it was sent |
| `DELETE /servers/{server}/sound-packs/{pack}` | | |

- Every member can load them. Sharing and taking out need the same permissions as for
  [themes](#themes).
- A file can have up to 1,000,000 bytes. Send `Content-Length`.
- The server refuses a file with any part it does not know. Each sound is at most 3 seconds of
  bare samples in base64, with no format around them, so the server decodes no audio. The
  sounds of a recording and of whispers can't be in a pack.
- An app must check a pack in the same way before it uses it, because a server may not have. It
  also makes sounds quieter that are too loud, and refuses a pack that would make muting silent.
- There can be 50 packs in a server, and 5 from one person. Sharing counts towards the same
  limit as sharing themes: 10 at once, then one a minute.
- No live event announces a change. Load the list when someone opens it.

### Emoji

A server can have emoji of its own, for messages and reactions there.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/emoji` | | Membership |
| `POST /servers/{server}/emoji` | `name`, and `image` in base64 | `manage_emoji` |
| `PATCH /servers/{server}/emoji/{emoji}` | `name` | `manage_emoji` |
| `DELETE /servers/{server}/emoji/{emoji}` | | `manage_emoji` |
| `GET /emoji/{emoji}` | | Membership in its server. Answers with the picture |

- `GET` gives `emoji`, by name, and `max_bytes`, the space they can take together. Each has
  `id`, `name`, `size` in bytes, `added_by` and `created_at`. `POST` answers with the new one.
- **Names** have 2 to 32 letters from `a` to `z`, digits and `_`, with at least one letter. So
  the time 10:30:15 never holds one. The server turns capitals into small letters. Two emoji
  of a server can't have the same name, which answers `409`.
- **Pictures** are PNGs like the moving kind of [profile picture](#profiles), and still ones
  have the same 128 pixels on each side. They can have up to 500,000 bytes. The server checks
  their parts and never decodes them. An app must check them too, because a server may not
  have. The picture of an id never changes, so apps can keep it.
- A server can have 1,000 emoji, and the host sets how much space they take. After that,
  `POST` answers `409`.
- **Removing** one erases its picture at once. Messages and reactions keep its name.
- `emoji_changed` announces every change. Load the list again.
- Servers from before this answer `404`.

### GIFs

A server can keep GIFs that everyone there may send. People can also attach a GIF of their own,
like any other [file](#files).

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/gifs` | | Membership |
| `POST /servers/{server}/gifs` | `name`, and `file` in base64 | `manage_emoji` |
| `PATCH /servers/{server}/gifs/{gif}` | `name` | `manage_emoji` |
| `DELETE /servers/{server}/gifs/{gif}` | | `manage_emoji` |
| `GET /gifs/{gif}` | | Membership in its server. Answers with the GIF |
| `POST /channels/{channel}/gifs` | `gif_id` | `send_messages` and `attach_files` |

- `GET` gives `gifs`, the newest first, and `max_bytes`, the space they can take together. Each
  has `id`, `name`, `size` in bytes, `added_by` and `created_at`. `POST` answers with the new one.
- **Names** have up to 60 characters and can't hold what a file name can't. Two can be the same.
- **GIFs** can have up to 8,000,000 bytes, 2,100,000 pixels and 1,000 frames. The server checks
  their parts and never decodes them. Notes and anything after the end are refused, so an app
  takes those out first. What an id stands for never changes, so apps can keep it.
- **To send one**, ask with its `gif_id`. The answer is a file that needs no upload, with its own
  `id` for `file_ids` of a message. In the message it is a file like any other, so every app can
  show it. It takes no space of the person or of the server's files,
  and the largest file that their [roles allow](#limits-for-roles) does not matter.
- **Removing** one erases it at once, also from messages. Those still list the file, and loading
  it answers `410`. Deleting the account that added one does the same. Only the
  [report](#reports) of a message with it keeps a copy.
- A server can have 1,000 GIFs, and the host sets how much space they take. After that, `POST`
  answers `409`.
- No live event announces a change. Load the list when someone opens it.
- Without file sharing there are no GIFs, and these requests answer as those for
  [files](#files) do. Servers from before this answer `404`.

### Welcome page and message of the day

The welcome page is for people who have just joined. The message of the day is a short
announcement that each person sees once. Neither shows a notification.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/welcome` | | Membership |
| `PUT /servers/{server}/welcome` | `is_on`, `text`, `channel_ids`, `questions`? | `edit_welcome` |
| `PUT /servers/{server}/welcome/done` | | Membership |
| `PUT /servers/{server}/welcome/choice` | `pick`?, `drop`?: role ids | Membership |
| `GET /servers/{server}/welcome/roles` | | `edit_welcome` |
| `PUT /servers/{server}/welcome/roles` | `role_ids`, `expected_role_ids`? | `edit_welcome`, and the right to give each role that changes |
| `PUT /servers/{server}/daily-message` | `heading`, `text`?, `ends_at`? | `edit_welcome` |
| `DELETE /servers/{server}/daily-message` | | `edit_welcome` |
| `PUT /servers/{server}/daily-message/seen` | `id` | Membership |

`GET` answers with `page`, `is_due` and `message`. Servers from before this answer `404`.

- **`page`** has what `PUT` sends, or is `null`. One that is off is there only for people with
  `edit_welcome`. `text` has up to 1000 characters and 20 lines. `channel_ids` are up to 10
  channels to start with, in their order.
- **Hidden channels** are left out of the answer, and naming one is refused like a missing
  channel. When someone saves the page, those that are hidden from them stay on it, at the end.
- **`is_due`** says whether the app should open the page by itself. That is so for someone who
  joined while the page was on, until one of their devices sends `done` or `choice`. The app
  sends the first when they skip the page. Everyone can still open the page later.
- **`questions`** are up to 5, each with `text` (up to 100 characters) and 1 to 10 `answers`.
  An answer has `text` (up to 60 characters) and `role_id`: a
  [marked role](#roles-that-people-pick-themselves), or `null`. Leaving `questions` out keeps
  them, and an empty list removes them all.
- **`message`** has `id`, `heading` (up to 100 characters), `text` (up to 2000 characters and 40
  lines), `author_id`, `author_name`, `created_at`, `ends_at` and `is_new`, or is `null`. It is
  gone after `ends_at`. Without one it stays until someone replaces or deletes it.
- **`is_new`** is `true` until one of the person's devices sends `seen` with the `id`. Sending an
  older `id` changes nothing. An app doesn't show a new message during a call.
- Another heading or text makes a new message, which everyone sees again. Another `ends_at` alone
  does not.
- `welcome_changed` announces every change. `welcome_seen` tells a person's devices that one of
  them sent `done`, `choice` or `seen`. Load both again.
- The server keeps the last message that each member saw, and whether the page is due. It forgets
  both when they leave. The message goes with its author's account.

#### Roles that people pick themselves

An answer on the welcome page can give a role. Only a role that was marked for this can be
picked, and `PUT …/welcome/roles` sets which ones are. With `expected_role_ids`, the marks that the
app knew, it answers `409` if someone else changed them meanwhile. A server whose roles have a
`self_pick` knows all of this, and the questions of the page.

- **A marked role only lets people take part.** It may allow `view_channel`, `send_messages`,
  `add_reactions`, `attach_files`, `connect`, `speak`, `use_camera`, `share_screen` and
  `share_sound`, and nothing else. It denies nothing, never says "always" or "never", has no
  `own_only` and no limits, and doesn't say who may act on its people. This goes for the role
  itself and for all its channel and group overrides. No other role names it in its `givers` or
  its `protection`.
- **The server checks this** when a role is marked, when a marked role or one of its overrides
  changes, and again when someone picks it. A change that breaks it is refused with `403`, and
  so is moving a marked role to another position. Take the mark away first.
- **A marked role gives no rank.** Otherwise, picking one could protect someone from the
  moderators below it.
- **`GET …/welcome/roles`** lists every role but everyone's, with `role_id`, `is_marked` and
  `may_change`: whether the caller may give it to others. Being named in its `givers` is not
  enough for that, because those people can't give it to themselves. Then `permissions`,
  `denies` (also "never"), `always`, `own_only`, `limits`, `protects` (who may act on its people)
  and `named` (by another role) say what keeps it from being marked. When `may_change` is
  `false` those are always empty, because they could tell about a hidden channel.
- **`choice`** gives the caller the roles in `pick` and takes those in `drop`. It answers with
  `picked`, `dropped` and `refused`. The first two hold what changed. Refused are roles that the
  page doesn't offer, or not any more, and the others still count. Only the page's roles can be
  picked, and only while it is on. Any marked role can be dropped. During a timeout, the answer
  is `403`, and in a [lockdown](#lockdown) that leaves writing to moderators it is `read_only`.
  Someone who [can only read at first](#checks-for-new-members) can pick roles already, and can only
  read in the channels that those open. Who still waits to be let in is no member, so they can't.
  A role that someone holds in one place only is not touched.
- **The [game shelf](#game-shelf)** can limit games, sections and [shared worlds](#shared-worlds) to
  roles. With a marked role, they open to whoever picks it, as channels do.
- **The answers are not kept,** only the roles. The app sees from those what someone chose.
- **Taking the mark away** takes the role's answers off the page. People who have the role keep
  it, and it counts for their rank again.
- **Taking a marked role from someone does not keep them out: they can pick it again.** To keep
  a person out of a channel, add an exception for that person there. It wins over every role
  that can be picked. What another role denies in a channel doesn't win over one that allows it.

### The log

The log says who did what, to whom and when. It covers moderation, who joins and leaves, and
changes to roles, permissions, channels, invites and the server itself. Nobody can edit it, and entries are
deleted after 90 days.

Entries come newest first, 50 at a time, as `entries` and `has_more`. For the next ones,
pass the last `id` as `before`. `actor_id` (who did it), `user_id` (whom it was about) and
`action` each narrow it down, and so do `place_id` (a channel or group), `since` and `until`
(times such as `2026-12-30T08:00:00Z`; `until` itself is left out). An entry has `id`, `created_at`, `actor_id`, `by_server`,
`action`, `user_id`, `role_id`, `channel_id`, `group_id`, `role_name`, `place_name` and
`details`. The two names are what the role, and the channel or group, were called at that
moment. They are `null` in entries from before the server kept them. Ids that do not apply
are `null`. Without an `actor_id`, `by_server` tells what the server did by itself from what
was done by someone who has deleted their account since. A role, channel or group may have been deleted since.

`people` in the answer has the `id`, `username` and `display_name` of everyone in those
entries, also of those who left. The names are looked up for each answer and are not in the
log, so they go when an account is deleted. For the same reason `details` never holds the id
or name of a person.

| `action` | `details` |
| --- | --- |
| `member_joined` | `invite_id`. `user_id` is who made the invite |
| `member_left`, `member_kicked` | `joined_at`, `roles` (names, the highest first), `invites_deleted`, and `held_in_places` if they held roles in one place (how many). Deleting an account adds no entry |
| `server_created` | |
| `owner_changed` | `how`: `stepped_in`, `taken_back`, `returned` (the new owner deleted their account) or `by_host`. None when the owner gave the server away |
| `stand_in_asked`, `stand_in_accepted`, `step_in_started` | None. `user_id` is the [stand-in](#a-stand-in-for-the-owner) |
| `stand_in_ended` | `why`: `by_owner`, `declined`, `by_stand_in`, `no_answer`, `not_a_member`, `new_owner` or `stepped_in` |
| `step_in_called_off` | `why`: `owner_is_back`, `called_off` or `started_anew` |
| `way_back_ended` | None. The old owner left, or deleted their account |
| `moved_in` | `from`: `discord`, `teamspeak` or `ready_made`. What was made has entries of its own |
| `join_sound_turned_off`, `join_sound_allowed` | |
| `banner_turned_off`, `banner_allowed` | |
| `can_help_removed` | None. Only when someone takes off what another person [can help with](#who-can-help-with-what) |
| `member_banned` | `reason`, `was_member`, and `minutes` and `until` if it ends. Also `old_until`, and what `member_kicked` has if they were a member, and `old_reason` if they were banned already |
| `member_unbanned` | `reason` and `banned_at` of the ban, and `until` if it had an end |
| `timeout_given` | `minutes`, `reason`, `until`. Also `old_until` and `old_reason` when it replaced one |
| `timeout_ended` | `until` and `reason` of the timeout |
| `newcomer_let_in`, `newcomer_refused` | None. `user_id` [asked to be let in](#checks-for-new-members). Never what they answered |
| `newcomer_checks_updated` | Changed: `has_rules`, `needs_approval`, `wait_minutes`. `rules` or `question` is `true` if the words changed |
| `lockdown_started`, `lockdown_ended` | `until`, `read_only`. One that ends by itself adds no entry |
| `lockdown_changed` | Changed: `until`, `read_only` |
| `member_muted`, `member_unmuted`, `member_camera_stopped`, `member_camera_allowed`, `member_taken_out`, `member_let_in` | |
| `visitor_let_in` | None. Someone inside let the person into a voice channel that their roles don't open, [for one visit](#knocking) |
| `member_moved_out`, `member_moved_in` | None. A move adds both, one for each channel |
| `guest_pass_created` | `pass_id`, `expires_in_minutes`, `max_uses`, `may_speak` |
| `guest_joined` | `pass_id`, `uses`. `user_id` is who made the pass, and `by_server` is true. Never the name that the guest typed |
| `guest_pass_ended` | `pass_id`, `uses`, `max_uses`, and the [`reason`](#guests). `user_id` is who made the pass |
| `guest_muted`, `guest_unmuted` | `pass_id` |
| `message_deleted` | `message_id`, `sent_at`, `files` (how many), `is_reply`. Only when someone deletes another person's message, or hides it because of a [report](#reports), which this entry doesn't say. For an answer of the AI, `by_ai` is true and no person is named. For news of a game, so is `is_game_news`, and for people's days `is_celebration` |
| `video_ended` | None. Only when someone ends another person's [video](#watching-a-video-together). `user_id` is who started it |
| `messages_deleted` | `messages` and `files` (how many), and `hours` if they were what one person wrote in that time. `user_id` is empty when a selection was from several people. [Many at once](#deleting-many-at-once) add one entry for each channel |
| `channel_copied` | None. The channel is in `channel_id` |
| `message_pinned`, `message_unpinned` | `message_id`. `user_id` is who wrote the message |
| `quote_removed` | `message_id`, if it was from a message. `user_id` is who was quoted. Only when a moderator removes it |
| `form_created`, `form_deleted` | `name` |
| `form_updated` | Changed: `name`, `fields` (how many). `fields_changed` when any field is different. Never what the fields say |
| `decision_removed` | `message_id`, unless the message is deleted. Only when someone takes off a [decision](#decisions) that another person marked, who is the `user_id` |
| `counter_changed`, `counter_removed` | None. Only when someone types in a name or number, or removes a counter |
| `game_news_added`, `game_news_removed` | `app_id`, `name`, and `only_updates` for one that was added |
| `game_news_changed` | `app_id`. Changed: `name`, `only_updates`. `moved` is true if it went to another channel |
| `link_preview_removed` | `message_id`. Never the link. Only when someone removes a preview from another person's message |
| `task_deleted` | None. `user_id` is who made the [task](#tasks) |
| `picker_removed` | None. Only when someone takes another person off the list of [who picks next](#who-picks-next) |
| `files_cleared`, `files_brought_back` | `files` (how many) and `size` in bytes. Files were [cleared](#what-takes-up-space) or came back |
| `cleared_files_freed` | The same. The host ended the 7 days early. `actor_id` is `null` |
| `reaction_removed` | `emoji`, `message_id`. Only when someone removes another person's reaction |
| `board_cleared`, `board_deleted` | None. Only when a moderator does it to a [whiteboard](#whiteboards) that someone else opened. `user_id` is who opened it |
| `picture_taken_off` | `message_id`, `pictures` (how many). When a moderator takes another person's picture off the [wall](#photo-wall) that they did not put up, or when someone sends `shows_me`. The second has `shows_me: true`, and `actor_id` is `null`, because the log never says who it was. `user_id` is who posted it |
| `report_hidden`, `report_shown`, `report_reopened` | `code`. The message of a [report](#reports) was hidden or shown again, or the report opened again |
| `report_closed` | `code`, `outcome`, `message_deleted`, `message_shown` |
| `incident_opened` | None. `role_id` is who was told, and `user_id` who was put in charge |
| `incident_taken_over` | None. `user_id` is who was in charge before |
| `incident_ended`, `incident_reopened` | None |
| `timeline_entry_removed` | None. Only when someone takes out another person's entry. `user_id` is who added it |
| `tournament_deleted` | None. Only when someone deletes another person's tournament |
| `club_changed`, `club_ended` | None. Only when someone does it to another person's [game club](#game-clubs) |
| `event_changed`, `event_called_off`, `event_post_removed` | `starts_at`, as it was before. Only when someone does it to another person's [event](#events) |
| `badge_created`, `badge_deleted` | `emoji`, `name` |
| `badge_updated` | Changed: `emoji`, `name` |
| `badge_given`, `badge_taken` | `emoji`, `name`. Never what it was for, or what the person answered |
| `theme_removed` | None. Only when someone takes out another person's theme |
| `sound_pack_removed` | None. Only when someone takes out another person's sound pack |
| `emoji_added`, `emoji_removed` | `name` |
| `emoji_renamed` | Changed: `name` |
| `welcome_updated` | Changed: `is_on`, `text`, `channels`, `questions`. The last three only say that it happened |
| `daily_message_set`, `daily_message_removed` | `ends_at` if it has one. Never the words |
| `gif_added`, `gif_renamed`, `gif_removed` | None |
| `role_created` | `name`, `permissions`, and `always`, `never`, `own_only`, `color` and `limits` if it has any |
| `role_deleted` | The same, and `position`, `people` (how many had it) and `held_in_places` (how often it was held in one place) if it was |
| `role_updated` | Changed: `name`, `position`, `permissions`, `always`, `never`, `own_only`, `givers` and `protection` (with the names of the roles), `color`, `hidden_in_list`, `limits` |
| `role_given`, `role_taken` | `name`. Also `invite_id` when an invite gave it, and `actor_id` is then who made the invite. For a role in one place, the entry names the channel or group. `by_server` is true for the role that comes with a temporary channel |
| `role_marked`, `role_unmarked` | `name`. Whether people can [pick the role themselves](#roles-that-people-pick-themselves) |
| `role_picked`, `role_dropped` | `name`. The person did it on the welcome page, so `actor_id` and `user_id` are the same |
| `role_withheld` | `name`, `invite_id`. Someone joined, but the invite could no longer give its role. `actor_id` is `null` |
| `override_changed` | Changed: `allow`, `deny` |
| `channel_created` | `name`, `kind`, and `topic` if it has one. Also `temporary` for a temporary channel |
| `channel_updated` | Changed: `name`, `topic`, `emoji`, `color`, `moved`, `reordered`, `follows_group`, `allows_visitors`, `sound_mode`, `sound_kbps`, `slow_mode_seconds`, `form_only`, `max_people`, `ai`, `background` (the name of a drawing, `picture`, or `null` for none). A new picture in place of another is `picture` twice |
| `group_updated` | Changed: `name`, `reordered`, `moved`, `follows_parent` |
| `channel_deleted` | `name`, `kind`, `messages` (how many went with it), and `topic` if it had one. When the server deletes an empty temporary channel, or the voice channel of [something broken](#something-broke), `by_server` is true |
| `pet_added` | `name`, `kind` |
| `pet_updated` | Changed: `name` |
| `pet_removed` | `name`, `kind`, `game_nights` |
| `group_created`, `group_deleted` | `name` |
| `spacer_created`, `spacer_deleted` | `style`, `text` |
| `spacer_updated` | Changed: `style`, `text`, `align`, `reordered`. For one that moved to another group or out of one: `moved`, with the `style` and `text` it has now |
| `invite_created` | `invite_id`, `expires_in_hours`, `max_uses` |
| `invite_deleted` | `invite_id`, `uses`, `max_uses`, `expires_at`. `user_id` is who made it |
| `server_updated` | Changed: `name`, `screen_limits`, `max_viewers`, `camera_limits`, `recording_allowed`, `link_previews`, `seerr_address`, `temporary_role_id` |
| `game_servers_chosen` | `game_servers`, the ids that the server shows |
| `game_server_restarted` | `game_server`, its id. Someone asked for a restart. Whether it worked is not in the log |
| `away_channel_set` | `minutes` |
| `away_channel_unset` | None. Turned off, or replaced by another channel |
| `celebrations_channel_set`, `celebrations_channel_unset` | None. Choosing another channel adds both, one for each channel |
| `shelf_game_added` | `name`, `roles` |
| `shelf_game_deleted`, `shelf_game_restored` | `name`. Deleted: `worlds`, the names of those that went with it |
| `shelf_game_updated` | `game`. Changed: `name`, `roles`. `picture` is `true` when that changed |
| `shelf_section_added` | `game`, `title`, `roles` |
| `shelf_section_deleted`, `shelf_section_restored` | `game`, `title` |
| `shelf_section_updated` | `game`, `title`, which has `from` and `to` if it changed. Changed: `roles`. `text`, `fields`, `files` and `reordered` are `true` when they changed |
| `shelf_world_added` | `game`, `name`, `roles` |
| `shelf_world_updated` | `game`, `name`, which has `from` and `to` if it changed. Changed: `roles` |
| `shelf_world_deleted` | `game`, `name` |
| `shelf_world_released` | `game`, `name`. `user_id` is who had it |
| `shelf_save_made_newest` | `game`, `name`. `user_id` is who made the save |
| `shelf_section_reverted` | `title`. Someone deleted their account, so an older text counts again, for nobody but editors |

A changed setting is `{ "from": …, "to": … }`, and settings that stayed the same are left
out. `moved` and `reordered` only say that it happened. The log never holds message text,
names of files, themes, sound packs, whiteboards or events, invite codes, internet addresses or devices.

Entries about a report are only shown to someone who can read that report now. The log never
holds what a report says or who sent it.

Of the [game shelf](#game-shelf) the log holds names and titles, never a text, an address or a password.

Entries about a channel or group that the reader cannot see are left out without a trace,
so an app should always say that such entries are not listed. After a channel or group is
deleted, its entries stay visible to everyone with `view_log` only if nobody was kept out
of it, neither by an override nor by a role held there. Otherwise only the owner and administrators
still see them. Someone whose role never lets them see channels doesn't see these entries either.
Entries about the game shelf,
whose `action` starts with `shelf_`, are only for people with `edit_shelf`. Their `roles` are names,
or `null` for everyone.

### Game shelf

What a group knows about the games it plays: how to join, mods, rules, maps. Each game has
sections, and a game or a section can be limited to roles.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/shelf` | | Membership |
| `POST /servers/{server}/shelf/search` | `query` | Membership |
| `GET /shelf/games/{game}` | | Seeing the game |
| `GET /shelf/pictures/{picture}` | | Seeing its game. Answers with the picture |
| `POST /servers/{server}/shelf/games` | `name`, `role_ids`? | `edit_shelf`, like everything below |
| `PATCH /shelf/games/{game}` | `revision`, `name`?, `role_ids`? | |
| `PUT /shelf/games/{game}/picture` | The picture itself, not JSON | |
| `DELETE /shelf/games/{game}/picture` | | |
| `DELETE /shelf/games/{game}` | With [shared worlds](#shared-worlds), `?worlds=` and their number | |
| `POST /shelf/games/{game}/restore` | | |
| `POST /shelf/games/{game}/sections` | `title`, `text`?, `fields`?, `file_ids`?, `role_ids`? | |
| `PATCH /shelf/sections/{section}` | `revision`, and any of those | |
| `PUT /shelf/sections/{section}/place` | `after`: the section to put it after, or `null` for first | |
| `DELETE /shelf/sections/{section}` | | |
| `POST /shelf/sections/{section}/restore` | | |
| `GET /shelf/sections/{section}/versions` | | |
| `GET /shelf/versions/{version}` | | |
| `GET /servers/{server}/shelf/deleted` | | |
| `POST /servers/{server}/shelf/readers` | `role_ids`, `game_id`? | |
| `POST /servers/{server}/shelf/files` | `name`, `size` in bytes | |

Reading the shelf:

- The shelf has `can_edit` and `games`, by name. A game has `id`, `name`, `picture`, `role_ids`,
  `revision`, its `sections` with `id` and `title` in the order that the group chose, and
  `last_change`: `changed_at`, `changed_by` and `changed_by_name`, or `null` without a section. Its
  `worlds` are the [shared worlds](#shared-worlds).
- One game has the same, with `server_id` and `can_edit`, and its sections in full: `id`, `title`,
  `text`, `fields`, `files`, `role_ids`, `revision`, `changed_at`, `changed_by` and
  `changed_by_name`. The text is formatted like a [message](#messages).
- `fields` are the addresses and passwords, each with a `kind` (`address` or `password`) and a
  `value`. Cover them until the person asks for one.
- **What someone may not see is missing, and nothing says so.** That goes for every list, count,
  date and search here, and for files. A game whose sections are all closed looks empty. An app
  must not guess either: "Only for some roles" may stand only at what the person can see.
- Something closed, something that was taken off and something that never was all answer `404`.
- Searching looks through titles, texts and the names of games, never through `fields`. It gives up to
  50 sections, each with `id`, `title`, `game_id` and `game_name`.

Who can see something:

- `role_ids` is `null` for everyone, or a list of roles. With an empty list, only people with
  `edit_shelf` see it. They see everything on the shelf. For a section, someone needs to see its
  game too. The role that everyone has can't be in the list. Someone who holds a role only
  [in one channel or group](#roles-in-one-channel-or-group) doesn't see more.
- A role that is deleted opens nothing: it is only missing from the list from then on.
- **A new section with `fields` starts with an empty list** if `role_ids` is left out. Saving a
  new or changed address or password in a section that is open to everyone answers `400` without `role_ids`,
  so ask the person first.
- `readers` answers with the `user_ids` of everyone who could read something with this choice,
  so that an app can show them before it saves. `game_id` is the game that a section is in.

Editing it:

- `revision` is the one that the person saw when they started. If someone else has changed the
  section or the game since, the answer is `409` and nothing is saved.
- `fields` and `file_ids` replace the whole list. A section can have 10 fields and 20 files. A
  title and the name of a game can have 80 characters, a field 200 and a text 10,000.
- Announce a file here, then upload it [as always](#files) and save the section with its id.
  Whoever sees the section can load it. [`file_bytes` and `all_files_bytes`](#limits-for-roles)
  count here too.
- A picture is a PNG without opacity, up to 1,600 pixels on each side and 500,000 bytes, with
  nothing in it but the picture. The server never decodes it. Apps check it too. The picture of an
  id never changes. All pictures of a shelf together can have 50 MB. After that, `PUT` answers `409`.
- A server can have 200 games, and a game 50 sections.

Earlier versions, and what was taken off:

- The `versions` of a section are the current one and those of the last 30 days, the newest
  first, each with `id`, `title`, who wrote it and when, and `replaced_at`. One of them also has the
  `text`, `fields` and `files`. To use it again, save the section with them.
- Only people with `edit_shelf` can see them, also when the section is open now: an old one may
  hold a password from before. A section keeps up to 500, and then its contents can't change
  until old ones end. It can still be deleted, or limited to other roles.
- Games and sections that were deleted can come back for 30 days, for the same roles. `deleted`
  lists them as `games` and `sections`, each with `id`, `name`, `game_id`, `game_name`, `deleted_at`
  and `deleted_by`. Sections whose game was deleted come back with it. Its
  [shared worlds](#shared-worlds) never do.

`shelf_changed` on [the live connection](#live-updates) goes only to people for whom something
looks different. It has no number, because a gap would tell the others that something is hidden.
So also load the shelf again after `access_changed`, after `resync` and after connecting again.

### Shared worlds

A game on the [shelf](#game-shelf) can have shared save games. Someone takes a world, plays, and gives it
back with a new save. Meanwhile the others see who has it. `has_shared_worlds` in `GET /servers/{server}`
is `true` on servers that know this.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /shelf/worlds/{world}` | | Seeing the world |
| `POST /shelf/worlds/{world}/take` | | The same |
| `POST /shelf/worlds/{world}/files` | `size` in bytes, `sha256` | The same |
| `POST /shelf/worlds/{world}/give-back` | `take`, `file_id`?, `builds_on`, `words`? | Having the world |
| `POST /shelf/worlds/{world}/copies` | `file_id`, `builds_on`?, `words`? | Seeing the world |
| `POST /shelf/saves/{save}/newest` | | The same |
| `POST /shelf/games/{game}/worlds` | `name`, `role_ids`? | `edit_shelf` |
| `PATCH /shelf/worlds/{world}` | `revision`, `name`?, `role_ids`? | `edit_shelf` |
| `DELETE /shelf/worlds/{world}` | | `edit_shelf` |
| `POST /shelf/worlds/{world}/release` | `take` | `edit_shelf` |
| `GET /me/world-notices` | | |
| `PUT /me/world-notices/{world}/seen` | | |

All of them answer with the world, apart from `files`, `DELETE` and the last two.

Seeing worlds:

- Each game on the shelf has its `worlds`, by name, each with `id`, `game_id`, `name`, `role_ids`,
  `revision`, `newest`, `taken` and `released`.
- `newest` is the save that the next person gets, or `null` for a world that nobody has started. A save
  has `id`, `file_id`, `size`, `sha256`, `files` (how many, without folders), `unpacked_size`, `words`, `made_by`,
  `made_by_name`, `made_at` and `builds_on`, which is the save before it, or `null`.
- `taken` says who has the world: `id`, `by`, `by_name` and `at`. Only that person also gets `device`, the name
  of the device on which they took it. It is empty once that device was signed out.
- `released` is only for someone from whom an editor took the world, with `by_name` and `at`. It goes when they take
  the world again or keep a copy.
- One world has the same, with `server_id`, `can_edit`, `people`, `saves` and `copies`. `people` is how many
  can load every save here, with those who have `edit_shelf`. Show it before someone sends a save.
- `role_ids` works as for a section, and so does **what someone may not see:** they get no world, no name, no
  size and no count, and every address answers `404`. Whoever sees a world may take it.

Taking it and giving it back:

1. `take` gives the world to the caller. Keep the `id` in `taken`: it is another one each time, and `give-back` needs it.
   Then load the file of `newest` as [any file](#files), and check its `sha256`.
2. To give it back, announce the new save in `files` with its size and the SHA-256 of the zip file, in 64
   hexadecimal digits. Upload it [as always](#files). The server refuses anything with another checksum.
3. `give-back` takes `file_id`, and in `builds_on` the save that they took, or `null` for a new world. Until it answers,
   the caller still has the world. **Without `file_id` nothing is sent,** for someone who didn't play.

- `words` can have 100 characters, for what happened.
- `copies` keeps a save beside the world, whoever has it. That is the only way for everyone who doesn't have the
  world, and for someone from whom it was taken. A file that `give-back` refused with `409` can still
  go there without another upload.
- The last 5 saves and the last 5 copies stay. If these saves are all from one person, the newest of someone else stays as
  a sixth. Older ones are deleted from the disk at once.
- `newest` makes a save or a copy the newest again, which is not possible while someone has the world.
- A save is a zip file as [the app unpacks it](security-model.md#shared-saves). The server reads only the list of names
  and sizes in it. It refuses what no app would take.
- [`max_file_bytes`](#servers-and-members), [`file_bytes` and `all_files_bytes`](#limits-for-roles) count here too.
- During a timeout, and for most people during a [lockdown](#lockdown) that stops writing, someone can only give a world
  back without a save.

| `code` | Status | What it means |
| --- | --- | --- |
| `world_taken` | `409` | Someone has it. Someone else was faster, or it is the caller, maybe on another device |
| `world_released` | `409` | It isn't theirs any more, or `take` is from an earlier time. Offer to keep a copy |
| `save_outdated` | `409` | It builds on another save than the one that they took. Offer to keep a copy |
| `save_too_large` | `400` | It is larger than a file can be here |
| `save_refused` | `400` | The zip file holds something that no app would unpack |
| `worlds_would_go` | `409` | See below |

Looking after worlds:

- A game can have 20 worlds. A name can have 80 characters.
- `revision` is for the name and the roles only. It stays the same when someone takes the world.
- `release` takes a world from whoever has it, by the `id` in `taken` that the editor saw. That person hears who did it.
- **Deleted worlds can't come back,** and neither can those of a game that is taken off the shelf. So
  `DELETE /shelf/games/{game}` needs `?worlds=` with their number, once the person was told the name of each. With another number,
  or without it, the answer is `409` and nothing is deleted.

Someone who has a world for a day is reminded once. `GET /me/world-notices` has `notices`, each with `world_id`,
`world_name`, `game_id`, `game_name`, `server_id`, `server_name`, `kind`, `at`, and `by_name` for `released`:

| `kind` | What |
| --- | --- |
| `still_yours` | They have had the world for a day |
| `released` | `by_name` took it from them. It is missing if that account is gone |

`seen` ends both for that world, on all devices. Changes come as `world_notices_changed` on [the live
connection](#live-updates), and [phones](#notifications) get the same as `worlds`. Other changes to a world come as
`shelf_changed`, to people who can see it.

### The history of a person

What moderators did about one person and the reports about them, in one list. The server stores
nothing extra for it: each event goes when the log, the ban or the report does.

Events come newest first, 50 at a time, as `events` and `has_more`. For the next ones, pass the
last `id` as `before`. `kind=actions` lists only timeouts, removals and bans, and `kind=reports`
only reports.

| `kind` of an event | What it has | Also needs |
| --- | --- | --- |
| `timeout_given` | `reason`, `minutes`, `until` | |
| `timeout_ended` | `reason` and `until` of the timeout | |
| `member_kicked` | | `view_bans` |
| `member_banned` | `reason`, and `minutes` and `until` if it ends | `view_bans` |
| `member_unbanned` | `reason` of the ban, and `until` if it had an end | `view_bans` |
| `report` | `report` | `handle_reports`, and being able to [read that report](#who-reads-it) |

- Every event has `id`, `kind` and `created_at`. What does not apply is `null`. `actor_id` is who
  did it, or `null` for someone who has deleted their account since. It is always `null` for a
  report, because nobody learns who sent one.
- `report` has `code`, `kind`, `reasons`, `channel_id`, `taken_by` and `outcome`, as in
  [the list of reports](#handling-a-report), and never what was reported, added or noted.
- A ban that is still on stays in the list after the log's 90 days, without `minutes`.
- `member` is `null` for someone who is not in the server now. Otherwise it has `joined_at`,
  `role_ids` and `invited_by`, who made the invite they used. That is `null` unless the caller could see that
  invite in the [list of invites](#servers-and-members), and after 90 days.
- `people` has the names of everyone mentioned, as in [the log](#the-log).

Nobody reads the history of someone who ranks at or above them, or their own, and the answer is then
`403`. For someone who left, the highest role that they had then counts for 90 days. If that role is deleted, only the owner and administrators can read it. If the caller
may not see anything about a person who isn't a member, the answer is `404`, as for someone who was never
there. Nothing says that something was left out, so an app should always say that it shows only what
the reader's roles allow.

### Badges

A server can make up badges and give them to its members. They show on a person's profile in that
server.

| Request | Body | Permission |
| --- | --- | --- |
| `GET /servers/{server}/badges` | | `give_badges` |
| `POST /servers/{server}/badges` | `emoji` or `custom_id`, `name` | `give_badges` |
| `PATCH /servers/{server}/badges/{badge}` | `emoji`? or `custom_id`?, `name`? | `give_badges` |
| `DELETE /servers/{server}/badges/{badge}` | | `give_badges` |
| `GET /servers/{server}/badges/{badge}/people` | | `give_badges` |
| `GET /servers/{server}/members/{user}/badges` | | |
| `PUT /servers/{server}/members/{user}/badges/{badge}` | `reason` | `give_badges` |
| `DELETE /servers/{server}/members/{user}/badges/{badge}` | | `give_badges` |
| `PUT /me/badges/{badge}` | `shown` | |
| `DELETE /me/badges/{badge}` | | |

- **A badge** has an `id`, a single `emoji`, `custom_id`, a `name` of 1 to 30 characters and `is_given`. No two in a server
  have the same name, and a server has up to 50. They come in the order in which they were made.
- **An emoji of the [server](#emoji)** goes in `custom_id`, as in a reaction. In the answers, `emoji` is then
  the name between colons that it had. Show that if the id is not in the list of the server. Without one,
  `custom_id` is `null`.
- **It can't change once someone was given it:** `PATCH` then answers `409`. Otherwise someone who agreed to
  one badge could end up with another.
- **Giving one** takes a `reason` of 1 to 150 characters, which says what it is for. One can give
  oneself a badge.
- **It waits for the person.** Until they send `shown: true`, it is on no profile. `shown: false` hides it,
  and `DELETE /me/badges/{badge}` refuses it or gives it back for good.
- **A profile** has `badges`, the oldest first, each with `id`, `emoji`, `custom_id`, `name`, `state`, `reason`, `given_by`,
  `given_by_name` and `given_at`. `given_by` and `given_by_name` are `null` once that person deleted their account.
  Others get only those with the state `shown`. The person also gets those that are `waiting` or
  `hidden`.
- **Nobody gets the same badge twice.** For people with `give_badges`, the answer also has
  `given_before`, the ids of badges that the person has or had. Giving one of those answers `409`.
- **A no looks like no answer.** `people` lists each `user_id` with `shown`, and with `given_at` if it is
  shown. One that the person refused, gave back or hid stays there with `shown: false`, like one they did
  not answer. No event tells others about it either. An app must not let the
  difference show.
- **Someone who is blocked** by the person gets the same answers, but the badge counts as refused and the
  person hears nothing. So nobody else can give them that badge either. Telling others why would give
  the block away.
- **Rank does not matter.** Anyone with `give_badges` can give a badge to every member and take it away,
  also from the owner.
- `reason` and `name` are untrusted, like a message, and an app opens no link in them.
- **Leaving the server** deletes the person's badges. Deleting a badge takes it from everyone, and
  `server_updated` announces that.
- An older server answers `404` to all of this, so an app then leaves badges out.

### Stats

Hours together in calls, the games played most and the longest calls, for members who joined in.
[The security model](security-model.md#stats-of-a-group) says what is stored.

| Request | Body | Permission |
| --- | --- | --- |
| `GET /servers/{server}/stats?month=2026-12` | | |
| `PUT /servers/{server}/stats/me` | `terms` | |
| `DELETE /servers/{server}/stats/me` | | |

```json
{
  "joined": true,
  "month": "2026-12",
  "months": ["2026-12", "2026-11"],
  "own_minutes": 1210,
  "hours": 120,
  "games": [{ "name": "Hollow Hills", "hours": 60 }],
  "calls": [{ "channel_id": "<channel id>", "month": "2026-11", "minutes": 312, "people": ["<user id>", "<user id>"] }]
}
```

- **Someone who has not joined in** gets only `"joined": false`, whoever they are.
- **Joining in** takes `terms`, the number of the text that the app showed about what is counted. It is 1
  now. Any other number answers `409`. When more is counted one day, the number goes up, so that an older app can't agree to what it did not
  show. The text has to say that the totals of games stay after leaving, that the server keeps
  the ten longest calls of each voice channel, and that whoever runs the server could look at all of it.
- **Leaving** deletes the person's own totals and their name on the calls at once. A new start counts from zero.
- **`month`** can be left out for the current one. Months begin by UTC. `months` has those with a number for
  the caller, and always the current one, the newest first. They go back a year at most.
- **`own_minutes`** is only for the caller.
- **`hours`** is the sum of everyone's hours, rounded to tens. 0 stands for under 10. It is `null` if fewer than three people were
  counted. Show the same for `null` whatever the reason, because the server doesn't tell it.
- **`games`** has up to 5, with the most hours first and then by name. Their hours are the sum of all who played, rounded in the same way. A
  game that fewer than three people played is left out. The names are untrusted, as in
  [what someone plays](#what-someone-plays).
- **`calls`** has the 10 longest of all months that the caller may see, the longest first. `people` are
  those who joined in, at least two. A call goes on through a break of up to 2 minutes. If the server starts again,
  a new one begins. So it does when someone is counted who joined in during the call.
- **What counts** is time with at least two people who joined in in one voice channel, but not in the [away
  channel](#away-channel). The server looks every 10 seconds. A game counts for as long as the person shows it. A server counts up to 500
  different games in a month, and up to 50 from one person.
- **Nothing announces a change,** so load the page when it opens.
- An older server answers `404` to all of this.

### Requests for films and series

`seerr_address` in a server's settings is the address of a [Seerr](media-requests.md), or `null`.
It starts as `null`, and older servers leave it out. Every member can read it.

- `PATCH /servers/{server}` with an address sets it, and with `null` takes it away.
- It must be `https://`, a name and at most a port. Anything more, such as a path, a password or
  letters outside a to z, is refused.
- The server keeps it in one form: small letters, no `/` at the end and no port 443. So an app can
  compare it with the address that the person agreed to.
- **The server never contacts it.** An app checks the address again itself before it sends
  anything there.

### Game servers

The host can list the group's game servers [on the machine](self-hosting.md#show-your-game-servers).
Where that is off, `on` is false, `asked_at` is `null` and the lists are empty.

- `GET /servers/{server}/game-servers` gives members `on`, `asked_at`, `now` (this server's clock) and
  `game_servers`, in the host's order. The answers can be 45 seconds old if a game server is silent, and there is no live update about them. So ask again every 30
  seconds, and only while they are on the screen.
- `GET /servers/{server}/game-servers/choices` gives `on` and everything in the host's list as `id`,
  `name`, `game` and `chosen`. `is_asked` says whether anything asks it how many people play, and `can_restart`
  whether the host lets the app restart it.
- `PUT /servers/{server}/game-servers/choices` with `{ "ids": ["friends-world"] }` replaces what the
  server shows. `409` where this is off. Both take `manage_server` and an account that can create servers.
- `POST /servers/{server}/game-servers/{id}/restart` asks for a restart, with `restart_game_servers`. It
  answers `204` at once, and the restart begins within seconds. `409` if it does not run, was restarted less than 10
  minutes ago, or the host does not allow it. If nothing came of it, ask again after a minute. Say how many people play before you send this.

| Field | Meaning |
| --- | --- |
| `id` | Up to 32 small letters, digits and hyphens. The host chose it |
| `name` | Up to 60 characters |
| `game` | Which game it is in the host's words, up to 60 characters, or `null` |
| `protocol` | `minecraft` (Java), `valve`, or `null` if nothing asks it. More can come |
| `join` | A name or numeric address with a port, or `null` |
| `state` | `up`, `down` if it gave no answer, or `unknown` when nobody has asked for 2 minutes. Without a `protocol` it says whether the container runs. More can come |
| `last_answer_at` | When it last answered, or `null` if not since the program that asks started |
| `players`, `most_players` | Numbers, or `null` if it is not up, the game does not say, or the host hides them |
| `map` | Up to 60 characters, or `null` |
| `player_names` | `null` unless the host shows them. Can be shorter than `players` says, and at most 100 |
| `container` | `running`, `stopped`, `missing` if there is none, `restarting`, or `unknown` when the program that restarts went silent. `null` if the app can't restart it |
| `restart_again_at` | When it can be restarted again, or `null` if that is now |
| `last_restart` | `null`, or `at`, `ended` (`worked`, `failed`, or `null` while it goes on or if nobody knows) and `by` (`id` and `name`). `by` is `null` if someone in another server asked for it. Only restarts from the app count |

A deleted account is the nil id with the name "Deleted account".

The game server itself chose `map` and `player_names`. Show them as plain text.

## Roles and permissions

| Request | Body |
| --- | --- |
| `POST /servers/{server}/roles` | `name`, `permissions`?, `always`?, `never`?, `own_only`?, `knows_parts`?, `color`?, `limits`? |
| `PATCH /servers/{server}/roles/{role}` | `name`?, `permissions`?, `knows_parts`?, `expected_permissions`?, `always`?, `never`?, `expected_always`?, `expected_never`?, `own_only`?, `expected_own_only`?, `givers`?, `expected_givers`?, `protection`?, `expected_protection`?, `position`?, `color`?, `hidden_in_list`?, `limits`?, `expected_limits`? |
| `DELETE /servers/{server}/roles/{role}` | |
| `PUT` or `DELETE /servers/{server}/members/{user}/roles/{role}` | |
| `GET /servers/{server}/place-roles` | |
| `PUT` or `DELETE /channels/{channel}/members/{user}/roles/{role}` | |
| `PUT` or `DELETE /servers/{server}/groups/{group}/members/{user}/roles/{role}` | |
| `GET /ready-made-roles` | |

`GET /ready-made-roles` lists roles to offer as a starting point, each with `name` and
`permissions`. "Moderator" is for the whole server. "Channel Admin", "Operator" and "Voice" are
meant to be held [in one channel or group](#roles-in-one-channel-or-group). Adding one is an
ordinary `POST`, after which it can be changed like any other role.

`permissions` replaces the whole list. So that two people do not undo each other's
changes, apps always send `expected_permissions` with it: the list as it was when they
loaded the role. If the role allows something else by now, the answer is `409` and nothing
in the request is saved. Load the server again and show the role as it is.

`color` looks like `#ffd24d`, or is `null` for a role without one. Apps write a person's
name in the color of their highest role that has one, in a shade that can be read on their
own background. The role that everyone has cannot have a color.

Apps put the people who are online under their highest role in the list of people.
`hidden_in_list` is `true` for a role to skip there, and `false` at first. It is only about
looks: every member can still read the role and who has it. The role that everyone has cannot
be hidden, because it is never a group.

Giving and taking a role needs `give_roles`, for a role in one place only there, and everything
else here `manage_roles`. Listing takes nothing.
Permissions are lists of names:

| For the whole server | Also settable for a channel or group |
| --- | --- |
| `administrator`, `manage_server`, `limit_shares`, `switch_recording`, `set_away_channel`, `manage_invites`, `create_invites`, `kick_members`, `ban_members`, `view_bans`, `undo_bans`, `time_out_members`, `turn_off_join_sounds`, `view_log`, `handle_reports`, `lock_down`, `let_in_members`, `share_themes`, `remove_themes`, `turn_off_banners`, `use_join_sound`, `poke`, `manage_emoji`, `edit_welcome`, `give_badges`, `make_events`, `restart_game_servers`, `edit_shelf`, `open_incidents` | `view_channel`, `send_messages`, `add_reactions`, `attach_files`, `manage_messages`, `remove_reactions`, `pin_messages`, `save_copies`, `manage_channels`, `make_channels`, `delete_channels`, `arrange_channels`, `change_channel_sound`, `make_temporary_channels`, `manage_roles`, `give_roles`, `change_channel_permissions`, `explain_access`, `connect`, `speak`, `whisper`, `use_camera`, `share_screen`, `start_streams`, `share_sound`, `record_calls`, `mute_members`, `move_members`, `take_out_members`, `join_full_channels`, `priority_speaker`, `invite_guests` |

A few reach further than their name says:

- `manage_channels` also covers changing the temporary channels of others.
- `manage_emoji` also covers the [GIFs](#gifs) of the server.
- `record_calls` lets someone [record a call](#recording). Everyone has it at first.
- `lock_down` lets someone stop the whole server from taking new people, and from writing, for up
  to 3 days. Of the roles a server starts with, none has it, but the ready-made one for
  moderators does. See [lockdown](#lockdown).
- `let_in_members` is for deciding who gets in where [a moderator has to let people in](#checks-for-new-members). At first
  only the owner and administrators have it, and the ready-made "Moderator".
- `edit_welcome` is for the [checks for new members](#checks-for-new-members). Turning one off while
  that would let people in takes `let_in_members` too.
- `handle_reports` shows what was [reported](#reports), but not a report about oneself, about
  someone who doesn't rank below, or from a channel that the person can't see.
  [Roles held in one channel or group](#roles-in-one-channel-or-group) count neither for who has it
  nor for the rank.
- `make_events` lets someone plan [events](#events), and also change and call off those of others.
  Planning a [stream](#planned-streams) of one's own needs what streaming needs instead.
  Nobody has it at first but the owner and administrators. The ready-made "Moderator" has it.
- `give_roles` in a channel or group is for [roles held only there](#roles-in-one-channel-or-group).
- `edit_shelf` also lets someone read everything on the [game shelf](#game-shelf), with every
  password there. No role has it at first.
- `open_incidents` lets someone say that [something broke](#something-broke), which makes two
  channels, and take over, end or open again those that they can see. It needs no
  `make_channels`. At first only the owner and administrators have it.
- `join_full_channels` lets someone into a [temporary channel](#temporary-channels) that is
  full.
- `invite_guests` lets someone bring people without an account into a call, together with `connect`.
  See [guests](#guests). At first only the owner and administrators have it.
- `save_copies` lets someone [save a copy](#saving-a-copy) of a text channel that they can read. At first
  only the owner and administrators have it.
- `give_badges` covers making, changing and deleting [badges](#badges) too. At first only the owner
  and administrators have it.

These hold for all of them:

- Every member has the role at position 0. A higher position outranks a lower one.
- `self_pick` says whether [people can pick the role themselves](#roles-that-people-pick-themselves).
  Such a role gives no rank.
- People can only change, give or take roles below their own highest role, and only
  kick or ban members ranked below them. The owner outranks everyone.
- Nobody can give away or take away a permission that they lack. For giving, taking or
  deleting a role, that includes what the role allows or denies in channels and groups.
- `administrator` and the owner can do everything, in every channel. A timeout still stops
  an administrator, but never the owner.

### Always and never

A role says one of four things about each permission. `permissions` holds what it allows. A
permission can also be in one of these lists, which every role has:

| List | Meaning |
| --- | --- |
| `always` | Allowed, and no override in a channel or group can deny it. It is in `permissions` too, and has to be one that can be set for a channel |
| `never` | Not allowed, whatever else allows it: another role, an override, or always. It can't be in `permissions` as well |

- Neither changes anything for the owner and administrators, so `administrator` can be in
  neither list. A timeout, a mute, a stopped camera and being taken out of a call still take
  away what a role always allows.
- **Always takes `administrator`.** Only administrators can change that list. Giving, taking or
  deleting such a role, also with an invite, takes having the same permissions always yourself.
  `view_channel` in it opens every private channel to the role, but gives no `connect` or
  `speak` with it.
- **Never takes the same as taking a permission away**: `manage_roles`, a higher role than the
  one that changes, and the permission itself. So nobody can take it off themselves, but someone
  who leaves the server and comes back has none of their roles. On the role
  that everyone has, it counts for people with higher roles too.
- A list that is sent replaces the old one, and one that is missing stays. But `permissions`
  goes first: what it now holds leaves `never`, and what it no longer holds leaves `always`. So
  an app that doesn't know the two lists still does what it shows.
- `expected_always` and `expected_never` work like `expected_permissions`.
- A server where roles have no `always` and `never` doesn't know them, and would ignore them.

### Roles in one channel or group

Someone can hold any role in one channel or group only. There is one list of roles, so such a
role has its place in the same order as the others.

- **What it gives.** Only what can be set for a channel, and only there. It counts after the
  overrides for roles, so it beats what the channel denies to everyone, and before the override
  for the person. `always` and `never` count there too. The role's limits and its color do not.
- **Overrides for the role** are for people who have it in the whole server. They change nothing
  for someone who holds it only in one place.
- **Rank.** For anything done in that place, a person ranks by the highest role that they hold
  there or in the server, and so does whoever they act on. Everywhere else it changes nothing.
  Moving someone takes the rank in both channels. A change in a group takes it in every group and
  channel that follows the group too.
- **Giving and taking** needs `give_roles` there, a higher rank there, and everything there that
  the role allows or says never to. For one that says `always`, it takes having the same always
  there. Someone with [limits](#limits-for-roles) can't lift a person above them this way.
- **Changing or deleting the role** also takes having what changes in every place where someone
  holds it, because it changes what they can do there.
- **Groups.** A channel that follows its group uses the roles held in the group as well as its own.
  So does a group that follows the group around it, and with it the channels that follow it.
  When one stops following, it gets a copy of them. When it follows again, its own are dropped, and
  whoever does that must be allowed to give or take each one that this changes.
- **It ends** when the person leaves the server, and with the role, the channel or the group.
- `place-roles` lists each with `user_id`, `role_id`, and `channel_id` or `group_id`. It leaves out
  channels that the person asking cannot see. A group is in it if they can see the group or a channel
  that follows it, also by way of an inner group.
- `?dry_run=true` on a `PUT` or `DELETE` saves nothing and answers like a
  [trial run of a role](#limits-for-roles).
- Up to 100 roles can be held in one channel or group.

An older server has no `temporary_role_id` in its answers, and knows nothing of this.

### Who may act on a role, and who may give it

Three more settings of a role, all empty at first, so an update changes nothing for anyone:

| Setting | What it holds |
| --- | --- |
| `protection` | For each act, the ids of the roles whose people may do it to the people with this role |
| `givers` | The ids of roles whose people may give this role |
| `own_only` | Those of its `permissions` that its people may not give to others |

**`protection`** has up to five names. One that is missing means everyone who ranks above, and an
empty list means nobody.

| Name | Covers | Takes |
| --- | --- | --- |
| `remove` | Kicking and banning | `kick_members` and `ban_members` |
| `time_out` | Giving and ending a timeout | `time_out_members` |
| `mute` | Muting and stopping a camera, and ending both | `mute_members` |
| `move` | Moving to another call, taking out of one and letting back in | `move_members` and `take_out_members` |
| `whisper` | Whispering | `whisper` |

- It only makes the rule about ranks stricter. Whoever acts also needs the permission and the
  higher rank. Whispers don't go by rank, so there it is the only rule about who.
- When someone has several roles that say so, whoever acts has to be allowed by each of them.
- The owner and administrators are always allowed. An administrator still has to rank above.
- For muting, moving and whispering, a role [held only there](#roles-in-one-channel-or-group)
  counts on both sides. Moving takes it in both channels.
- Changing one takes the permissions in the last column, with `manage_roles` and the higher rank.
- It keeps nobody out who may change the role or take it away from someone.
- A whisper that a role prevents looks like one that the person does not accept.
- In a `PATCH`, `protection` holds only the names to change, and `null` stands for everyone who ranks
  above. `expected_protection` works the same way.

**`givers`** lets people hand out a role without `give_roles`, and without having what it allows.

- They have to rank above the role. They never give it to themselves or take it from themselves,
  and take it only from people who rank below them. During a timeout, or when a role of theirs says
  never to `give_roles`, they can do neither.
- Invites with the role follow the same rules, both when they are made and when someone joins.
- Their own [limits](#limits-for-roles) still count.
- In one channel or group, they can give it only if they have everything there that the role allows.
- **Changing the list** takes what giving the role takes, without being named for it.
- Such a role can't allow `administrator`, `manage_roles`, `give_roles` or
  `change_channel_permissions`, also not in a channel or group, and it can't be a giver of another
  role. Whatever would lead to that is refused with `400`.
- **Giving someone a role that is a giver** takes being able to give the other role too. Otherwise
  two people could do for each other what neither may do alone. The same goes for a role for temporary
  channels.

**`own_only`** makes having a permission and giving it two things.

- Wherever a change takes having a permission, it also takes being allowed to give it: in a role, in a
  channel, and when giving, taking or deleting a role that has it.
- With several roles, one that allows the permission without it in `own_only` is enough. A [role that
  people pick themselves](#roles-that-people-pick-themselves) doesn't count for that. Otherwise, picking
  one would free someone from what their other roles say.
- It changes nothing for the owner and administrators, so it can't hold `administrator`.
- It can only hold what the role allows. What leaves `permissions` leaves this list too.

`expected_givers` and `expected_own_only` work like `expected_permissions`. A role that is deleted leaves
all these lists. A server where roles have no `protection` knows none of this, and would ignore it.

### Parts of broad permissions

Some permissions used to cover more. Now each of these names stands for one thing, and what
it also covered has names of its own:

| Name | Covers | Its parts |
| --- | --- | --- |
| `manage_channels` | Name, topic, emoji and color | `make_channels`, `delete_channels`, `arrange_channels` (order, groups and spacers), `change_channel_sound` |
| `manage_roles` | Making, changing and deleting roles | `give_roles`, `change_channel_permissions`, `explain_access` |
| `manage_server` | The server's name | `limit_shares`, `switch_recording`, `set_away_channel`, `manage_invites`, `manage_emoji`, `edit_welcome` |
| `ban_members` | Banning | `view_bans`, `undo_bans` |
| `mute_members` | Muting in calls | `turn_off_join_sounds` |
| `move_members` | Moving to another call | `take_out_members`, `join_full_channels` |
| `share_screen` | Sharing in a call | `start_streams`, `share_sound` |
| `manage_messages` | Deleting messages of others | `remove_reactions`, `remove_themes`, `pin_messages`, `turn_off_banners` |
| `attach_files` | Files in messages | `share_themes` |

- The update to this version gave every part to whoever had the broad name, in roles, channels
  and groups. So nobody gained or lost anything.
- **`knows_parts`.** An app that knows these parts sends `knows_parts: true` with every
  `permissions` of a role, and with every `allow` and `deny`, also those in the `overrides` of
  a new channel. The server then takes the lists as they are.
- **Older apps** leave it out, and send back the names they don't know. So the server ignores
  the parts in such a request. If a broad name changed, its parts change with it. If it did
  not, they stay as they were.
- `record_calls`, `use_join_sound` and `use_camera` belong to no broad name, so an older app
  can't change them. The update that brought `use_camera` gave it to whoever could share a
  screen, and denied it wherever `share_screen` was denied. `poke`, `handle_reports`, `give_badges`,
  `make_events`, `restart_game_servers`, `invite_guests`, `lock_down`, `save_copies` and `let_in_members` belong to none either, but any app can
  change them.
  `edit_shelf` belongs to none, and older apps can't change it.

### Limits for roles

A role can also say how much its people may do. `limits` in a role holds the ones it sets:

| Name | The most | From, to | Goes with |
| --- | --- | --- | --- |
| `timeout_minutes` | Length of a timeout | 1, 40,320 | `time_out_members` |
| `ban_minutes` | Length of a ban. With it, nobody can ban for good | 1, 5,256,000 | `ban_members` |
| `file_bytes` | Size of one file | 1 | `attach_files` |
| `all_files_bytes` | Size of all the person's files in this server | 1 | `attach_files` |
| `temporary_channels` | Temporary channels that one person has at a time | 1, 50 | `make_temporary_channels` |
| `invite_uses` | Uses of an invite | 1, 1000 | `create_invites` |
| `invite_hours` | How long an invite lasts | 1, 720 | `create_invites` |
| `share_height` | Height of a shared picture | 360, 8640 | `share_screen` |
| `share_fps` | Its frames per second | 5, 480 | `share_screen` |
| `share_kbps` | Its speed | 250, 500,000 | `share_screen` |

- **Which counts.** Only roles that set a limit count, also one that doesn't give the
  permission, and the highest value wins. Without any, only the server's own limit applies,
  which nobody ever passes. To hold everyone to a limit, set it on the role that everyone has.
  The owner and administrators have only the server's limits.
- **Yours.** `limits` in `GET /servers/{server}` has those that count for the caller. It is
  missing on older servers, which have no such limits. `access_changed` tells when to load it
  again.
- **Shares.** The server can't look inside encrypted video, so the app has to apply the three
  for a share itself. Nothing may rely on them.
- **Changing.** `limits` in a request holds only the ones to change, and `null` takes one away.
  So an app never changes a limit that it does not know. `expected_limits` holds what the same
  ones were when the person started. If one is something else by now, the answer is `409` and
  nothing is saved.
- **Nobody passes on more than their own.** Someone with a limit can't set a higher one or take
  one away, and can't allow what it is about in a role without a limit. They also can't lift a
  person above it by giving, taking or deleting a role, or with an invite. That is `403`.
- **In a channel.** Limits are for the whole server. An override that allows something in a
  channel takes only the permission.
- Limits count when something is made. A timeout, ban or invite from before stays as it is.

`PATCH /servers/{server}/roles/{role}?dry_run=true` saves nothing, and answers with the
`people` for whom something would change: `user_id`, what they `gained` and `lost` in the server
as a whole or in a channel, and the limits that change for them in `old_limits` and
`new_limits`, where `null` means none. `more_people` is true when there are more than the 200
that are listed. `opened_channels` holds the channels that someone could not see before. All of
it is only about channels that the person asking can see, and says nothing of others.

Each of the `people` also has `gained_to_give` and `lost_to_give`, for what they may give to others.
For a `PATCH`, the answer also says what the change does through
[the role's other settings](#who-may-act-on-a-role-and-who-may-give-it):

- `handed_out` holds the permissions that the roles in `handed_out_by` could not give with this
  role before. Apps ask before they save that.
- `protection` has an entry for each act that changes. `stopped` and `allowed` are the people who
  may no longer do it or now may, as far as their roles in the whole server go, without the owner
  and administrators. `more_people` is true when there are more than the 200 that are listed.

## Channels

| Request | Body | Needs |
| --- | --- | --- |
| `POST /servers/{server}/channels` | `name`, `kind`, `topic`?, `group_id`?, `overrides`?, `follows_group`?, `sound`? | `make_channels` in the group, if there is one. Overrides also need `change_channel_permissions`, and a sound `change_channel_sound` |
| `PATCH /channels/{channel}` | `name`?, `topic`?, `group_id`?, `after`?, `follows_group`?, `emoji`?, `color`?, `sound`?, `slow_mode_seconds`?, `allows_visitors`?, `form_only`? | `manage_channels` for its name, its looks and `form_only`, `change_channel_sound` for `sound`, `manage_messages` for `slow_mode_seconds`, `change_channel_permissions` for `allows_visitors`, `arrange_channels` for its place, also in a new group. `follows_group` is explained below |
| `DELETE /channels/{channel}` | | `delete_channels` |
| `GET /channels/{channel}/people` | | `view_channel` |
| `POST /servers/{server}/groups` | `name`, `parent_id`? | `arrange_channels`, in the outer group if there is one |
| `PATCH` or `DELETE /servers/{server}/groups/{group}` | `name`?, `after`?, `parent_id`?, `follows_parent`? | `arrange_channels`, also in a new outer group. `follows_parent` is explained below |

- `kind` is `text` for messages, or `voice` for calls and screen shares. A channel keeps
  its kind. A new server starts with one of each.
- `sound` says how apps send voices in a voice channel: `{ "mode": "voice", "kbps": 96 }`,
  which is also what a new channel gets. `mode` is `voice` or `music`, and `kbps` is from 32
  to 256, for each person who talks. Always send both. Apps use Opus for both modes, and
  keep to a constant bitrate ([voice settings](voice-settings.md)). A change counts at once,
  also in a call. Text channels have a `sound` that means nothing, and setting it answers
  `400`. So does choosing one for a new temporary channel.
- `allows_visitors` says whether people inside a voice channel can let in someone who
  [knocks](#knocking) and lacks `connect` there. It starts as `false`. Turning it on also takes
  holding `connect` in the channel. A text channel answers `400`, and a temporary one `409`.
  Older servers leave it out, and don't know knocking.
- Only what differs counts. Sending the name that a channel has already takes no permission
  for the name, so an app can send all settings together. A request that changes nothing needs
  any one of these permissions.
- Changing `follows_group` needs `change_channel_permissions` and `manage_channels`. To start
  following, also by moving there, the group needs `manage_channels` as well, because it shows
  who can get in.
- Managing a group takes seeing it, with one exception: someone whose roles leave out
  `view_channel` can still rename and delete groups and add channels, unless the group's
  own overrides keep them out. They cannot see or change its overrides.
- `people` lists the ids of all members who can see the channel, including those who are
  there because they own the server or are an administrator. Everyone who can see the
  channel may ask. Ask again after `access_changed`, `member_joined` or `member_left`.
- `emoji` and `color` are how a channel looks in the list: a single emoji and a color such
  as `#5aa9e6`, or `null` for none. Everyone who sees the channel gets them.
- `after` puts a channel or group right after another one: its id, or `null` for first. For
  a channel, that one is another channel or a [spacer](#spacers) in the same group, or in the group it moves to with the same
  request. The others keep their order, so two people can arrange different channels at
  once. If the other one has gone, or the caller cannot see it, the answer is `400`.
- A new channel or group comes last. So does a channel that moves to another group without
  `after`. When a group is deleted, its channels go after those outside every
  group, or after those of the group that it was in.
- `position` is the place in the list of what the caller sees. It differs between people,
  because the real numbers would tell someone that hidden channels lie in between.
  Channels and spacers are numbered together.

### Backgrounds

What stands behind the messages of a text channel, for everyone who opens it.

| Request | Body | Needs |
| --- | --- | --- |
| `PUT /channels/{channel}/background` | `scene` | `manage_channels` in the channel |
| `PUT /channels/{channel}/background/picture` | The picture itself, not JSON | `manage_channels` in the channel |
| `DELETE /channels/{channel}/background` | | `manage_channels` in the channel. Also succeeds without one |
| `GET /channel-backgrounds/{picture}` | | `view_channel` in its channel |

- In the list of channels, `background` is `null` for none, `{ "scene": "city", "picture": null }`
  for a drawing, or `{ "scene": null, "picture": "<id>" }`. Each `PUT` replaces what was there.
- **`scene`** is one of the app's drawings: `grid`, `rain`, `stars`, `city`, `aurora`, `embers`,
  `waves`, `petals`, `contours` or `peaks`. The server refuses any other word. An app shows the
  person's own backdrop for one it doesn't know.
- **`picture`** is an id. A new picture has a new one, and the old one stops working. It is the same
  kind of picture as [in a theme](#themes): a still PNG with 8 bits each of red, green and blue, not
  interlaced, up to 1600 pixels on each side and 1,000,000 bytes. Send `Content-Length`. An app
  must check one in the same way before it decodes it.
- Each change comes as `channels_changed`, and is in [the log](#the-log). Setting the drawing that is
  there already changes nothing.
- 100 channels of a server can have a picture. Someone who can't see all of them is only held to
  those that they see.
- A voice channel answers `400`.
- **What an app must keep to:** text stays readable, and signs and warnings stay above it. Each person
  can turn backgrounds off. Nobody else is told, and the server doesn't know.

### Groups in groups

A group can lie in another one, one level deep: a group that holds groups cannot lie in one itself.
Such a request answers `400`. Each group has `parent_id`, the group it lies in or `null`, and
`follows_parent`. `groups` lists each group right before the groups in it.

- **Making and moving.** `POST` with `parent_id` makes a group in another one, and `PATCH` with it
  moves one there, or out again with `null`. `after` then names a group in the same place.
- **Permissions.** A group with `follows_parent` uses the overrides of the outer group, and so do
  the channels that follow it. A new one follows. Setting an override in it first copies those of
  the outer group, and it stops following, as a channel does.
- **Moving opens nothing.** A group that moves keeps the permissions it had and stops following. To
  follow the new one, send `parent_id` and `follows_parent: true` together. Changing
  `follows_parent` takes what changing `follows_group` takes for a channel.
- **Deleting** a group takes its channels to the group around it, and an outer group leaves the
  groups in it at the top. All of them keep the permissions they had.
- Whoever is shown a group also gets the one around it, with its name, even without a channel to
  see there.
- The limit of 100 groups in a server counts them all.
- An app from before this shows the groups one below the other, each with its channels.

### Spacers

| Request | Body | Needs |
| --- | --- | --- |
| `POST /servers/{server}/spacers` | `style`, `kind`, `text`?, `align`?, `group_id`?, `after`? | `arrange_channels` |
| `PATCH /servers/{server}/spacers/{spacer}` | The same, all optional | `arrange_channels`, also in a new group |
| `DELETE /servers/{server}/spacers/{spacer}` | | `arrange_channels` |

A spacer is a row in the channel list that nobody can open. It has no permissions of its
own. `POST` and `PATCH` answer with the spacer: `id`, `group_id`, `position`, `kind`,
`style`, `text` and `align`.

- `style` is `gap`, `line` or `heading`. Only a heading has `text`: one line of up to 40
  characters. For the others it is always empty. `align` is `left`, `center` or `right`.
- `kind` says whether it stands among the `text` channels or the `voice` channels.
- **Who sees it.** One in a group is for people who can view the group itself. Someone who
  only sees a channel in the group does not get it, because a heading can say what the
  group is about. Nor does anyone who sees nothing to open in the group and does not
  manage it. One outside every group is for every member of the server, so an app should
  say so before someone writes a heading there or moves one out of a group.
- Changing spacers in a group takes seeing the group as well as `arrange_channels` there.
- `after` works as it does for channels, and may name a channel or a spacer. A new one
  comes last without it.
- Deleting a group deletes its spacers. Outside the group, everyone would see them.
- What is between two spacers may be hidden from someone. An app should then show only one
  of the gaps or lines that end up next to each other.
- A server can have 200. `channels_changed` arrives when one is made, changed or deleted.

### Temporary channels

| Request | Body | Needs |
| --- | --- | --- |
| `POST /servers/{server}/channels` | `name`, `kind`: `voice`, `group_id`, `temporary`: `{ "max_people"? }` | `make_temporary_channels` in the group |
| `PATCH /channels/{channel}/temporary` | `name`?, `max_people`? | Having made it and still holding `make_temporary_channels` there, or `manage_channels` |

A temporary channel is a voice channel that the server deletes once nobody has been in its
call for 5 minutes. That includes a new one that nobody joins. After either server restarts,
the 5 minutes start again.

- Nobody has `make_temporary_channels` at first, apart from the owner and administrators.
  `manage_channels` does not include it.
- The channel always follows its group, and is listed last in it. Giving it overrides,
  `after` or another group answers `409`. If its group is deleted, it keeps the permissions it had.
- Making one gives no permission in it unless the server has a `temporary_role_id`. Then the maker
  holds that role in the new channel. Choosing it takes `manage_server` and being allowed to give
  the role. It is `null` at first, and again once the role is deleted. Channels from before a
  change stay as they are.
- A channel has `temporary` with `made_by` and `max_people`, or `null` for one that stays.
  `made_by` is `null` once that person has deleted their account, and for the channel of a
  [team](#teams). That one also has `split_from`, the channel that it was split from.
- `max_people` is from 1 to 100, and `null` means no limit. A person counts once, however
  many devices they use. When it is full, joining and moving someone in answer `409`, except
  for people with `join_full_channels` there. If two people join at the same moment, the server
  takes one of them out again within a second or two. That app should ask to join once
  more, and gets the `409`. Lowering the limit takes nobody out.
- `channels_changed` arrives when one is made, changed or deleted.
- A server holds up to 50 at once.
- [Asking for players](#asking-for-players) makes one too, for whoever asked and by the same rules.

### Pets

| Request | Body | Needs |
| --- | --- | --- |
| `PUT /channels/{channel}/pet` | `name`, `kind` | `manage_channels` in the channel |
| `DELETE /channels/{channel}/pet` | | `manage_channels` in the channel |

A pet is a small creature in a voice channel that grows with every game night. A voice
channel has none until someone adds one, and text channels and temporary channels can't have
one.

- A channel has `pet` with `name`, `kind` and `game_nights`, or `null`. Everyone who sees the
  channel gets it.
- `name` has up to 30 characters. `kind` says which drawing to use: up to 20 lower-case letters
  or underscores. The server takes any, so an app needs a drawing for a kind it does not know.
- Sending another name keeps the game nights. Another kind answers `409`, because it would be
  another pet. Deleting the pet deletes its game nights, and answers `404` if there is none.
- `game_nights` goes up by one when at least 3 people have been in the call together for 30
  minutes. A break counts for nothing, and one of 5 minutes or more starts the time again, as
  does a restart of the server. The next game night can count 20 hours later, because
  the server doesn't know when a group's day ends.
- Adding one to the [away channel](#away-channel) answers `409`. If a channel with a pet becomes
  the away channel, the pet stays but has no game nights there.
- The server keeps when it last counted one, to count each day once, and never who was there.
  Apps don't get that time, and the log doesn't mention game nights as they are counted.
- How the pet looks and what it does is up to the app, which knows who is in the call.
- `channels_changed` arrives when any of this changes, only for people who can see the channel.

### Permissions in a channel or group

| Request | Body |
| --- | --- |
| `GET /channels/{channel}/overrides` | |
| `PUT /channels/{channel}/overrides/{role}` | `allow`?, `deny`? |
| `PUT /channels/{channel}/overrides/members/{user}` | `allow`?, `deny`? |
| `GET /servers/{server}/groups/{group}/overrides` | |
| `PUT /servers/{server}/groups/{group}/overrides/{role}` | `allow`?, `deny`? |
| `PUT /servers/{server}/groups/{group}/overrides/members/{user}` | `allow`?, `deny`? |
| `POST /channels/{channel}/overrides/copy` | `channel_id` or `group_id`, `people`? |
| `POST /servers/{server}/groups/{group}/overrides/copy` | `channel_id` or `group_id`, `people`? |

These need `change_channel_permissions` in that channel or group. Every `PUT` here also takes
[`knows_parts`](#parts-of-broad-permissions). An override changes what a role
allows there, or what one person may do. Each has a `role_id` or a `user_id`, and the
lists `allow` and `deny`. A permission in neither is left as it was. Two empty lists
remove the override.

The server works through these in order, and a later step beats an earlier one:

1. everything the person's roles allow
2. the override for everyone
3. the overrides for the person's other roles, where an allow beats a deny
4. what the roles that they [hold only here](#roles-in-one-channel-or-group) allow
5. the override for the person
6. what a role of theirs [always](#always-and-never) allows
7. what a role of theirs never allows

Without `view_channel` at the end, nothing in the channel is allowed. After that, a
timeout, the [time before writing](#checks-for-new-members), a [lockdown](#lockdown), a mute, a stopped camera and being taken out of a call can only
take permissions away.

- **Following.** A channel with `follows_group` uses its group's overrides and has none
  of its own. A new channel in a group follows it, unless it is created with
  `overrides` or with `follows_group` set to false. Then it starts with a copy of the
  group's overrides, and the ones sent replace those for the same role or person. Older
  servers left the copy out, but refuse `overrides` with `follows_group: true`, so the
  app sends both.
- **Changing one channel.** Setting an override in a channel that follows its group
  first copies the group's overrides to it, and it stops following. Send
  `follows_group: true` to drop the channel's own overrides and follow again.
- **Moving.** A channel that moves, or whose group is deleted, keeps the permissions it
  had and stops following. To follow the new group, send `group_id` and
  `follows_group: true` together.
- **Copying.** `copy` replaces the overrides for roles with those of another channel or group
  in the same server, all in one step. With `people` set to `true` it does the same with the
  ones for people. For someone who has left the server it can only take one away. Without
  `people`, those for people stay. It needs `change_channel_permissions` in both places. The
  two are not linked afterwards.
- **Rank.** People cannot change an override for themselves, or for a role or person that
  is not below their own highest role. Roles held only in that place count for both. When following a group would change such an
  override, all of it is refused.
- **Leaving.** Someone who leaves loses what they were allowed. What they were denied
  still counts if they come back. Until then they rank like a member without roles.
- **Private channels.** Send `overrides` while creating the channel, so that it is never
  open for a moment: `[{ "role_id": "<everyone>", "deny": ["view_channel"] }]`.
- Up to 100 people can have an override in one channel or group.

When rank or a missing permission stops one of these changes, the error also has the
`role_id` or `user_id` of the override that was in the way.

### Trying a change first

Add `?dry_run=true` to a `PUT` of an override, to `copy`, to `PATCH /channels/{channel}` or to
`PATCH /servers/{server}/groups/{group}`. Nothing is saved, and the answer says what the change would do. A misspelled name in the address
is refused with `400`:

| Field | Meaning |
| --- | --- |
| `channels` | Channels that would change |
| `unchanged_channels` | Channels in the same group, or in a group in it, that have overrides of their own |
| `people` | Each `user_id` affected, with the permissions `gained` and `lost` in those channels |
| `more_people` | True when more than 200 people are affected. Only the first 200 are listed |
| `check` | Stands for this result |

To save exactly what was shown, send the same request with `?expect=<check>` instead. If
it would now do something else, for example because someone joined, the answer is `409`
and nothing is saved.

### Seeing what permissions lead to

| Request | Needs |
| --- | --- |
| `GET /channels/{channel}/access/{user}` | `explain_access` in the channel |
| `GET /servers/{server}/preview?role_id=`, `?role_ids=` or `?user_id=` | `explain_access`, and roles or a person ranked below. With `role_id` also `channel_id=` or `group_id=`, as if it were held only there |

`access` explains what one person may do in a channel. `group_id` is set when the
overrides are a group's, and names that group. It can be the one around the channel's own. Each entry in `permissions` has `permission`, `allowed`,
`role_ids` and `decided_by`:

| `decided_by` | Meaning |
| --- | --- |
| `closed` | Nobody can write in this channel, not even the owner, because what [broke](#something-broke) is over |
| `owner` | They own the server |
| `administrator` | The roles in `role_ids` make them an administrator |
| `cannot_view` | They cannot see the channel, so nothing else is allowed |
| `timeout` | They are timed out |
| `new_here` | They have just joined, and [can only read at first](#checks-for-new-members) |
| `lockdown` | Only moderators can write during the [lockdown](#lockdown) |
| `camera_stop` | A moderator stopped their camera in this channel |
| `mute` | A moderator muted them in this channel. For `whisper`, in any channel of the server |
| `removal` | A moderator took them out of the call in this channel |
| `never` | The roles in `role_ids` say never |
| `always` | The roles in `role_ids` say always |
| `override_for_person` | The override for them |
| `override_for_roles` | The overrides for the roles in `role_ids` |
| `override_for_everyone` | The override for everyone |
| `role_held_here` | The roles in `role_ids`, which they hold only here or in the group, allow it |
| `roles` | The roles in `role_ids` allow it. An empty list means that none does |

`access` also has `limits`, one entry for each [limit](#limits-for-roles): its name in `limit`, the `most`
that their roles allow in the whole server, and the `role_ids` that settle it. Without a limit
`most` is `null`.

Each permission also has `may_give`: whether their roles let them give it to others there. `protected_by`
lists their roles that say [who may act on them](#who-may-act-on-a-role-and-who-may-give-it), each with
`role_id` and `protection`. `hands_out` lists the roles that they may give in the whole server because a role of
theirs is a giver.

`preview` gives the `permissions`, `own_only`, `hands_out` and `limits` that a role or person has in the server, and the `permissions` in each of
the `channels` they can see. `role_ids` takes several roles with commas between them, and answers for someone who
has all of them in the whole server. What everyone may do always counts too.

To see the same before a change is saved, add `see_as=`, with one or more roles like `role_ids`, to a
[trial run](#trying-a-change-first) or to that [of a role](#limits-for-roles). The answer then also has `seen`, with two
such previews: `before` and `after` the change. This takes what the change itself takes, and what `preview` takes.
Without `dry_run=true` it is refused with `400`, and nothing is saved. It does not work for giving someone a role in
one channel or group, because that changes nothing for the role.

All of these leave out channels that the person asking cannot see. Apps say so every
time, because saying it only sometimes would give a hidden channel away.

### Moving in

`POST /servers/{server}/move-in` makes roles, groups, channels and spacers in one step, for a
group that comes from Discord or TeamSpeak. All of it is made, or nothing. `POST /servers`
takes the same as `move_in`, and the new server then starts with it instead of its first
two channels.

The app reads the old server and sends only the result. This server never gets an address,
key or password of the old one.

```json
{
  "from": "discord",
  "everyone": ["view_channel", "connect"],
  "roles": [{ "name": "Raiders", "permissions": ["speak"], "color": "#ffd24d" }],
  "rows": [
    { "channel": { "name": "welcome", "kind": "text", "topic": "Say hi" } },
    { "spacer": { "style": "heading", "kind": "text", "text": "Games" } }
  ],
  "groups": [
    {
      "name": "Raids",
      "overrides": [
        { "to": "everyone", "deny": ["view_channel"] },
        { "to": { "role": 0 }, "allow": ["view_channel"] }
      ],
      "rows": [{ "channel": { "name": "Raid 1", "kind": "voice", "overrides": [] } }]
    }
  ]
}
```

- `from` is `discord`, `teamspeak` or `ready_made`, and only the log uses it. The last is for
  [ready-made servers](ready-made-servers.md). Everything else is optional.
- `everyone` replaces what every member may do. Left out, that stays as it is.
- `roles` has the highest first. They come above "everyone" and below every role that is there.
  Nobody has them yet. `{ "role": 0 }` means the first of them.
- `rows` are channels and spacers in order, outside every group or in one. They come after those
  that are there, and so do the groups. A spacer has the same fields as [elsewhere](#spacers).
- A channel in a group follows it if `overrides` is left out. Otherwise it has exactly those, even
  when there are none, and gets nothing from its group. A voice channel can have a `sound`.
- A group can have `groups` of its own, one level deep. Such a group has the same fields, but follows
  the one around it if its `overrides` are left out.
- An override always says who it is for. The same role twice in one place is refused.
- It takes `manage_roles` for `everyone` and `roles`, `make_channels` for channels,
  `arrange_channels` for groups and spacers, `change_channel_sound` for a sound other than the
  normal one, and `change_channel_permissions` for overrides. These count in the server as a whole.
  Nobody can give a role or allow in a channel what they can't do themselves.
- `administrator` is refused everywhere in it. Someone has to give that by hand.
- Names, topics and colors have the same rules as elsewhere, and the server's largest numbers of
  roles, groups, channels and spacers apply. At most 2,000 overrides and 1 MB fit in one request.

`moves_in` in the [account](#accounts) is always `true`. An older server has no such field, and
would make a new server without any of this, so apps offer it only with the field.
`moves_in_inner_groups` says the same about groups in groups, and `moves_in_ready_made` about `ready_made` in `from`.

The answer to `move-in` has the ids of the new `roles`, in the same order.

## Messages

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/messages?before=&after=&limit=` | | `view_channel` |
| `GET /messages/{message}` | | `view_channel` |
| `GET /messages/{message}/replies?before=&after=&limit=` | | `view_channel` |
| `POST /channels/{channel}/messages` | `body` or `roll`, `nonce`, `thread_root_id`? or [`club_part_id`](#game-clubs)?, `file_ids`?, [`poll`](#polls)?, [`players`](#asking-for-players)?, [`free_times`](#finding-a-time)?, [`game_vote`](#votes-on-a-game-night)?, or only a [`form`](#forms) and `nonce`. Or `body` with [`ask_ai`](#the-hosts-own-ai) | `send_messages`. With files, also `attach_files`, and with a `game_vote`, also `make_events` |
| `PATCH /messages/{message}` | `body` | Being the author |
| `DELETE /messages/{message}` | | Being the author, or `manage_messages` |
| `GET /messages/{message}/reactions` | | `view_channel` |
| `PUT /messages/{message}/reactions` | `emoji` or `custom_id`, `reacted`, `user_id`? | `add_reactions` to add. `remove_reactions` to remove someone else's |
| `GET /channels/{channel}/pins` | | `view_channel` |
| `PUT`, `DELETE /messages/{message}/pin` | | `pin_messages` |
| `GET /channels/{channel}/copy?since=&until=&largest=` | | `save_copies` |
| `POST /channels/{channel}/copy` | `nonce` | `save_copies` |
| `PUT /messages/{message}/wall` | `up`, `file_ids`?, `shows_me`? | See [Photo wall](#photo-wall) |
| `PUT /messages/{message}/vote` | `answers` | `view_channel`, and no timeout or [lockdown](#lockdown) that stops writing |
| `GET /messages/{message}/votes` | | `view_channel` |
| `POST /messages/{message}/poll/end` | | Having made the poll |
| `PUT /messages/{message}/players` | `in`, `spot_id`? | `view_channel`. To be in, also `connect` where people will meet, and no timeout or [lockdown](#lockdown) that stops writing |
| `PUT /messages/{message}/players/spots` | [`spots`](#spots) | Having asked, and `send_messages` |
| `PUT /messages/{message}/players/stand-by` | `on`, `spot_id`? | As for being in |
| `POST /messages/{message}/players/start` | `channel_id`? | Having asked |
| `POST /messages/{message}/players/take-back` | | Having asked |
| `PUT /messages/{message}/game-vote` | `games`, `times` | `view_channel`, and no timeout or [lockdown](#lockdown) that stops writing |
| `GET /messages/{message}/game-vote` | | `view_channel` |
| `POST /messages/{message}/game-vote/end` | | Having made the vote |
| `POST /messages/{message}/game-vote/decide` | `game`?, `time`? | Having made the vote, and `make_events` |
| `POST /messages/{message}/previews` | `url`, `title`, `description`?, `picture`? in base64 | Being the author, and `send_messages` |
| `DELETE /messages/{message}/previews/{preview}` | | Being the author, or `manage_messages` |
| `GET /link-previews/{preview}` | | `view_channel`. Answers with the picture |
| `GET /messages/{message}/free-times` | | `view_channel` |
| `PUT /messages/{message}/free-times` | `days`, `instead_of` | `view_channel`, and no timeout or [lockdown](#lockdown) that stops writing |
| `PUT /channels/{channel}/read` | `seq` | `view_channel` |
| `GET /servers/{server}/threads?before=&limit=` | | Membership |
| `PUT /messages/{message}/follow` | `following` | `view_channel` |
| `PUT /messages/{message}/read` | `seq` | `view_channel` |
| `PUT /messages/{message}/unread` | | `view_channel` |
| `GET /servers/{server}/streams?before=&limit=` | | Membership |
| `POST /channels/{channel}/streams` | `title`?, `nonce`, `tell_followers`?, `is_planned`? | `connect`, `share_screen` and `start_streams` |
| `POST /streams/{stream}/end` | | Being the one who streams. For a video, also `take_out_members` and ranking above that person |
| `POST /channels/{channel}/videos` | `title`?, `nonce`, `youtube_id`, `position_ms`?, `viewers_control`? | `connect`, `share_screen`, `start_streams`, `speak` and `share_sound` |
| `GET /videos/{video}` | | `view_channel` |
| `PUT /videos/{video}/playback` | `revision`, `playing`, `position_ms` | `connect`, and watching it on this device |
| `PUT /videos/{video}/control` | `viewers_control` | Having started it |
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
- **Dice.** Send `roll` such as `2d6+3 climbing` instead of `body` and `file_ids`, and the server
  rolls. The rules for dice are those of [dice in a call](#dice-and-turns). The message then has
  `roll` with `dice`, `what_for`, `rolled` and `total`, and its `body` says the same for older
  apps: `Rolled 2d6+3 climbing: 14 (5, 6)`. It can be deleted, but not edited. Sending it again
  with the same `nonce` does not roll again.
- **Times** are only text to the server. The app writes "2 January 2027, 17:00 UTC" between U+2068 and
  U+2069, and shows that in the time zone of whoever reads it.
- **Mentions** are written `<@user id>`.
- **Emoji of the server** are written `:name:`. A message then has `emoji`, with the `id` that
  each name stood for when it was sent, such as `{ "party": "<id>" }`. So a new or renamed
  emoji never changes an old message. Only the first 50 different ones count, and a message
  without any has no `emoji`. After an edit, a name keeps what it stood for as long as that
  emoji exists. Show the picture outside of code and links, with the name that the emoji has now
  for screen readers. Show `:name:` if the id is not in the list of the [server](#emoji).
- **Threads.** A reply names the message that started the thread. Replies are not
  in the channel's own list, which shows `reply_count`, `last_reply_at` and
  `last_reply_by` instead. To open the thread of a reply that search found, ask for the
  message in its `thread_root_id`.
- **Talks of a game club** are threads that can be closed for a person. Their messages have
  [`talk`](#the-talks).
- **Followed threads.** People follow a thread when someone first replies to their
  message, when they reply, and when a reply mentions them. Editing in a mention counts
  too. They can stop with `follow`, until they reply or are mentioned again. Nobody is
  told about a thread in a channel that they cannot see. The list puts the thread with
  the newest reply first. Each has its `root` message, `last_seq`, `read_seq`, `unread` and
  `mentions`. Page with the last thread's `last_seq` as `before`.
- **Streams.** `POST` says that this device streams in a voice channel from now on, and makes
  the message that the stream's chat hangs from, as a thread. A stream's id is the id of that
  message. `body` is its title, with up to 100 characters or none, `is_stream` is `true`, and
  `stream_ended_at` is empty while it runs. Editing the message changes the title. It makes
  nothing unread and mentions nobody, but replies do, as in every thread. A voice channel
  holds no other messages and files.
  - A device has one stream at a time, so a new one ends the one before. The server ends
    one whose device signed out, or has had no
    [watch group](call-key-messages.md#watching-a-share) in that channel for a minute. Apps
    hear of the end with `message_updated`.
  - The answer to `POST` also has the `server_key` for that watch group.
  - `GET` lists the `running` streams and those that `ended`, the newest first, in the
    channels that the person can see. Page with the `seq` of the last one in `ended`.
  - Deleting the message of a running stream answers `409`.
  - With `tell_followers` set to `true`, the server tells
    [the people who follow](#following-someones-streams) the one who streams. Without it, nobody
    is told. The answer never shows whether anyone was. The choice is not kept.
- **Videos.** See [watching a video together](#watching-a-video-together).
- **Reactions.** `PUT` with `reacted` set to true or false adds or removes the caller's
  own reaction, and answers with the message. Repeating it changes nothing. A message
  lists its `reactions` in the order they were first used, each with `emoji`, `count`,
  `mine` (whether the caller is one of them) and `people`, the first 10 to react with
  their `user_id` and `name`. `GET` gives the same list with everyone in it.
  Only a single standard emoji or one of the server is accepted, and a message holds up to 20
  different ones.
  Taking back a reaction needs only `view_channel`. To remove someone else's, send their
  `user_id` with `reacted` set to false. A reaction arrives live as `message_updated`
  and leaves `edited_at` alone.
  - For an emoji of the server, send its id as `custom_id`. In the answer, `emoji` is then its
    name between colons, and `custom_id` says which one it is. An app that knows only
    `emoji` can show that and send it back.
  - If a message has reactions with two emoji of the same name, because one was removed, the
    second is shown as `:name~2:`.
  - A removed emoji can be taken back, but adding it answers `409`.
- **Pins.** `PUT` pins a message to its channel and `DELETE` takes that back. Both answer with
  the message, and repeating them changes nothing. `pinned` in a message says whether it is
  pinned. `GET` lists the `pins` of a channel, the newest pin first, each with the `message`,
  `pinned_by`, `pinned_by_name` and `pinned_at`. For a deleted account, the first two are as in
  a message. A reply can be pinned too, but nothing in a voice channel, no answer of the AI
  and no line of the server. A channel holds 100 pins, and another one answers `409`. A pin arrives live as `message_updated`, leaves
  `edited_at` alone and makes nothing unread.
- **Quotes.** `quote_id` is set while the message is in the [quote book](#quotes). `quotable` is
  `false` once its author has taken it out of there, and in a
  message that has no words of its own, such as a poll or a vote on a game night, or is in the
  [talk](#the-talks) of a game club.
- **Previews of links.** The app of whoever sends a link looks at the page, and adds what it says
  with `POST`. This server never opens a link.
  [Decision 0029](decisions/0029-the-senders-app-fetches-link-previews.md) has the rules for the app.
  - `url` has to be in the `body` as it is written there, as a whole link. A poll, a question about free times,
    a form or a stream has none.
    `title` has up to 200 characters and `description` up to 300, with the same rules as a display name. `picture` is a PNG of up to 420 by 240 pixels and 320,000 bytes, with 8 bits
    for each of red, green and blue.
  - It works for 5 minutes after the message was sent, for three links in a message, and once for each. After that it
    answers `409`. With `link_previews` turned off in the server, it answers `403`.
  - A message then has `previews`, in the order of the links, each with `id`, `url`, `title`, `description` and
    `picture`, which holds its `width` and `height` or is `null`. A message without any has no `previews`.
  - All of it is untrusted. Name the site from the link in the text, and check the picture before decoding it.
  - An edit removes the previews of links that are gone, and brings none back. Both changes arrive as
    `message_updated` and leave `edited_at` alone.
  - A server keeps the newest 1,000 pictures, and the newest 200 of each person. Older previews go on without theirs.
- **Something broke.** `in_timeline` is there, and `true`, for a message in a
  [timeline](#something-broke). `write_up` is there for one that says how it went.
- **Deleting** erases the text, [form](#forms), files, reactions, pin, quote, previews, [poll](#polls), [question about free times](#finding-a-time), who was in for [a game](#asking-for-players) and [votes on a game night](#votes-on-a-game-night) at once, and what [tasks](#tasks) and [decisions](#decisions) copied from it.
  Its pictures go off the [wall](#photo-wall).
  If the message was [reported](#reports), the report keeps its own copy of the text and files. A deleted message that still has replies
  stays in the list with `deleted` set and an empty `body`. Asking for a deleted message
  by itself gives the same.
- **Reading** is shared by all of a person's devices. `read` never moves backwards, so that a slow
  device can't undo what a faster one has read.
- **Marking as unread** sets how far the person has read back to just before a message. For a reply,
  that is in its thread, which they then follow if they did not. Otherwise it is in the channel. It never
  moves forwards: if the message is unread already, nothing changes. Messages of their own and those from before they
  joined still don't count. Their devices get `channel_read` or `thread_read` with a lower `seq`, or `thread_followed`. An
  app that has the channel open must not send `read` again because of that, only once the person
  has left it and comes back. Phones don't tell of the same messages again.
  A deleted message answers `404`, and the message of a stream `409`.
- **Search** matches whole words, `"exact phrases"` and `-excluded` words, without
  regard to case. It is a `POST` so that searches do not end up in web server logs.
  It also looks at the [words in pictures](#words-in-pictures). The text and each picture are searched
  on their own, so words from two of them don't add up. `found_in_pictures` in the answer has the ids of the files
  whose words match, also when the text matches too.

### Polls

A poll is a message with a question and answers to choose from. Send it like any other message,
with the question as its `body` and a `poll`:

| In `poll` | |
| --- | --- |
| `answers` | 2 to 10 different texts, each on one line with up to 100 characters |
| `several` | Whether one person can choose more than one |
| `minutes` | How long it runs: from 60 to 20160, which is 14 days |

The question has up to 300 characters on one line. It mentions people, is searched and counts
as unread like other text. A poll holds no files and can't be edited, which answers `409`.

- A message with a poll has it in `poll`, and `null` stands there in any other. It has the
  `question`, `several`, `ends_at`, `ended`, `voters` (how many people voted) and the
  `answers`, each with `text`, `votes`, `mine` (whether the caller chose it) and `people`, the
  first 10 to choose it with their `user_id` and `name`. `GET` on `votes` gives the same poll
  with everyone in it.
- **Older apps** only know `body`. In a message with a poll it is the question and the answers as
  text, with a line that says to update. Show `question` instead, and never `body`.
- **Voting.** `answers` holds the places of everything that the caller chooses, counted from 0.
  It replaces what they chose before, so repeating it changes nothing, and an empty list takes
  the vote back. More than one answer `400` unless `several` is set. Whoever may read the
  channel may vote in it. A timeout, and a [lockdown](#lockdown) that stops writing, only let them take a
  vote back.
- **Votes are not secret.** Everyone who can read the message can see who chose what. An app has
  to say so before someone votes.
- **The end.** After `ends_at`, a vote answers `409`. Whoever made the poll can end it early, which
  moves `ends_at`. Nobody is told when the time runs out, so apps look at `ends_at` themselves.
- A vote and an early end arrive live as `message_updated`. They leave `edited_at` alone and make
  nothing unread.

### Asking for players

A message can ask who is up for a game. People say that they are in, and the server opens a voice
channel for them. Send it like any other message, with the game as its `body` and `players`:

| In `players` | |
| --- | --- |
| `places` | How many can play, from 2 to 25 with whoever asks |
| `starts_at` | When, later than now and within 7 days. Left out: now |
| `spots`, `spot` | Who plays what. See [spots](#spots) |
| `channel_id` | A voice channel that exists. Left out: a new [temporary channel](#temporary-channels) in the group of the text channel |

The game has up to 100 characters on one line. It counts as unread and is searched like other text.
Such a message holds no files and no poll, is not in a thread, and can't be edited, which answers
`409`. One person has up to 10 open in a server. Whoever asks needs `view_channel` and `connect` in
the voice channel. For a new one they need both in the group, with `make_temporary_channels`.

A message that asks has this in `players`, and `null` stands there in any other:

```json
{
  "game": "Deep Rock Galactic",
  "places": 4,
  "starts_at": null,
  "ends_at": "2026-12-31T07:00:00Z",
  "state": "open",
  "started_at": null,
  "new_channel": true,
  "needs_channel": false,
  "people": [{ "user_id": "<user id>", "name": "Ann" }],
  "spots": null,
  "standing_by_any": [],
  "mine": false,
  "may_join": true,
  "channel_id": null
}
```

- `starts_at` is `null` for one that is for now. `people` starts with whoever asked, and then has
  the others in the order in which they said so. `mine` is whether the caller is in.
- `state` is `open`, `started`, `ended` or `taken_back`. Only an open one changes. Later requests
  answer `409`, unless they ask for what is already so.
- **Being in.** `PUT` with `in` says it or takes it back. Repeating it changes nothing. The server
  takes one answer after the other, so two people never both get the last place: the second one
  gets a `409` with the code `full`. Whoever asked can't leave, only take it back.
- **Starting.** It starts once it is full and its time has come. Whoever asked can start it before,
  as soon as someone else is in, and can choose another `channel_id` for that. It then has the voice
  channel in `channel_id`.
- **Nobody is put into a call.** People get [a notice](#notices-about-players) with the channel, and
  join it like any other. An app opens no microphone before someone presses the button.
- **A new voice channel** is called like the game, without any mention in it. Everyone who can see the
  group of the text channel sees that name, also those who can't see the text channel. An app should
  say so where people ask from a channel that not everyone sees.
- **The voice channel** is made or used with the permissions that whoever asked has when it starts.
  If that fails, `needs_channel` is `true`: they choose another one, or the server gets it to work
  on a later try. A chosen channel that was deleted works the same way. It is `false` again once
  someone gives their place back.
- **The end.** One that has not started ends 2 hours after its time, at `ends_at`, also if the server
  was off then. An app takes it as ended from then on.
- **Hidden channels.** `channel_id` is `null` for whoever can't see the voice channel. `may_join` is
  whether the caller could join it, or a new one in the group. Without it they can't be in.
- Leaving the server gives the place back, and takes back what the person asked for. A place that
  someone gives back does not close a channel that is already open. Deleting the message leaves the
  voice channel alone.
- Whoever is in and can't see the message any more holds no place: the server takes them out when it
  would be full with them, and with [spots](#spots) when anyone takes one.
- A message that was hidden because of a [report](#reports) and is shown again has only whoever asked
  in it, with its [spots](#spots) and the one that they have. If they left the server meanwhile, an open one counts as taken back.
- **Older apps** only know `body`. In such a message it is the game, the time and the places as
  text, with a line that says to update. Show `game` instead, and never `body`.
- Changes arrive live as `message_updated`. They leave `edited_at` alone and make nothing unread. Two
  do not come that way. After `channels_changed`, a `channel_id` that is gone counts as `null`. After
  `member_left`, that person is in nothing any more, also not in what has started.

### Notices about players

People who are in are told these things, on `/live` as a `players_notice` and on
[the quiet connection](#the-quiet-connection-for-phones):

| `kind` | When | Who is told |
| --- | --- | --- |
| `started` | The voice channel is open. Waits up to 15 minutes for a device, but not longer than the channel is there: a new one that nobody joins goes after 5 | Everyone who is in, also whoever asked |
| `taken_back` | Whoever asked took it back or left the server. Waits up to a day, but goes with the message, and so with the account of whoever asked | The others who are in |
| `time` | Its time has come, and it is not full | Whoever asked, who can start it or wait |
| `needs_channel` | It is full, and there is no voice channel that whoever asked may open | Whoever asked |

Each has `id`, `server_id`, `server_name`, `message_id`, `channel_id` and `channel_name` of the
message, `game`, `places`, `people`, and with `started` also `voice_channel_id` and
`voice_channel_name`, which are `null` in the others.

They work as [notices about events](#notices-about-events) do: all devices with a live connection
get one, or else the first that connects, and an app remembers the `id`. A newer one about the same
message replaces one that was not told yet. The server checks what the person may see when it tells
them, so nobody hears of a voice channel that is hidden from them. A muted channel or server does
not hold them back, because the person asked for them by being in.

### Spots

An ask for players or an event can have spots, such as two healers and a tank, so that everyone
sees who plays what. Without them, both stay as they are above.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/spot-sets` | | Being able to ask for players in some channel |
| `POST /servers/{server}/spot-sets` | `game`, `name`, `spots` | The same |
| `DELETE /spot-sets/{set}` | | The same |

`spots` is a list of up to 10 kinds, each with its own `name` of up to 30 characters and with
`places`, how many people can have it. When it changes, those that stay carry their `id`.

- **In an ask,** `spot` says which one whoever asks takes, counted from 0. The number of players is
  the sum of all `places`, from 2 to 25, so `places` beside `spots` can be left out. An ask that
  was sent without spots gets none later.
- **In an event,** `spots` stands beside the title. There can be up to 100 of each. Leaving it out
  when changing the event keeps the spots, and an empty list removes them.
- An ask and an event then have `spots`, or `null` without any. Each has `id`, `name`, `places`,
  `people` who have it and `standing_by`, both with `user_id` and `name`. `standing_by_any` has those
  who take any of them.
- **Taking one** is saying that one is in, or comes, with a `spot_id`. Whoever has another spot moves,
  and that one is open again. A person has one at most. The server takes one press after the other: if
  someone was faster, the answer is a `409` with the code `spot_full`, and nothing changed.
- Everyone who is in an ask with spots has one. Without a `spot_id`, as from an app that does not know
  spots, someone new gets the first that is open. People come to an event without a spot as well:
  there a `spot_id` of `null` gives the spot back, and leaving it out changes nothing.
- **Changing them** takes no spot from anyone. Fewer `places` than people who have it, or leaving out
  one that someone has, answers `409`.
- **Standing by** is for one `spot_id` that is taken, or without it for any, when all are taken and the
  person has none. Another choice replaces the first, and `on` as `false` ends it. Nobody has to be in
  or to come for it. It ends when they get the spot, say that they are not in, or leave the server, and
  for everyone when an ask starts or ends.
- **When one opens,** everyone who stands by for it is told at once, on `/live` as a `spot_notice` and on
  [the quiet connection](#the-quiet-connection-for-phones) in `spots`. It is held for nobody: the first
  press takes it, and the others go on standing by.
- A notice has `id`, `server_id`, `server_name`, `message_id` or `event_id` with `null` in the other,
  `channel_id` and `channel_name` of the message or the event, `title`, `starts_at` or `null` for now,
  `spot_id`, `spot_name`, and `freed_by` with `user_id` and `name`, or `null` for a new spot.
- Notices wait for the first device, as [those about events](#notices-about-events) do. Nobody is told
  of a spot that is taken again, of something that is over, or in a channel that they can't see.
- **Saved sets** spare people from typing the spots of a game again. Each has `id`, `game`, `name` and
  `spots`. The list has all of the server, sorted by game, and capitals make no difference in it. Saving
  one with the same name for the same game replaces it. There are up to 5 for a game and 500 in a server,
  and another one answers `409`. Everyone who may ask for players can read and delete them, whoever saved
  them. A set goes when the person who saved it last deletes their account.

### Votes on a game night

A message can ask what to play, and when. When the vote ends, the game and the time with the most
votes become an [event](#events). Send it like any other message, without a `body` and with
`game_vote`:

| In `game_vote` | |
| --- | --- |
| `games` | 1 to 10 names, each with up to 100 characters on one line |
| `times` | 1 to 10 moments, within a year. The server cuts off parts of a second |
| `channel_id` | The voice channel of the event, by the [rules for events](#events) |
| `ends_at` | When the vote ends: later than now, within 14 days, and before the first time |

There are at least two games or two times, and none is there twice. Such a message holds nothing
else, is not in a thread, and can't be edited, which answers `409`. It counts as unread, and the
games are searched like other text. Whoever sends it needs `make_events`, because it ends in an
event. One person has up to 10 without a result in a server.

A message with a vote has this in `game_vote`, and `null` stands there in any other:

```json
{
  "games": [
    { "name": "Valheim", "votes": 1, "mine": true, "people": [{ "user_id": "<user id>", "name": "Ann" }] },
    { "name": "Rust", "votes": 1, "mine": false, "people": [{ "user_id": "<user id>", "name": "Bob" }] }
  ],
  "times": [
    { "starts_at": "2027-01-02T19:00:00Z", "votes": 1, "mine": true, "people": [{ "user_id": "<user id>", "name": "Ann" }] }
  ],
  "ends_at": "2027-01-01T17:00:00Z",
  "state": "tie",
  "reason": null,
  "voters": 2,
  "tie": { "games": [0, 1], "times": [0], "until": "2027-01-02T19:00:00Z" },
  "game": null,
  "time": null,
  "channel_id": "<channel id>",
  "event_id": null
}
```

- **Voting** works as in a poll with several choices. `PUT` replaces everything that the person chose,
  by the places in `games` and `times`, and two empty lists take the vote back. During a timeout
  or a [lockdown](#lockdown) that stops writing, only that works. A game or a time that is the only one has won already, and takes no votes.
- `people` names the first 10 for each. `GET` gives the same object with all of them.
- **The end** is at `ends_at`, also if the server was off then. From then on votes answer `409`.
  Whoever made the vote can end it early.

| `state` | |
| --- | --- |
| `open` | People vote |
| `ended` | For a few seconds, until the server has counted |
| `tie` | Whoever made the vote decides, until `until` in `tie` |
| `won` | `game` and `time` are the places of what won, and the event is planned |
| `no_event` | `reason` says why |

| `reason` | |
| --- | --- |
| `no_votes` | Nobody chose a game, or nobody chose a time |
| `too_late` | Nobody decided the tie before the first of its times, or the server was off until after the time that won |
| `cannot_plan` | Whoever made the vote may not plan the event any more or has left, the voice channel is gone, or the server has too many events. This also happens when they have a timeout at the end of the vote. `game` and `time` still say what won, if there was no tie |

- **A tie.** `tie` has the places of those with the most votes. `decide` takes a `game` and a `time`
  from it. One that is alone in its list can be left out. If the event can't be planned at that
  moment, the answer says why and the tie stays.
- **The event** belongs to whoever made the vote, and is planned with the permissions that they
  have at that moment. Nobody is put down as coming because of a vote. Changing the event does not
  change the vote, so show the event's own title and time to whoever can see it. Deleting the
  message leaves the event alone.
- **Hidden channels.** `channel_id` and `event_id` are `null` for whoever can't see the voice
  channel. They can vote, and read what won, but nothing of the event. `channel_id` is where the
  event is now. Both are also `null` once the event is gone, a day after it is over.
- **Older apps** only know `body`. In such a message it is the games, the times in UTC and the
  result as text. Never show it instead of the card.
- When someone deletes their account, their votes go, and apps get a `resync`. A tie that has nothing
  left to decide is then counted again.
- Votes, the result and an event that moves to another channel arrive live as `message_updated`. It
  leaves `edited_at` alone and makes nothing unread. It does not come when the voice channel is
  deleted, which arrives as `channels_changed`, or when the event goes a day after it is over. Take
  a channel or an event that is not in your lists any more as gone.

### Notices about votes on a game night

People are told these things, on `/live` as a `game_vote_notice` and on
[the quiet connection](#the-quiet-connection-for-phones):

| `kind` | When | Who is told |
| --- | --- | --- |
| `won` | The event is planned. Waits up to 7 days for a device, until the event starts or the person comes to it | Everyone who voted and can see the event |
| `tie` | There is a tie. Waits until it is too late to decide | Whoever made the vote |

Whoever ended or decided the vote is not told of what they just did. Each notice has `id`,
`server_id`, `server_name`, `message_id`, `channel_id` and `channel_name` of the message. With `tie`
it has `decide_by`, and with `won` the event as it is now, in `event_id`, `game`, `starts_at`,
`voice_channel_id` and `voice_channel_name`. The others are `null`.

They work as [notices about events](#notices-about-events) do: all devices with a live connection
get one, or else the first that connects, and an app remembers the `id`. The server checks what the
person may see when it tells them. A muted channel or server does not hold them back.

### Forms

A text channel can have up to 3 forms, so that a bug report always says what is needed. A filled
in form is a message.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/forms` | | `view_channel` |
| `POST /channels/{channel}/forms` | `name`, `fields` | `manage_channels` |
| `PUT /forms/{form}` | `version`, `name`, `fields` | `manage_channels` |
| `DELETE /forms/{form}` | | `manage_channels` |

- **A form** has an `id`, a `version` that grows with each change, a `name` with up to 60
  characters, and 1 to 10 `fields` in order. Each field has an `id`, a `kind`, a `name` with up to
  60 characters that no other field of the form has, a `hint` with up to 200, `required`, and
  `choices`. Only `kind` and `name` are needed to make one.

| `kind` | The answer |
| --- | --- |
| `line` | A text with up to 300 characters on one line |
| `lines` | A text with up to 4,000 characters |
| `choice` | One of the 2 to 20 `choices`, each with up to 100 characters |
| `yes_no` | `true` or `false` |
| `file` | The id of a [file](#files) that the person uploaded to this channel |

- **Changing** one sends all of it. A field that stays has its `id` with it, so that an app can
  keep what someone has already typed there. A field without an `id` is new. If the `version` is
  not the newest, the answer is `409` with the code `form_changed`, and nothing changes.
- **In the list of channels**, `forms` has the `id`, `version` and `name` of each, the oldest
  first. `channels_changed` announces every change.
- **Filling in.** Send a message with `nonce` and `form`, and nothing else. `form` has the `id`,
  the `version` that the person saw, and `answers`, each with a `field_id` and a `value`. Leave
  out empty ones. It can't be a reply. If the form was changed or removed since, the answer is
  `409` with the code `form_changed`: load it again, and keep what still fits.
- **Wrong answers** get `400` with the code `form_wrong`. `fields` in the error has a `field_id`
  and a `problem` for each of them: `missing`, `too_long`, `not_a_choice`, or `wrong` for any other.
  Someone without `attach_files` can leave out a file, even a required one. Something has to be
  filled in, and all of it has to fit into the 8,000 characters of a message.
- **The message** has `form` with the `name` of the form and its `answers`, each with `name`,
  `kind` and `value`, as they were at that moment. Later changes don't touch it. A message without
  a form has no `form`. `files` holds the files as always. It can be deleted, but editing it answers
  `409`.
- **Older apps** only know `body`, which says the same as text. Show `form` instead. Only what the
  person typed can mention people, not the names and choices of the form.
- **Only with the form.** With `form_only` set to `true` by `PATCH /channels/{channel}`, every new message
  needs a form, also from the owner. Any other answers `403` with the code `form_only`, and its
  `message` says to update the app. Replies in threads are free, and so are tasks, decisions,
  counters and tournaments, which are not messages. It needs a form in the channel, and the last form can't be
  removed while it is on. Both answer `409`.
- **Not secret.** Everyone who can read the channel reads the answers. An app has to say so, and
  ask for no passwords there.
- [Slow mode](#slow-mode) holds for forms as for any message. One that was refused does not start
  the wait.

### Finding a time

A message can ask when people are free. Each person marks the half hours of up to 14 days, and
everyone sees which of them suit most. Send it like any other message, with what it is for as its
`body` and `free_times`:

```json
{
  "days": [
    { "starts_at": "2027-01-05T17:00:00Z", "half_hours": 12 },
    { "starts_at": "2027-01-06T17:00:00Z", "half_hours": 12 }
  ]
}
```

- `days` has 1 to 14 of them, in any order. **They are moments, not dates.** The app of whoever asks
  works out when 18:00 is on each day, and every other app shows the same moments in its own time
  zone. So a change of the clocks breaks nothing. A day has up to 50 half hours, because the one on
  which the clocks go back has 25 hours. None may be over yet, begin more than 366 days from now,
  or overlap another one. Each starts at a quarter of an hour.
- The `body` has up to 100 characters on one line. It mentions people, is searched and counts as
  unread like other text. Such a message holds no files and no poll, and can't be edited, which
  answers `409`.
- The message then has it in `free_times`, and `null` stands there in any other. It has the `title`,
  `days`, `ends_at`, `answered` (how many people did), `people`, the first 10 of them with their
  `user_id` and `name`, `mine` (whether the caller did), [`event`](#planning-an-event-from-it) and
  `answers_deleted`.
- **Older apps** only know `body`. In such a message it is a text with the title, the first and the
  last moment in UTC, and a line that says to update. Show `title` instead, and never `body`.
- **`GET`** gives the same with `answers` and `version`. Each answer has `user_id`, `name` and `days`: one
  text for each day of the question, with a digit for each half hour. `2` is free, `1` is "if need be" and
  `0` is not free. Who has not answered yet are the `people` of the [channel](#channels) without those here.
- **`PUT`** replaces the caller's whole answer, with `days` in the same form, and answers like `GET`. An empty
  list takes it back. `instead_of` is the `version` that the app started from, or `null` for none. If
  the answer was changed on another device since, nothing is saved and the answer is `409` with the
  code `answer_changed`. The app then asks again, and puts the person's changes into the new one.
  Sending the same answer again changes nothing.
- **Who may.** Whoever may read the channel may answer. A timeout, and a [lockdown](#lockdown) that stops writing, only let them take an answer back.
  After `ends_at` it can still be taken back, and anything else answers `409`.
- **Answers are not secret.** Everyone who can read the message sees who is free when. An app has to say
  so before someone answers.
- **Answers go** a week after `ends_at`. The question stays, with `answers_deleted` set. Nobody is told,
  so apps look at the time themselves. Someone's answer also goes when they leave the server. An app
  that shows the answers takes it out after `member_left`.
- An answer arrives live as `message_updated`. It leaves `edited_at` alone and makes nothing unread. An
  app that shows everyone's answers then asks for them again.

#### Planning an event from it

`POST /servers/{server}/events` with the id of such a message as `from_message` plans an
[event](#events) and ties it to the message.

- **Everyone who marked all of the event's time as free comes to it,** and can say no like anyone else.
  Without an `ends_at`, the half hour in which it starts counts. Someone who can only if need
  be is not put down. Neither is someone who can't see the voice channel or is in a timeout.
- The server works this out by itself, so nobody can put down others who did not say that they are free.
- **`event` in the message** then has the `id` and `starts_at` of the event. Everyone who can read the message
  gets these two, also someone who can't see the event's voice channel. It follows when the event moves,
  and is `null` again once the event is called off or deleted.
- Another event from the same message answers `409` until then. A message that doesn't ask for free times
  in this server answers `400`, and one that the caller can't see `404`.

### Tasks

Each text channel has a short list of tasks. A task often comes from a message.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/tasks` | | `view_channel` |
| `GET /channels/{channel}/tasks/done?before=&limit=` | | `view_channel` |
| `POST /channels/{channel}/tasks` | `title`, `message_id`?, `assigned_to`?, `due`? | `send_messages` |
| `GET /tasks/{task}` | | `view_channel` |
| `PATCH /tasks/{task}` | `version`, `title`?, `assigned_to`?, `due`?, `done`? | `send_messages`. Only `view_channel` to hand your own task back |
| `DELETE /tasks/{task}` | | `manage_messages` |
| `GET /me/tasks` | | |
| `PUT /tasks/{task}/seen` | | Having the task. Does nothing for anyone else |

- A task has `id`, `server_id`, `channel_id`, `version`, `title`, `message_id`,
  `message_deleted`, `made_by`, `made_by_name`, `made_at`, `assigned_to`, `assigned_to_name`,
  `is_new`, `due`, `done_at` and `done_seq`. For a deleted account, `made_by` and
  `made_by_name` are as in a message.
- **Title.** One line of up to 200 characters. The app must treat it as untrusted.
- **Day.** `due` is a day without a time, such as `2026-12-31`. The server does nothing on it.
- **Lists.** The first has the open tasks, the oldest first, in `tasks`. The second has those that
  are done, with the last one first and `has_more`. Page with the `done_seq` of the last one as
  `before`. `GET /me/tasks` has the caller's open tasks in all channels that they can see.
- **Changing.** Send the `version` that the person was looking at. If someone changed the task
  since, the answer is `409` and nothing changes: load the task and ask again. In `assigned_to` and
  `due`, `null` empties the field, and leaving it out keeps it. A done task answers `409` to
  everything but `done` set to `false`.
- **Giving a task.** Only to someone who can see the channel, or the answer is `409`. To hand a task
  back, send `assigned_to` as `null` and nothing else. Leaving the server frees the person's open
  tasks. Load them again after `member_left`.
- **Telling the person.** Whoever is given a task by someone else gets `task_given` on every
  device, and their phone a [notice](#the-quiet-connection-for-phones). `is_new` is `true`, for them alone, until the app sends
  `seen`, the person changes the task, or it is done or given to someone else. Their devices then
  get `task_seen`. An app that was away finds new ones in `GET /me/tasks`. `/live` sends
  `task_given` whatever the person's [settings](#notifications) are, so the app applies them as for a mention.
  Nothing tells them of a task from someone they [blocked](#blocked-people). It is in their lists all the same,
  and whoever gave it isn't told.
- **Deleting the message** takes the link out of its tasks, and sets `message_deleted`. The title
  is emptied if it has words from the message or the name of one of its files: 10 letters in a
  row, or the whole of a shorter message or title. The answers of a poll count as its words too. The server compares them whenever a title is written. The
  app says so when someone makes a task. A title is also emptied when the account of whoever
  wrote it is deleted. Show something in place of an empty title.
- **The talks of a [game club](#game-clubs)** give no tasks: the answer is `409`, because everyone sees a
  task.
- **History.** `GET /tasks/{task}` also has the last 100 changes in `history`, the oldest first. Each
  has `what`, `changed_by`, `changed_by_name`, `person_id`, `person_name` and `changed_at`. `what` is
  `made`, `title`, `due`, `given` (to `person_id`), `freed`, `left` (`person_id` left the server), `done` or
  `reopened`. It never says what a title was.
- **Deleting a task** is for moderators, also when they made it or it is done. It takes the history
  along, and the server's log gets `task_deleted`, without the title. Everyone else ticks a task
  off. Apps hear of it with `task_changed`, and the task then answers `404`.
- **Limits.** A channel holds 200 open tasks, and another one answers `409`. Channels for voice
  have none.

### Decisions

Each text channel keeps a list of what was decided. Every decision is a message that someone marked.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/decisions?before=&limit=` | | `view_channel` |
| `PUT /messages/{message}/decision` | `line`?, `replaces`? | `send_messages` |
| `DELETE /decisions/{decision}` | | Only `view_channel` for whoever marked it, `manage_messages` for others |

- **List.** The newest comes first in `decisions`, with `has_more`. Page with the `seq` of the last
  one as `before`. Each has `id`, `seq`, `line`, `marked_by`, `marked_by_name`, `marked_at`,
  `replaces`, `replaced_by` and the whole `message`, which is `null` once it is deleted. For a
  deleted account, `marked_by` and `marked_by_name` are as in a message.
- **In a message,** `decision` has the `id`, `line`, `marked_by`, `marked_by_name` and
  `replaced_by`. It is left out in every other message.
- **Marking.** `line` is up to 200 characters on one line that say what was decided, or empty.
  The app must treat it as untrusted. It mentions nobody. Replies can be marked too, but
  nothing in a voice channel or in the talk of a [game club](#game-clubs). `PUT` answers with the decision.
- **Changing.** Whoever marked a message can send `PUT` again. It sets both fields, so send the one
  that stays as well. The place in the list stays, and repeating it changes nothing. For anyone else,
  a message that is marked already answers `409`.
- **Replacing.** `replaces` is the id of an older decision of the same channel, which then has this one
  in `replaced_by`. Show it crossed out. One that is newer, already replaced or gone answers
  `409`.
- **Taking off** a decision makes the one that it replaced hold again. If it was replaced itself, the
  newer one now replaces that one. Those of others are in the [server's log](#the-log).
- **Deleting the message** leaves the decision without it. The `line` is emptied if it has words
  from the message, by the same rule as the title of a [task](#tasks). It is also emptied when the
  account of whoever wrote it is deleted. Show something in place of an empty one.
- **Live.** Each change arrives as `decisions_changed`, and as `message_updated` for every message whose
  `decision` is different now. That leaves `edited_at` alone, makes nothing unread and notifies
  nobody.

### For later

Messages that someone wants to answer or read again later. The list is theirs alone: nobody else
can ask for it or is told, also not whoever wrote the message. It works in all
servers that the person is in, and not for [private messages](#private-messages), which apps
keep on the device.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /me/later?before=&limit=` | | |
| `PUT /messages/{message}/later` | | `view_channel` |
| `DELETE /messages/{message}/later` | | |
| `DELETE /me/later/gone` | | |

- **The list** has the `entries`, the last one kept first, and `has_more`. Each has its `number`, `server_id` and the
  `message` as it is now. Page with the `number` of the last one as `before`. `message_ids` has the ids of
  all entries, also of those on other pages, so that an app knows which messages are kept.
- **Keeping** a message again changes nothing, also not its place. Replies can be kept too.
- **Full.** The list holds 200 messages, and another one answers `409`. Nothing is thrown away to make room.
- **Done** is `DELETE`. It answers `204`, also for a message that is not on the list.
- **What leaves by itself:** a message that is deleted, or hidden because of a [report](#reports), and everything in a
  server that the person leaves. What is in a channel that they can't see any more, or in a
  [talk of a game club](#the-talks) that closed again, goes the next time that the list is loaded or full.
  None of it comes back. `gone` in the list says how many left it this way, never which ones. Once the
  person has seen the number, send `DELETE /me/later/gone`, and it starts at 0 again.
- **Closed talks.** What is in a [talk](#the-talks) that is closed for the person can't be kept or marked as unread.
  Both answer `409`, except for their own messages.
- **Live.** Their own devices get `later_changed` when they keep a message or take one off, when one is deleted, when they
  leave a server, and when `gone` starts again. Load the list again then, and also after `resync`, `channels_changed`,
  `access_changed`, `club_marked` and `club_changed`.
- The server stores only the ids of the messages and their order, no words and no times. Of those that are `gone`, it keeps only
  that there was one.

### Something broke

One request opens a text channel and a voice channel for the people who sort something out. The
text channel has a timeline. Once it is over, nobody can write there any more.

| Request | Body | Needs |
| --- | --- | --- |
| `POST /servers/{server}/incidents` | `line`, `role_id`, `in_charge`, `nonce` | `open_incidents` |
| `GET /incidents/{incident}` | | `view_channel` |
| `POST /incidents/{incident}/entries` | `message_id`, or `words` and `at`? | `send_messages` |
| `DELETE /incidents/{incident}/entries/{entry}` | | Having added it, or `manage_messages` |
| `PUT /incidents/{incident}/in-charge` | `instead_of` | `open_incidents` |
| `POST /incidents/{incident}/end` | `write_up_id`? | Being in charge, or `open_incidents` |
| `POST /incidents/{incident}/open-again` | | The same |
| `PUT /incidents/{incident}/seen` | | Nothing. Does nothing for anyone who was not told |

Everything but the first and last also needs `view_channel` in the text channel, or the answer
is `404`. Someone who cannot see it learns nothing about it, not even that something is open.

- An incident has `id`, `channel_id`, `voice_channel_id`, `began_at`, `ended_at`, `in_charge`,
  `in_charge_name` and `is_new`. It is `incident` in its text channel, and the answer to most of
  these requests. `voice_channel_id` is `null` when there is none, or when the caller can't see it.
- **Opening.** `line` says what is wrong, in up to 200 characters. `role_id` is who should know, and
  `in_charge` a member. The server makes both channels or none. It names them after the line, cut to
  60 characters, puts the whole line in the topic, and puts them last, outside every group. An
  app that doesn't know `incident` shows two ordinary channels.
  - Repeating the request with the same `nonce` opens nothing twice and answers `200`.
  - The role, whoever opened it and whoever is in charge can see both channels and join the call, by
    ordinary [overrides](#permissions-in-a-channel-or-group). So can people who see every channel.
    With the role that everyone has, everyone can. Nobody gets any other permission this way.
  - The answer is `409` if five are open that the caller can see, or if the server has no room for
    two more channels, and `503` without calls.
- **Telling people.** Whoever has the role at that moment, and whoever is put in charge, gets
  `incident_opened` on every device, but not whoever opened it. `is_new` stays `true` until any of
  their devices sends `seen`, they take over, or it is over. Their devices then get `incident_seen`.
  `/live` sends this whatever the person's [settings](#notifications) are, so the app applies them
  as for a mention. Someone who [blocked](#blocked-people) the opener is not told of being put in charge.
- **Timeline.** `GET /incidents/{incident}` also has `entries`, in the order in which things happened.
  Each has `id`, `kind`, `at`, `added_by` and `added_by_name`.
  - `opened` (with `person_id` and `person_name`, who was put in charge), `taken_over`, `ended` and
    `opened_again` are from the server, and nobody can take them out.
  - `message` has a `message` of this channel as it is now, at the time when it was sent. It can be in
    the timeline once, and adding it again answers `200`. Once it is deleted, `message` has
    `deleted` set and no text.
  - `words` has a line that someone typed, of up to 200 characters. `at` is when it happened, at most
    7 days before `began_at` and never in the future. Without it, that is now. The words are
    empty once the account of whoever typed them is deleted.
  - It holds 500 entries, and another one answers `409`. Those from the server always fit.
- **In charge.** Send who was in charge as the person saw it in `instead_of`, or `null` for nobody.
  If that changed since, the answer is `409`. When whoever is in charge leaves the server or deletes
  their account, nobody is.
- **Ending** closes the text channel for everyone, the owner too. `send_messages`, `attach_files`,
  `add_reactions` and `pin_messages` are gone from its `permissions`. Whatever would add or change
  something there answers `403` with the code `closed`: tasks, counters, votes and answers about free times
  too. So does allowing the [AI](#the-hosts-own-ai) there or turning it off. [News of games](#news-of-games) and
  [celebrations](#celebrations) wait. Deleting still works, and so does taking back a vote or an answer.
  - The voice channel goes once its call has been empty for 30 seconds. Until then nobody is
    disconnected. It never goes while this is open. If someone deletes it, the rest goes on.
  - `write_up_id` is a message that the caller wrote anywhere in this server, or the answer is `409`.
    Its `write_up` then has `began_at` and `ended_at`, and for readers who can see the text channel also
    `incident_id`, to show the timeline. The server doesn't write or read the text.
- **Opening again** lets people write again, and the timeline goes on. A voice channel that is still there
  stays, and otherwise the server makes a new one, for whoever can see the text channel. If it
  can't, nothing changes. Five open ones are the most here too.
- The voice channel can't be the [away channel](#away-channel) or have [events](#events), as it goes away.
- **Deleting the text channel** deletes the timeline. The voice channel then goes too, once nobody is in it.
  A write-up keeps its two times.

### Counters

Numbers that people in a channel count together, such as deaths or wins. Text channels and voice
channels can both have them.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/counters` | | `view_channel` |
| `POST /channels/{channel}/counters` | `name`, `number`? (0) | `send_messages` |
| `POST /counters/{counter}/count` | `step`: `more`, `less` or `undo` | `send_messages` |
| `PATCH /counters/{counter}` | `name`?, `number`? | `manage_messages` |
| `DELETE /counters/{counter}` | | `manage_messages` |
| `PUT /streams/{stream}/counter` | `counter_id`, `corner`: `top_left`, `top_right`, `bottom_left` or `bottom_right` | Being the person who streams |
| `DELETE /streams/{stream}/counter` | | The same |

```json
{ "id": "<counter id>", "name": "Deaths", "number": 47, "changed_by": "<user id>", "changed_by_name": "Mako", "can_undo": true }
```

- `GET` answers with the `counters` in the order in which they were added. The other requests answer
  with the one counter.
- **Counting** sends a step and never a number, so two people who press at once both count. A
  counter goes from 0 to 999,999, and a step beyond that answers `409`.
- **A name** has 1 to 40 characters in one line. A channel has at most 20 counters, and another one
  answers `409`.
- **Taking back.** `undo` takes back the last change of a counter, if the caller made it: a step, or
  a name or number that they typed in. Then it is as it was before, also in who changed it last. If
  they had just added the counter, it is removed, and the answer is `null`. `can_undo` says whether
  `changed_by` can do that. Otherwise `undo` answers `409`. What this needs is only in the server's
  memory, so a restart ends it.
- `changed_by` and `changed_by_name` are `null` if that person deleted their account.
- **Live.** Everyone who can see the channel gets all its counters after each change, as
  `counters`. That has no number and is not repeated, so load the counters again after a lost
  connection or a `resync`. If one arrives while a request is under way, it is the newer one.
- **On a stream.** Everyone who gets the stream's message sees `stream_counter` in it, with
  `counter_id` and `corner`, and each app draws the number itself. It has to be a counter of the
  stream's own channel. It is left out when there is none, once the counter is removed, and when the
  stream ends. A removed counter sends no `message_updated`, only `counters`. A
  [video](#watching-a-video-together) has none, and answers `409`.

### Saving a copy

Someone with `save_copies` can take a text channel along as pages for any browser. Their app
reads the messages and files as it always does and makes the pages on their device, so the server
only does two things. A voice channel gives a `409`.

`GET /channels/{channel}/copy` says how much it is: `messages`, `pictures` (files whose names end like
pictures), `others`, and `bytes` for those files. With `largest`, files with more bytes are only in
`left_out` and `left_out_bytes`. With `since` and `until`, it counts what was sent from the first
time until just before the second. A thread belongs to the moment when it began. `first_seq` and `last_seq`
are the first and last message outside of threads, or `null`.

`POST /channels/{channel}/copy` tells the channel and [the log](#the-log). The app has to do it before
it saves anything. It answers with a message that has `saved_copy` set to `true`, with a `201`, or with a `200` for a
`nonce` that it knows already. That message goes to everyone who can read the channel, also when its author may not
write there or slow mode is on. Nobody can edit, delete or report it, and deleting
many messages at once leaves it. It goes with the channel, or with the author's account.

This is a promise of the app, not a lock. Whoever can read a channel can copy it by hand or with
a program of their own, and then nobody is told.

### Shared costs

Lists of who paid what for whom in a text channel, such as a game server or pizza. The server adds up
who owes whom. It never touches money, and has no bank details and no links to pay.

**Only the people on a list know that there is one.** Everyone else, also an administrator, the owner
and whoever was only asked, gets the same `404` as for a list that doesn't exist. Nothing about a list
is an event of the server, in its [log](#the-log) or in a search, so no number has a gap. Whoever
runs the server can read it in the database, and the app says so.

| Request | Body | Who |
| --- | --- | --- |
| `GET /channels/{channel}/costs` | | Everyone who sees the channel. Answers with the `lists` that the caller is on or was asked to join |
| `POST /channels/{channel}/costs` | `name`, `currency`, `people`? | `send_messages` |
| `GET /costs/{list}` | | On the list |
| `PATCH /costs/{list}` | `name` | On the list, with `send_messages` |
| `DELETE /costs/{list}` | | Whoever runs the list |
| `PUT /costs/{list}/join` | | Whoever was asked |
| `PUT /costs/{list}/people/{user}` | | On the list, with `send_messages`. Asks someone who sees the channel |
| `DELETE /costs/{list}/people/{user}` | | The person themselves, to say no or leave. Whoever runs the list. For an ask, also whoever asked |
| `POST /costs/{list}/let-go` | | On the list, for the sum between the caller and people who left |
| `GET /costs/{list}/entries` | | On the list. `before` is the id of an entry, `limit` is 1 to 100 |
| `POST /costs/{list}/entries` | See below | On the list, with `send_messages` |
| `PUT /costs/{list}/entries/{entry}` | The same, and `version` | Whoever wrote it or paid, with `send_messages` |
| `DELETE /costs/{list}/entries/{entry}` | | Whoever wrote it or paid |
| `PUT /costs/{list}/entries/{entry}/objection` | `words`? | Whoever paid or has a part. `words` need `send_messages` |
| `DELETE /costs/{list}/entries/{entry}/objection` | | Whoever said so |
| `GET /costs/{list}/payments` | | On the list. `before` and `limit` as above |
| `POST /costs/{list}/payments` | `from`, `to`, `amount`, `nonce`? | One of the two people |
| `PUT /costs/{list}/payments/{payment}/received` | | Whoever got the money |
| `DELETE /costs/{list}/payments/{payment}` | | Whoever got the money. Until they confirmed it, whoever paid too |

Apart from leaving and saying no, everything also needs `view_channel`. Who lost it gets `404`. What needs `send_messages` is
refused in a [lockdown](#lockdown) that leaves writing to moderators and in the closed channel of [something that broke](#something-broke).
The people on a list can still settle it there.

```json
{
  "id": "<list id>", "server_id": "<server id>", "channel_id": "<channel id>",
  "name": "Friday evenings", "currency": "EUR", "run_by": "<Ann's id>",
  "people": [
    { "user_id": "<Ann's id>", "name": "Ann", "joined": true, "balance": 1200, "from_people_who_left": 0 },
    { "user_id": "<Ben's id>", "name": "Ben", "joined": true, "balance": -1200, "from_people_who_left": 0 }
  ],
  "transfers": [{ "from": "<Ben's id>", "to": "<Ann's id>", "amount": 1200 }],
  "waiting": []
}
```

- **Amounts** are whole numbers in the smallest unit of the currency, such as cents, from 1 to
  1,000,000,000. `currency` is three capital letters, and stays.
- **Joining.** Nobody is on a list without their own yes. Until then, `GET /channels/{channel}/costs` shows them
  the list with its `name`, its `currency`, the `people` on it, `asked_by` and `asked_by_name`, and no sums.
  Nobody can write down a cost or a payment for them before. If they [blocked](#blocked-people) whoever asks, they don't hear
  of it, and whoever asks isn't told.
- **Who runs a list** is whoever joined first of those who are on it, so at first whoever started it.
- **`balance`** is what someone gets from the others on the list, or owes them if it is below 0. All of them
  add up to 0. `transfers` are the fewest payments that get everyone even.
- **An entry** has `what`, `amount`, `paid_by`, `shared_by`, `day`, such as `2026-12-31`, and `monthly`?.
  `shared_by` has a `user_id` for each person, and an `amount` for each of them or for nobody. Given amounts have to add up. Otherwise all
  parts are equal, and what is left over goes to whoever paid. If they have no part, the first people each pay one more.
- **Answers** have `id`, `version`, `what`, `amount`, `paid_by`, `written_by`, `day`, `repeats_on`, `was_changed`, `shares` and
  `objections`. `written_by` is `null` once that person is not on the list any more. A change with an old `version` answers `409`.
- **"This is not right".** An entry with an objection doesn't count until everyone who said so took that back, or until someone
  changes the entry, which ends all of them.
- **"Paid back".** A payment counts once `received` is `true`. Whoever got the money can write it down themselves, and then
  it counts at once. Those that nobody confirmed yet are in `waiting`.
- **Each month.** With `monthly`, the server adds the same entry on `repeats_on`, which is the same day of the next month, or
  its last day if it is shorter. Only the newest one repeats. One with an objection waits until that is settled. It stops when someone with a part leaves.
- **`nonce`** is a UUID that the app makes up. Sending the same again then answers with what is there, and adds nothing.
- **When someone goes,** because they leave the list or the server, are taken off or delete their account, what was open
  between them and each other person becomes one sum, `from_people_who_left`. It is more than 0 if that person gets money, and is not in `balance`. Entries
  that they paid and their payments go, and the other entries keep only the others' parts. So nothing says any more who it was.
  `let-go` sets that sum to 0 for the caller, whether they get money or owe it: they may never have agreed to a cost that someone wrote down just before leaving, and have nothing left to object to. Nobody else's sum changes. An entry that didn't count leaves nothing in the sum.
- A list goes with its channel, or when the last person who joined leaves it.
- **Limits.** `name` has 1 to 60 characters, `what` 1 to 100 and `words` at most 200, each in one line. A list has at most 15 people with
  those who were asked, and 2,000 entries and payments. A person is on at most 50 lists of a server. `day` is at most 366 days away.
- **Live.** The people on a list get `costs_changed` after each change. Someone who was taken off, or whose ask was taken back, gets it one last time.
  Someone who was asked gets `cost_list_asked`. Both have only ids, no number, and are not repeated, so load the lists again
  after a lost connection or a `resync`. A new cost notifies nobody.

### Who picks next

Whose turn it is to choose the next game or film. Only voice channels have this list.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/picks` | | `view_channel` |
| `PUT /channels/{channel}/picks/me` | | `send_messages` |
| `DELETE /channels/{channel}/picks/me` | | Nothing |
| `POST /channels/{channel}/picks/me/chosen` | `day`, `choice`? | `send_messages` |
| `PUT /channels/{channel}/picks/me/pass` | | `send_messages`, and being in the channel's call |
| `DELETE /channels/{channel}/picks/me/pass` | | `view_channel` |
| `DELETE /channels/{channel}/picks/{user}` | | `manage_messages` |

```json
{ "people": [{ "user_id": "<user id>", "name": "Mako", "last_turn": "2026-12-30", "choice": "Alien", "passed": false }] }
```

- **The order.** Whoever waited longest comes first. **Next is the first person who is in the call and
  has not passed,** or nobody. The app works that out from the live `presence`, because
  it changes each time someone joins or leaves the call. Someone who is away keeps their place.
- **On the list.** People put only themselves on it, and start at the end. Doing it again changes
  nothing. It has at most 100 people, and another one answers `409`.
- **`chosen`** moves the caller to the end, whether they were next or not, and also when they are not in
  the call. `choice` has up to 100 characters in one line, and replaces the one before, also when it is
  left out. `day` is today where the person lives, such as `2026-12-30`. A day that is today nowhere
  answers `400`.
- **`pass`** lets the others go first, and the caller keeps their place for another evening. It ends when they
  take it back or choose, once the call has been empty for 10 minutes, after 12 hours, or
  with a restart, because it is only in the server's memory.
- **Off the list.** `DELETE …/picks/me` erases everything that the list says about the caller. It
  always answers `204`, also during a timeout and where they can't see the channel any more. Whoever leaves the
  server or deletes their account is gone from the list too. That sends no `picks_changed`, only
  the usual `member_left`.
- `chosen` and `pass` answer `409` for someone who is not on the list.
- **Live.** Everyone who can see the channel gets `picks_changed`. It has no number and is not
  repeated, so load the list again after a lost connection or a `resync`.

### Slow mode

In a channel with slow mode, each person can write once every so many seconds.

- `slow_mode_seconds` of a channel is from 5 to 21,600 (6 hours), or 0 when it is off, as it is
  at first. Change it with `PATCH /channels/{channel}`. That takes `manage_messages` there, and
  managing the channel is not enough. `channels_changed` announces it.
- It holds for messages, replies and files, together for all of a person's devices. In a voice
  channel, it holds for the chats of streams. Editing, reactions and starting a stream are free.
- People with `manage_messages` in the channel are not slowed. `permissions` of the channel says
  whether someone has it.
- `slow_mode_wait` of a channel is how many seconds the caller still has to wait, or 0. After
  that, an app counts by itself: a new message by the caller, also from another device, starts
  the time again.
- A message that comes too early answers `429` with the code `slow_mode`, and `wait_seconds` in
  the error. So does announcing a file, so that nobody uploads one for nothing. Don't send it
  again by yourself, but let the person do it. An app that does not know the code shows `message`.
- Sending the same `nonce` again after a lost answer still answers `200`.
- Deleting the message, or leaving and coming back, does not end the wait.

### Deleting many at once

| Request | Body | Answer |
| --- | --- | --- |
| `GET /servers/{server}/written/{user}` | | `messages` and `files`, for each of `hours` 1, 24 and 168 |
| `POST /servers/{server}/written/{user}/delete` | `id`, `hours` (1 to 168) | See below |
| `POST /channels/{channel}/messages/delete` | `id`, `message_ids` (1 to 100) | See below |

The first two are about what someone wrote in the last hours, also if they have left or are banned.
The third is about a selection from one channel. All of them delete as `DELETE /messages/{message}`
does: an empty record stays.

- Both take `manage_messages`, and count and delete only in the channels where the caller has it.
  Unlike for a single message, the caller also has to rank above the author
  [in that channel](#roles-in-one-channel-or-group). In a selection,
  the caller's own messages may always go.
- `id` is a new UUID that the app chooses. Each request deletes at most 500 messages, so
  that others can write in between. While `has_more` is true, send the same request again, with
  the same `id`. It is also safe to repeat after a lost answer.
- The answer has `messages` and `files`: how many were deleted with this `id` so far.
- `kept`, in the last answer for a person, is how many the caller can see but may not delete.
  Nothing says that there are others in channels that the caller can't see. `kept_ids`, for a
  selection, are those that were not deleted. The post of a running stream
  is always kept, and so are the message that starts [a talk](#the-talks) of a running game club and the lines that tell of [a saved copy](#saving-a-copy) or [where the AI is allowed](#where-it-is-allowed).
- One account can delete 20,000 messages in a day with these, on each server. After that they answer
  `429` with the code `deletion_limit`, and `wait_seconds` in the error.
- Everyone gets one live event for each request and channel, `messages_deleted`.

### The host's own AI

A host can connect a model that runs on a machine of theirs. People then ask it in the channels where
that is allowed. [Asking your own AI](own-ai.md) says what it gets and why.

| Request | Body | Needs |
| --- | --- | --- |
| `PUT /channels/{channel}/ai` | `allowed` | `manage_server`, and seeing the channel. Text channels only |
| `GET /channels/{channel}/ai` | | `view_channel` |
| `POST /channels/{channel}/messages` | `ask_ai`: true, and the rest as always | `send_messages` |
| `POST /messages/{message}/ask` | | Being the author, and `send_messages` |
| `DELETE /messages/{message}/ask` | | Being the author, or `manage_messages` |
| `GET /messages/{answer}/given` | | `view_channel` |
| `POST /channels/{channel}/ai/answers` | `message_ids`, up to 100 | `view_channel` |
| `GET /ai` | | `is_admin` |
| `POST /ai/test` | | `is_admin` |

#### Where it is allowed

- `ai` of a server is `null` without a model. Otherwise it has `is_on`, `words` (what the host calls
  the model, so show that these are the host's words) and `setup_id`, which changes when the model or
  its address does. Show the notice before someone's first question again then.
- `ai` of a channel is `null` where it is not allowed. Otherwise it has `allowed_by`,
  `allowed_by_name`, `since` and `since_seq`. Only messages with a higher `seq` are ever given to the
  model. The first two are `null` if that person deleted their account.
- Allowing it or turning it off writes a [line](#what-the-server-writes) in the channel, and
  `channels_changed` announces it. When the host turns the AI off for the whole machine, or on again,
  each of these channels gets a line too, and `since` starts again.

#### Asking

- Send the message with `ask_ai`. Its text needs `@ai` as a word of its own, or the answer is `400`. So
  is the answer if it is a [roll](#dice-and-turns), a [poll](#polls), a [form](#forms) or a question about
  [free times](#finding-a-time) too.
  Without `ask_ai`, `@ai` is only text, so an older app never asks.
- If the question is refused, the message is not sent either:

  | `code` | Meaning |
  | --- | --- |
  | `ai_off` | The host has no model, or turned it off |
  | `ai_not_here` | It is not allowed in this channel. Asking again: the question is older than that |
  | `ai_waiting` | This person already has a question waiting |
  | `ai_busy` | 20 questions are waiting |
  | `ai_too_many` | This person asked 20 times in an hour. `wait_seconds` says for how long to wait |

- The message then has `ai_question`, which `message_updated` announces after each change:

  | `ai_question` | Meaning |
  | --- | --- |
  | `waiting` | In the line, or being answered |
  | `answered` | The answer is in the thread |
  | `stopped` | The person or a moderator stopped it |
  | `dropped` | Something that it was given was deleted, the person may not write there any more, or the AI was turned off there |
  | `no_answer` | The model could not be reached, failed or took more than 2 minutes |
  | `nothing_said` | It answered without any text to show |
  | `lost` | The server restarted |

- `POST /messages/{message}/ask` asks once more after any of these but `waiting`. The model gets the
  thread up to the question. `DELETE` takes a question out of the line, or drops the answer on its way.
- `GET /channels/{channel}/ai` returns `answers`, which is false if the model failed last time, and
  `questions`: each with `question_id`, `root_id`, `asked_by`, `ahead` (how many are before it on the
  whole machine) and `answering`. Everyone who sees the channel gets each change as
  [`ai_questions`](#live-updates).

#### The answer

- It is a message in the thread of the question with the `kind` `ai_answer`. `author_id` is the nil
  UUID and `body` is "An AI answered. Update Null9 to read it.", for apps that don't know the kind.
- `ai_answer` has the real `text` of up to 4,000 characters, `cut_off` if there was more,
  `question_id`, `asked_by` and `asked_by_name` (`null` and "Deleted account" for someone who
  deleted their account) and `given`, the number of messages that the model got.
- **Draw the frame and the word "AI" from `kind`, never from a name.** Show `text` exactly as it is:
  no links, formatting, emoji of the server, mentions or previews. Nothing in it can be pressed.
- **Nobody can pin it, report it, mark it as a decision or make a task from it:** each answers `409`. It
  has to go together with what it was given, and a copy would stay.
- `changed` is `null`, or has `message_id`, `name` and `at` if a message that the model got was
  edited since. The answer then has older words.
- `GET /messages/{answer}/given` returns `question_id` and `messages`, each with `id` and `seq`,
  oldest first. They are all in the same thread, so whoever sees the answer can load them.
- **Deleting a message deletes every answer that was given it,** and every answer that was given one
  of those. Say so before. `POST /channels/{channel}/ai/answers` returns `count`: how many answers
  would go with these messages.
- The person who asked can delete an answer, and so can people with `manage_messages`. Nobody can edit one.
- Only the person who asked is notified. For everyone else, it does not count as unread. Search does not find it.

#### For the host

`GET /ai` returns `is_on`, `model`, `words`, `address`, `place` (`this_machine`, `tailscale`, `home_network`,
or `null` while the address is not allowed or not found), `others_could_read` (no `https` in a home
network), `last_answer` with `at` and `milliseconds`, `problem` with `kind` and `since`,
`asked_in_a_day`, and how many `channels` in how many `servers` allow it. It never says who asked, or what.
`kind` is `address_not_allowed`, `no_answer`, `wrong_model` or `wrong_key`. All of it can only be
changed [on the machine](self-hosting.md#let-people-ask-your-own-ai).

`POST /ai/test` answers `202` and asks the model a fixed question. `test` in `GET /ai` then has
`is_running`, and in the end `text` or `problem`.

### What the server writes

Some messages come from the server itself. They have a `kind`, which ordinary messages leave out. Nobody
can send, edit or delete one, except that an [answer of the AI](#the-hosts-own-ai), [news of a game](#news-of-games) and a
[celebration](#celebrations) can be deleted. For the rest,
`author_id` is the nil UUID, `author_name` is "Null9" and `body` is the whole sentence with the name
in it, so an app that does not know the `kind` can show it as it is.

| `kind` | When |
| --- | --- |
| `ai_answer` | The AI answered |
| `ai_allowed`, `ai_turned_off` | Someone allowed the AI in the channel, or turned it off there |
| `ai_host_off`, `ai_host_on` | The host turned the AI off for the machine, or on again |
| `game_news` | A game that someone chose for the channel has news |
| `celebration` | People have a [day](#celebrations) that they want celebrated |

### News of games

People can choose a game from Steam for a text channel. The server then posts there when the game gets
an update. It asks Steam itself, and only if the [host turned that on](self-hosting.md#post-news-of-games).

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/game-news` | | Being a member |
| `POST /servers/{server}/game-news` | `app_id`, `name`, `channel_id`, `only_updates` | `manage_server`, and seeing the channel |
| `PATCH /game-news/{id}` | Any of `name`, `channel_id`, `only_updates` | The same, for both channels |
| `DELETE /game-news/{id}` | | The same |

- `GET` returns `is_on`, which is false while the host has it off, and `games`. Each has `id`, `app_id`,
  `name`, `channel_id`, `only_updates` and `works`. **Games in channels that the caller can't see are left out,**
  and `channels_changed` announces a change to the list without saying which game or channel.
- `app_id` is the number of the game at Steam, as in the address of its page in the store. `name` is what
  to call the game, up to 80 characters. The server doesn't check either against Steam.
- With `only_updates`, only what the game's maker tagged as patch notes is posted. **Some makers never use
  the tag,** so without it, everything that they announce is posted, sales too.
- `works` says whether Steam's last answer could be used, and is `null` before the first one. It is also
  false for a number that is no game.
- While the host has it off, `POST` answers `503`. A game that the channel has already answers `409`, and
  so does a 51st game among those that the caller sees.
- Steam is asked about each game at most every 30 minutes. Only what came out after the game was chosen, or
  after `only_updates` changed, is posted, and nothing older than 7 days. Each time, a channel gets at
  most the 3 newest. Nothing is posted twice for one choice.

A post is a message with the `kind` `game_news`. `author_id` is the nil UUID and `author_name` is "Game
news". `body` is "News about a game:" and the address of the game's news at Steam, for apps that don't
know the kind. `game_news` has the rest:

| Field | Meaning |
| --- | --- |
| `app_id`, `name` | The game, as someone chose it |
| `title` | Written by the game's maker. One line of up to 150 characters |
| `link` | An address at `https://store.steampowered.com/` or `https://steamcommunity.com/` |

- **Show `title` exactly as it is:** no links, formatting, emoji of the server, mentions or previews. It
  was written by a stranger.
- **Check `link` again before making it pressable,** as an app may be connected to a server that someone
  changed: `https`, exactly one of these two hosts, and no port or name in front of the host. Otherwise show it as plain text.
- `link` is Steam's own only if it leads straight to news on one of the two hosts. Steam usually answers with
  one that leads through another host first. Then it is the page with all news of the game.
- People can answer in a thread. Those with `manage_messages` can delete it, and nobody can edit or pin it.
  Nobody can report it, mark it as a [decision](#decisions) or make a [task](#tasks) from it, which all answer `409`.
  Search does not find it. It counts as unread like any message, and notifies people who chose "all".
- During a [lockdown](#lockdown) that leaves writing to moderators, `POST` and `PATCH` answer `403` with the code
  `read_only` for everyone else, because the name can be read in the channel. `DELETE` still works. **The posts
  go on,** as no person writes them, and they also go to a channel that [only takes forms](#forms).
- In a channel that is closed because what [broke](#something-broke) is over, the posts wait until it is opened again,
  and `POST` and `PATCH` answer `403` with the code `closed`.

### Celebrations

People can pick days of the year that they want celebrated, each with a few words of their own. On such a
day, the server writes one message in the channel that was chosen for it, about everyone who has a day.

**There is never a year, and no app may ask for one,** nor say what the day could be. [Children's
privacy](childrens-privacy.md#rules-for-every-feature) says why. An app must not call it a birthday.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/celebrations` | | Being a member |
| `POST /servers/{server}/celebrations/days` | `month`, `day`, `words` | Being a member, without a timeout |
| `DELETE /servers/{server}/celebrations/days/{day}` | | It is one's own |
| `PUT /servers/{server}/celebrations/years` | `on` | Being a member |
| `DELETE /messages/{message}/celebration` | | `view_channel` |

- `GET` returns only what the caller has: `days`, each with `id`, `month`, `day` and `words`, and
  `celebrates_years`. **Nobody can see or add someone else's,** not even the owner. `is_on` says whether the server has a
  channel for it. `channel_id` is that channel, or `null` if there is none or the caller can't see it.
- `words` has 1 to 60 characters. They are one line, and mention nobody. Any other field than these three is refused with
  `400`, above all a year. So is a day that doesn't exist. 29 February does.
- Someone can have 5 days in a server. A sixth answers `409`. Adding the same day with the same words again
  answers `200` with the first one.
- `celebrates_years` is off at first. With it, the day someone joined the server counts too, from the first
  whole year on.
- **The channel** is `celebrations_channel_id` in `PATCH /servers/{server}`, or `null` for none, which is how it
  starts. It takes `manage_server`, and has to be a text channel that the person can see. Deleting the channel turns
  this off. `server_updated` announces a change.

The message comes at 9:00 by the [server's clock](self-hosting.md#set-the-clock), once a day
in each server. If the server was off at that time, or the channel is chosen later in the day, it comes as soon as it can on the same
day. Without anything to celebrate, there is none. A day added after the message shows next year. In years
without a 29 February, that day is celebrated on the 28th. People in a timeout are left out, and a message has up to
100 entries.

**A day is only celebrated if the person has `send_messages` in the channel** at that moment, so nobody's words get
into a channel where they may not write or that they can't see. Nobody's words get into one that
[only takes forms](#forms) either. An app should say so where someone adds a day. Years hold no words, so they are
there anyway.

During a [lockdown](#lockdown) that leaves writing to moderators, **the message waits.** It comes once the lockdown is over, if that is on
the same day. Otherwise the days of that day show next year. The same goes for a channel that is closed because
what [broke](#something-broke) is over.

It has the `kind` `celebration`. `author_id` is the nil UUID, and `author_name` is the name of the server. `body` is a
line for apps that don't know the kind, such as "Celebrating today: Vee, "The day I moved to the coast". Orrin,
3 years in Example group." It has a backslash before the signs that could start formatting, a link or an emoji in
what people typed, so that nothing in it can be pressed. `celebration` has `month`, `day` and `people`, a list of entries:

| Field | Meaning |
| --- | --- |
| `user_id`, `name` | Who it is, with the name they have now. Someone can be there several times |
| `words` | The words for the day, or `null` for years. Show them as they are, without links or formatting |
| `years` | How many years they have been a member, or `null` for a day |

- `DELETE /messages/{message}/celebration` takes the caller out of one message. The day stays for next year. It
  answers `204` too if they were not in it.
- Removing a day, turning the years off, leaving the server, being removed from it and deleting the account take it out of earlier
  messages. `message_updated` announces that. When nobody is left, the message is deleted.
- People can react and answer in a thread. Those with `manage_messages` can delete the message, and nobody can
  edit or pin it. Nobody can report it, mark it as a [decision](#decisions) or make a [task](#tasks) from it, which all
  answer `409`, so nothing keeps a copy of someone's words. Search does not find it. It counts as unread like any
  message, but notifies nobody.

## Reports

Every member can report a message, a file or a person. Moderators work through the reports in
one list. The most serious ones go past them, to whoever runs the machine.

| Request | Body or query | Needs |
| --- | --- | --- |
| `POST /servers/{server}/reports` | See below | Membership |
| `GET /servers/{server}/reports/sent` | | Membership |
| `GET /servers/{server}/reports/readers?user_id=` | | Membership |
| `GET /servers/{server}/reports?closed=&before=` | | `handle_reports`, as everything below |
| `PUT` or `DELETE /servers/{server}/reports/{code}/taken` | | |
| `PUT` or `DELETE /servers/{server}/reports/{code}/hidden` | | Also `manage_messages` in the channel |
| `POST /servers/{server}/reports/{code}/pass-on` | `reason` | |
| `POST /servers/{server}/reports/{code}/close` | `outcome`, `note`?, `hidden`? | `manage_messages` too if the message is hidden |
| `POST /servers/{server}/reports/{code}/reopen` | | |

### Sending a report

| Field | What it is |
| --- | --- |
| `message_id`, `file_id` or `user_id` | Exactly one of them. What [the AI](#the-hosts-own-ai) or the server itself wrote answers `409` |
| `reason` | `spam`, `harassment`, `threats`, `private_information`, `intimate_image`, `harm_to_child` or `other` |
| `words`? | What the person adds, up to 1,000 characters in 20 lines. Required for `other`, for something said in a call, and for private messages without an `excerpt` |
| `channel_id`? | With `user_id`: the voice channel where they said something |
| `from_private_messages`? | With `user_id`: whether it is about their private messages |
| `excerpt`? | The texts of the private messages by them that the person chose to show, up to 20 with 16,000 characters together |

- The answer has `code`, `kind`, `channel_id`, `reason`, `created_at`, `state`, and `is_new`, which is
  false if the person already reported this. A code is four letters and digits, drawn at random, so it says nothing about how many reports there are.
- `state` is `sent`, `taken` once a moderator works on it, or `done`. It never says what came of
  it. The list under `sent` has the last 100.
- **The server copies** the text and files of a message at that moment. Editing or deleting it
  afterwards changes nothing in the report. All reports together can keep half of the space for
  files, and those for moderators half of that. There is also a limit for the files of one person.
  Beyond it, a report keeps the name and size of a file, and the file goes with its message.
- **Repeats.** Reporting the same thing again answers `200` with the first report. When several
  people report the same thing, it is one report. After an edit, a message is something new. Each
  file of a message is something of its own.
- **Private messages** are encrypted, so the server can't check an `excerpt`. Apps must say so to
  whoever reads it, and must tell the person beforehand that the reader will know who sent it,
  because only two people have those messages.
- **For `intimate_image` and `harm_to_child`** the server refuses an `excerpt`, so that nothing is
  passed around again. Ask for a description instead.

### Who reads it

- `intimate_image`, `harm_to_child` and every report about the server's owner go only to
  [whoever runs the machine](self-hosting.md#reports-that-only-you-can-read). Nobody in the app
  ever learns that such a report exists. Only the person who sent it sees it, in their own list.
- For the others, see `handle_reports` under
  [Roles and permissions](#roles-and-permissions). The rank that the reported person had then
  counts as well as today's, so leaving opens nothing. If the person becomes the owner, their
  open reports go to whoever runs the machine.
- When a channel is deleted, reports from it stay with the same people if everyone could see the
  channel, except for those whose role never lets them see channels. Otherwise only the owner and
  administrators still see them, as in the log.
- `readers` says beforehand who reads a report about someone, for the other reasons:
  `moderators`, only those `above` that person, or the `host`.
- Moderators never see who reported something, or how many did. A report in the list has the
  `reasons` and `words` of everyone who sent it, without repeats and without names.
- A report that someone may not read answers `404`, as one that doesn't exist.

### Handling a report

The list has the newest first, 50 at a time, as `reports` and `has_more`. For the next ones, pass
the last `code` as `before`. `closed=true` lists the closed ones. `new` counts the open ones that
nobody has taken, and `people` has the names of everyone mentioned, as in [the log](#the-log).

Apart from what was reported, each has `is_there` (whether the message can still be read in its
channel), `is_hidden`, `taken_by`, and after closing `closed_at`, `closed_by`, `outcome` and
`note`. Files can be opened only while the message is there.

- **Taking** one tells the others that someone works on it. Only whoever took it can let it go,
  and for others both requests answer `409`. Nothing else depends on it. Once that person leaves or
  can no longer read the report, it is free again.
- **Hiding** takes the message away from everyone, its author and moderators too. It looks like a
  deleted one. Showing it again brings back the text, files, a
  roll, a form, and a poll, question about free times, [ask for players](#asking-for-players) or [vote on a game night](#votes-on-a-game-night) as it was asked. A tie then ends without an event, because its votes are gone. Reactions, votes, answers, a pin, previews of links and what tasks and decisions took from it stay gone. Its pictures are off the [wall](#photo-wall) then, and those that had to stay off still do. The author can delete
  it for good while it is hidden. If there is no room to keep its files meanwhile, hiding answers
  `409`.
- **Passing on** is for something that turns out to be `intimate_image` or `harm_to_child`. It
  hides the message at once, and the report leaves every moderator's list for good. It takes only
  `handle_reports`, so that such a message goes quickly. Whoever runs the machine sees who did it.
- **Closing** takes an `outcome`: `acted`, `no_rule_broken` or `not_enough`. If the message is
  hidden, `hidden` says whether to `delete` or `show` it, and leaving that out answers `409`.
  The `note` is only for others who can read the report.
- Everyone who reported it hears once that it was looked at, never with an outcome.

A closed report is erased after 90 days, and one that nobody closed after a year. If someone
deletes their account, reports about them lose the name, text, files, words and note. Those for
whoever runs the machine stay whole until their end date.

### Quotes

Each server has a quote book, for things that its members said.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/quotes?before=&before_id=&limit=&only_new=` | | Membership |
| `GET /servers/{server}/quotes/random?except=` | | Membership |
| `PUT /messages/{message}/quote` | | `send_messages` in its channel |
| `POST /servers/{server}/quotes` | `user_id`, `body`, `said_at`? | `send_messages` for the server |
| `GET /servers/{server}/quotes/questions` | | Membership |
| `PUT /quotes/{question}/answer` | `yes` | Being the one who is asked |
| `DELETE /quotes/{quote}` | | Being quoted, having saved it, or `manage_messages`. For a question, having asked it |
| `PUT /servers/{server}/quotes/seen` | | Membership |
| `PUT /servers/{server}/quotes/about-me` | `allowed` | Membership |

- **From a message.** `PUT` saves a message with 1 to 300 characters. The book only points to it,
  so an edit changes the quote. Deleting the message removes it, and so does an edit that makes it
  longer than 300 characters. Only people who can see
  its channel see the quote. Repeating `PUT` gives the same quote. It arrives live as
  `message_updated`, for the change in `quote_id`.
- **Typed.** `POST` takes what someone said out loud, up to 300 characters in up to 10 lines. `user_id`
  must be a member, because nobody else could be asked. `said_at` can't be in the future or before 1900,
  and is now if it is left out. The caller's own words are in the book at once, for all members, and come back as `quote`.
- **Questions.** What someone else said waits for that person's yes. The answer then has a `question_id`
  instead of a `quote`. Only the person asked gets the question, in `questions`, with `id`, `body`, `said_at`,
  `asked_at`, `asked_by`, `username` and `asked_by_name`. A yes puts the quote into the book, with the same id.
  `server_updated` announces a typed quote that came into the book or left it.
  - After a no, the server deletes the words. It never tells whoever asked: taking the question back
    with `DELETE` answers `204` in the same way as before.
  - A question ends after 30 days, when one of the two leaves the server, and when the person turns off being quoted.
  - Nobody can ask the same person more than three times in 24 hours, in all servers together, whatever the
    answers were. The next one answers `409`. One that is taken back within 10 seconds does not count.
  - A question from someone whom the person [blocked](#whispers) never reaches them. Whoever asked gets the same
    answers as always. If someone who is blocked saves a message of theirs, no `quoted` comes for it either.
- **A quote** has `id`, `server_id`, `message_id` and `channel_id` (`null` for a typed one), `user_id`,
  `username` and `user_name` of who said it, `body`, `said_at`, `saved_by`, `saved_by_name`, `saved_at` and
  `is_new`. One from a message also has the `emoji` of the message, if it has any. If whoever saved it deleted their account, `saved_by` is
  `00000000-0000-0000-0000-000000000000`.
- **The list** has `quotes` and `has_more`. What was said last comes first. For the next ones, pass the
  `said_at` and `id` of the last one as `before` and `before_id`. Nothing in it says that there are quotes
  from channels that the caller can't see.
- **A random one** comes as `quote`, which is `null` if there is none. `except` leaves out the one that is
  showing.
- **The person quoted is told** with `quoted` or `quote_question`, 10 seconds after someone else saved
  or typed it, so that a slip can be undone first. For someone who was away, `quotes` in
  `GET /servers/{server}` has the number of `questions`, and as `new` how many quotes from their messages
  they have not seen. In the list those have `is_new`. `seen` clears both, for all their devices.
  With `only_new=true`, the list has nothing else. `any` in the server is `false` while the book has nothing that the person can see.
- **Taking it out.** If the person quoted removes it, that message can't be saved again by anyone, and
  `PUT` answers `409`. If someone else does, it can, and also if they undo within 20 seconds what they
  saved themselves. A typed quote can be typed again, because the
  server keeps nothing of it.
- **Not wanting to be quoted.** With `allowed` set to `false`, others can't save quotes of this person in
  that server, and get `409`. What others typed about them leaves the book, and does not come back with
  `true`. Quotes from their messages stay until someone removes them.
  `quotes.others_may_quote_me` says how it is set. For everyone else, `quotable` in the list of members
  has it, and `member_updated` announces a change.
- **Leaving the server** removes what others typed about the person, because they could no longer take it
  out. Quotes from their messages stay, like the messages, but nobody can save new ones.
- **Hiding a message** because of a [report](#reports) takes its quote out. Shown again, the message can be saved
  again, unless the person quoted had taken it out.
- A [lockdown](#lockdown) that stops writing also stops saving and typing quotes, and saying yes.
  Once [something broken](#something-broke) is over, nobody can save a message of its channel either.
- A server holds 5,000 quotes. Another one answers `409`.

## Files

| Request | Body | Needs |
| --- | --- | --- |
| `POST /channels/{channel}/files` | `name`, `size` in bytes | `send_messages` and `attach_files` |
| `PUT /files/{file}/content` | The file itself, not JSON | Having announced it |
| `GET /files/{file}` | | `view_channel`, or seeing its section or [world](#shared-worlds) on the [game shelf](#game-shelf) |
| `DELETE /files/{file}` | | Having announced it, and not sent it yet |
| `PUT /files/{file}/words` | `words` | Having announced it, and not sent it yet. Never for a private message |
| `GET /files/{file}/words` | | `view_channel` |
| `DELETE /files/{file}/words` | | Having sent it, and `view_channel` |

To share a file:

1. Announce its name and size. The answer holds its `id`. This fails at once when the
   file is too large, or the person or the server has no space left.
2. Upload the contents, which must be exactly that size. If the connection drops,
   upload again from the beginning.
3. Send a message with the id in `file_ids`, up to 10 for each message. `body` may then
   be left out.

- A message lists its `files`, each with `id`, `name` and `size`, and `has_words` if there are
  [words](#words-in-pictures) to ask for. One that was [cleared](#what-takes-up-space) has
  `cleared`: `true`, which is left out otherwise.
- Only the person who uploaded a file can see it before it is sent. Up to 20 can wait
  like that for each person, with 5 uploads at once. Unsent files are removed after a day.
- Deleting a message, channel or server removes its files from the disk, and stops
  downloads that are still running. A [report](#reports) keeps its copy on the disk, but
  nobody can download that.
- A download can ask for part of a file with `Range`, for example to resume.
- The server always sends files as unknown data to be saved, whatever they contain. The
  app may preview a file, but must treat the name and contents as untrusted.

Files in [private messages](#private-messages) work the same, with a few
[differences](direct-message-interface.md#files).

### Words in pictures

The app can read the words in a picture on the person's own device, and give them to the server
before it sends the message. Search then finds the picture. The server never reads a picture itself.

- `PUT` takes plain text with line breaks, up to 8,000 characters for each picture. Cut longer text at a
  word. Empty text takes the words out again. Signs that nobody can see are left out.
- Once the picture is sent, its words can't change, and `PUT` answers `404`. Whoever sent it can still take
  them out with `DELETE`. Then the message arrives again as `message_updated`.
- Without words, or if `PUT` fails, send the picture anyway. A server from before this answers `404`.
- `GET` answers with `words`, for anyone who can see the picture, or `404` if there are none.
- **They are for searching and for screen readers only.** Programs misread, and a changed app can send
  other words. So show the picture with them, and show them as plain text without links. They mention
  and notify nobody, are not in the message or what arrives live, and never go to the host's [own AI](own-ai.md).
- File names and paths are found whole and in parts: `services` finds `/registry/services`.
- They go with the picture. In a private message they belong inside the sealed message, so the server
  refuses them there.

### Files and links of a channel

| Request | Body | Needs |
| --- | --- | --- |
| `POST /channels/{channel}/shared` | `kind`?, `author_id`?, `name`?, `before`?, `limit`? | `view_channel` |
| `GET /channels/{channel}/shared/people` | | `view_channel` |

- The first lists the messages that carry a file or a link, the newest first, replies in threads
  included. Each of the `entries` has the whole `message`, the `file_ids` of the files in it that pass the
  filter, and `links`, which says whether to look for links in its text.
- Pages hold 50 messages, or up to 100 with `limit`. Ask for the next one with `next` as
  `before`, until `next` is empty. A page can hold fewer messages before that.
- `kind` is one of these. Only the name of a file decides, so the app still has to check what is in it.
  - `pictures`: names that end in `.jpg`, `.jpeg`, `.png`, `.gif` or `.webp`.
  - `voice_messages`: names like `voice-message-1m05s.ogg`.
  - `files`: all other files.
  - `links`
- `name` is a part of the name of a file, or of the text of a message with a link, without regard to case.
  It is a `POST` so that names do not end up in web server logs.
- **Links.** The server only looks for `http://` and `https://`. The app finds the links with the same rules as
  when it shows the message, and leaves out a message where these stand in code, or where no link fits
  `name`. The server never opens a link.
- The second lists the `people` whose files and links are still there, also those who have left, by name.
  Each has `user_id`, `username` and `name`.
- What is in a [talk](#the-talks) of a game club that is closed for the caller is left out of both, except their own.
- Nothing extra is stored. A deleted message is gone from the list, and `message_created` and
  `message_updated` tell an open list what to change. When someone can no longer see the channel,
  the answer is `404`.

### What takes up space

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/space` | | `manage_messages` in a channel |
| `POST /servers/{server}/space/files` | `larger_than` in bytes, `older_than` in days, `channel_id`? | The same |
| `POST /servers/{server}/space/clearings` | `file_ids`, `pinned_file_ids`? | The same |
| `DELETE /servers/{server}/space/clearings/{clearing}` | | The same |
| `GET /space` | | `is_admin` |
| `POST /space/free` | `up_to` | `is_admin` |

Everything under `/servers` is only about files in channels where the caller has `manage_messages`. Without
such a channel the answer is `403`.

- The first has the sum of all `files` and their `size`, and the same for each of the `channels`, `people` and
  `kinds`, the largest first. The kinds are `pictures`, `voice_messages` and `files`, as in the
  [list of a channel](#files-and-links-of-a-channel). `cleared` lists what can still come back: `id`, `cleared_by`,
  `cleared_by_name`, `cleared_at`, `until`, `files` and `size`.
- The second lists `files` to clear, the largest first: `id`, `name`, `size`, `channel_id`, `message_id`, `author_id`,
  `author_name`, `sent_at` and `pinned`. It has up to 500, and `has_more` says whether that was all. `older_than`
  is at most 36,500.
- **Rank counts,** as for [deleting many at once](#deleting-many-at-once): only the caller's own files, and those of
  people whom they rank above [in that channel](#roles-in-one-channel-or-group), are on the list and can be cleared. The
  sums in the first have them all.
- **Files in a talk of a [game club](#game-clubs)** that is closed for the caller are in none of these, neither as a name nor in a sum,
  and can't be cleared.
- **Clearing** takes the ids of up to 500 files, so that nothing goes that was not on the list. A file whose message is
  pinned stays, unless `pinned_file_ids` has it too. Pictures on the [photo wall](#photo-wall) are not
  on the list and always stay, until someone takes them off. Files that were deleted or cleared meanwhile are left
  out. The answer has the `id` of the clearing, and how many `files` and how much `size` went. If that
  is none, `id` is `null`.
- **One account can clear 5,000 files in a day,** on each server. A request that would go over that clears nothing and answers
  `429` with the code `clearing_limit`. Bringing files back does not make room for more.
- **The message stays,** and apps get a `message_updated` for it. Loading a cleared file answers `410` with "This
  file was cleared to save space.", which an older app shows with the file.
- **For 7 days** a cleared file still takes up space, and `DELETE` on the clearing brings its files back. After that,
  the answer is `410`. The server looks every hour for files whose time is over, and then takes them off
  the disk.
- **Undoing follows rank too.** `cleared` only has the caller's own clearings, and those of people who rank below them in the
  server. For any other, `DELETE` answers `410`. Each is one sum, never split by channel.
- **For the host,** `GET /space` has the `size` of everything on the disk, the `most` that it may be, and `files` and `size` for
  each of the `servers`, for `private` messages with their locked backups, and for what is `cleared`. It has no names of files,
  channels or people. `size` can be more than the rest together, because files that a [report](#reports) keeps only count
  there. `POST /space/free` ends the 7 days early on every server, for all that was cleared up to
  the `up_to` of `cleared`.
- A file that a report keeps stays with that report. Nothing here tells moderators that there is one.

### Photo wall

People can put pictures from the channels on the wall of their server. `has_wall` in the server's
details is `true` on servers that have one, and missing on older ones.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/wall?before=&limit=` | | Membership |
| `GET /servers/{server}/wall/first?from=&until=` | | Membership |
| `PUT /messages/{message}/wall` | `up`, `file_ids`?, `shows_me`? | `send_messages` to put up. See below for taking off |
| `GET /me/wall` | | |
| `PUT /me/wall/seen` | `file_ids` | |

- **The wall** is a list of `messages` with a picture on it, the newest first. Page with the
  `seq` of the last one as `before`. Everyone gets only those from channels that they can see,
  and nothing says that there are others. The app puts them into months.
- **`first`** answers with the first `message` on the wall that was sent from `from` and before
  `until`, or `null`. Apps ask for this day a year ago, as it was in the reader's time zone.
- **What counts as a picture** goes by the name of the file, because the server never looks into
  one: `png`, `jpg`, `jpeg`, `gif` and `webp`, and `mp4`, `m4v`, `webm`, `mov`, `mkv` and `avi` for
  clips.
- **Putting up** takes all pictures of the message, or those in `file_ids`. The answer is the
  message. Repeating it changes nothing.
- **In a message,** `wall` has an entry for each file that is on the wall, with its `file_id`,
  `put_by`, `put_by_name` and `put_at`. For a deleted account the first two are as for the author of
  a message. An entry with `stays_off` set to `true` is not on the wall, and only the person who
  posted it can put it there. With `for_good` set to `true`, not even they can. Its other fields
  are `null`. A change arrives live as `message_updated`, leaves `edited_at` alone and makes
  nothing unread.
- **Taking off** is for the person who posted the picture, whoever put it up, and `manage_messages`.
  Everyone else who can see it can send `shows_me`, because they may be in it. Nobody has to
  prove it. The server never tells who it was, and forgets it after 15 seconds.
- **Staying off.** What the person who posted it took off, only they can put back. What someone took
  off with `shows_me`, nobody can put back, apart from that person themselves for 15 seconds. Then
  it is as it was before, and the other pictures of the message stay as they are. Otherwise the
  answer is `409`, or only the other pictures of the message go up.
- **`shows_me` works for 20 pictures, then 20 a day.** After that the answer is `429`.
- **Telling the person who posted it.** `GET /me/wall` lists their `pictures` that someone else put
  up, each with `server_id`, `channel_id`, `message_id`, `file`, `put_by`, `put_by_name` and
  `put_at`. It starts 10 seconds after, so that a mistake can be undone. Then `wall_news` arrives
  live. `PUT /me/wall/seen` removes pictures from the list, and they never return to it.
- The quiet connection for phones does not tell about this yet.

## Tournaments

A bracket or a table in a channel, for 2 to 32 people or teams. Whoever can see the channel can
see it. The server works out who meets whom, and stores only the entrants and the results.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/tournaments` | | Membership |
| `GET /channels/{channel}/tournaments` | | `view_channel` |
| `POST /channels/{channel}/tournaments` | `title`, `kind`, `entrants` | `send_messages` |
| `GET /tournaments/{tournament}` | | `view_channel` |
| `PATCH /tournaments/{tournament}` | `players_report` | Running it, and `send_messages` |
| `PUT /tournaments/{tournament}/matches/{number}` | `version`, `result` | Running it, or playing in the match if `players_report` is `true`. Also `send_messages` |
| `DELETE /tournaments/{tournament}/me` | | `view_channel` |
| `DELETE /tournaments/{tournament}` | | Running it |

- **Whoever made it runs it,** and so does anyone with `manage_messages` in the channel.
- `kind` is `knockout`, where the loser is out, or `everyone`, where everyone plays everyone.
- **Entrants** each have a `name`, `user_ids`, or both. One person needs no name, and is shown with
  their own. A name has up to 40 characters. Teams have up to 20 people. A name without people is
  a guest without an account. Everyone has to be able to see the channel, and can be in it only
  once.
- **The order of `entrants`** counts in a knockout. If their number is not 2, 4, 8, 16 or 32, the
  first ones skip the first round. The first two can only meet in the final. An app that wants a
  draw by chance shuffles them first.
- **The lists** are of one channel, or of every channel that the person can see. They hold up to 50:
  first those that still go on, then the finished ones, each with the newest first. An entry says how many
  `entrants` and `matches` there are, how many were `played`, and whether it `is_over`. `winners` has
  the entrants who won, once it is over. In a table that is who has the most wins, then the most draws, and
  several can share it. `own_next` is the match that the person can play now, with its `number`
  and the `opponent`, or `null`.
  Every other answer with a body has the whole tournament, with its `entrants` and `matches`:

```json
{
  "number": 1, "round": 1, "place": 0, "version": 1, "is_next": true,
  "sides": [{ "entrant": 0, "winner_of": null }, { "entrant": 2, "winner_of": 0 }],
  "result": { "winner": 2, "scores": [1, 3] }
}
```

- Everything counts from 0. `number` is the match's place in the list, and `entrant` one in
  `entrants`. `round` and `place` say where to draw it. The winner at a place goes on to half that
  place, rounded down, in the next round. A round leaves out the places of those who skip it.
- `winner_of` is the match that decides who plays here. Until then, `entrant` is `null`.
- `is_next` means that the match can be played now: both sides are known, and neither has an
  earlier one left. Results can also be entered in another order.
- **`result`** has the `winner`, one of the two entrants, or `null` for a draw. A knockout has no
  draws. `scores` holds two numbers from 0 to 1,000,000 in the order of the sides, or `null`. The
  server does not compare them with the winner, because in some games the lower one wins.
- **Correcting.** Another `result` replaces the old one, and `null` takes it back. In a knockout that
  answers `409` once the next match has a result. In a table no match hangs on another, so it
  always works. Players can only enter a result where there is none.
- **`version`** is the one that the person saw. If the result or the players have changed since, the
  answer is `409`: load the tournament and ask again. Of two different results at the same moment, only the
  first counts. Sending the same result again changes nothing and answers `200`.
- **Taking oneself out** leaves the matches and results as they are. The entrant stays, without the
  person. Leaving the server does the same, so also load tournaments again after `member_left`.
  Without a `name` and `user_ids`, show an entrant as someone who left.
- A channel holds up to 50 tournaments. Creating one, changing it and entering results
  count as [messages](#limits).
- **Live,** everyone who can see the channel gets `tournament_changed`, and the players of a match that
  can now be played get `match_ready`, unless they [blocked](#blocked-people) whoever made that happen. Phones with only the quiet connection hear of neither.
- `has_tournaments` in the server's details is missing on servers that don't know them.

## Game clubs

A group finishes a game together, each in their own time. A club belongs to a text channel, and
whoever can see that channel can see and join it. Each part of the game has a talk, which stays
closed for a person until they have finished that part.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/clubs` | | Membership |
| `POST /channels/{channel}/clubs` | `title`, `parts` | `make_events` in the server, and `send_messages` |
| `GET /clubs/{club}` | | `view_channel` |
| `PUT /clubs/{club}` | `version`, `title`, `parts` | Having started it, or `manage_messages`. No timeout |
| `DELETE /clubs/{club}` | | The same. Ends it |
| `PUT /clubs/{club}/me` | `shares` | `view_channel`. To join, also no timeout |
| `DELETE /clubs/{club}/me` | | Nothing |
| `PUT /club-parts/{part}/finished` | `finished` | Playing along |
| `PUT /messages/{message}/talk` | `open` | `view_channel` |

- **The list** has the clubs that go on, in every channel that the person can see, each with `id`,
  `channel_id`, `title` and how many `people` play along.
- **A club** has `id`, `server_id`, `channel_id`, `version`, `title`, `started_by`, `started_at`,
  `may_change`, `people`, `steps`, `me` and `parts`. Every other answer with a body has it too.
  `started_by` is `null` once that person deleted their account.
- **`parts`** is a list of 1 to 30 in order, each with a `name` of up to 60 characters, which can be
  empty. The title has up to 100. Everyone in the channel can read both from the start, so the app
  should say that. They are empty once the account of whoever wrote them is deleted.
- **Each part** has `finished` and `opened`, which are about the caller alone, `finished_by` and `talk`.
- **Changing** needs the `version` that the person was looking at. An old one answers `409`. Send all
  parts, those that stay with their `id`. A part that is missing is taken out.
- A channel holds 10 clubs that go on.
- `has_clubs` in the server's details is missing on servers that don't know them.

### How far someone is

- **Joining** with `PUT`, and `shares` left out, shares nothing. The same request changes the choice. Whoever
  starts a club is in it, and shares nothing at first.
- **`finished_by`** has only people who share. The server never sends others which parts someone who
  doesn't share has finished, or that they don't share. Others get an event about it only if it moves the bar.
- **`steps`** says how far everyone is together, from 0 to 10, always rounded down.
- **People who don't share count in it as someone,** but only if there are at least two of them, in a
  club of at least 4 people. Otherwise it leaves them out. `counts` in `me` tells the
  person which it is.
- **The bar can tell how far those people are together.** It names nobody. But whoever compares it with
  `finished_by` can work out how much the others have finished, and `club_changed` tells when a step was
  reached. In a small club that can be exact, and it can show that all of them are through. With exactly two such
  people, each can work out the other's part of it. The app has to say this before someone joins, and where they choose
  whether to share.
- **Leaving** with `DELETE` deletes what the server knows about how far the person is. It
  answers `204` whether or not there is such a club, also for someone who can't see the channel any more. Leaving the server or
  deleting the account does the same, so load clubs again after `member_left`.
- **Ending** a club deletes it for everyone. Taking a part out deletes it for that part.
- **Nothing reminds anyone.** The server keeps no time at which someone finished a part.

### The talks

- **A talk is a [thread](#messages).** To write the first message, send `club_part_id` instead of
  `thread_root_id`. The server then makes the message that starts the thread. It comes from no person:
  its `author_id` is the nil id and its `author_name` is "Game club". It makes nothing unread, and arrives live as
  `message_updated`, so that no app announces it. `talk` in
  a part then has its `root_id`. `club_part_id` works for later messages too.
- **Every message of a talk** has `talk`, with `club_id`, `club_title`, `part_id`, `closed` and
  `mentions_you`.
- **It holds what a thread can hold.** Forms, asking for players and votes on a game night stay outside, and answer
  `400`. In a channel that takes only forms, people can still write in a talk.
- **A closed one is empty.** The server takes out the text, files, emoji, dice, reactions, poll, question about
  free times, [previews of links](#messages) and whatever a message says about [the AI](#the-hosts-own-ai). The picture of a
  preview answers `404`. `body`
  says that the talk is closed, so older apps show that. `part_id` is `null`. This holds wherever the message shows: in the
  history, live, in search, pins and the list of threads. Who wrote it and when stays.
- **Search still finds it,** but `found_in_pictures` leaves its pictures out. So someone who searches for a word
  learns that it is in some closed talk.
- **No task and no decision** can be made from a talk, because everyone sees those. They answer `409`. So does putting its
  pictures on the [wall](#photo-wall).
- **Asking [the AI](#the-hosts-own-ai)** in a closed talk answers `409`, because the answer is made from the talk. A question is
  dropped if the talk is closed for the person by the time of the answer.
- **The [list of files and links](#files-and-links-of-a-channel)** leaves out what is in a closed talk, and who shared
  only there. Otherwise looking for a part of a file's name would tell what is in it.
- **No [quote](#quotes)** comes from a talk, because everyone sees those: `quotable` is `false`, and trying answers `409`.
- **[A saved copy](#saving-a-copy)** has no talks. The size leaves them out, and so does the app.
- **Keeping a message [for later](#for-later)** and marking it as unread take an open talk, and answer `409` otherwise. A talk that
  closes again takes its messages off that list.
- **Reporting** a message takes an open talk, and answers `409` otherwise. Whoever handles the report reads the
  message, also if the talk is closed for them. The message that starts a talk can't be reported.
- **It is open** for whoever finished the part, or opened it anyway. Everyone can read their own messages.
- **Opening anyway** is `PUT /messages/{message}/talk` with the `root_id` and `open` set to `true`. It works
  without playing along. Nobody else learns of it. `false` closes the talk again, unless the part is finished.
- **It hides no secrets.** Anyone who can see the channel can open every talk. It only keeps people from
  reading something by accident.
- **While it is closed,** `replies` and `unread` in the `talk` of a part are `null`. The numbers are no secret: `reply_count`
  of the message and the list of threads still have them.
- **After the end,** or once the part is taken out, its talk stays as a thread. It is closed for everyone
  until they open it, and people can go on writing there.
- **Deleting the message that starts a talk** answers `409` while the part is in the club, and
  [deleting many at once](#deleting-many-at-once) keeps it. Later a
  moderator can do it, which also erases the name of the part. The title of a club that ended goes with the
  last of these messages. Once every message of its talks is deleted, nothing is left of the club.

### News about clubs

- **Everyone who can see the channel** gets `club_changed` when a club starts, changes or ends, when a talk
  gets its first message, and when something changes that they can see about its people.
- **The person's own devices** get `club_marked` when they join, leave, share, finish a part, or open or
  close a talk. Load the club again then, and the messages of its talks that are on the screen.
- **Phones** get a [notice](#the-quiet-connection-for-phones) with `closed_in` for a message in a closed talk.

## Private messages

Between two people or in a group, and never readable for the server.
[direct-messages.md](direct-messages.md) explains how, and
[direct-message-interface.md](direct-message-interface.md) has every request, answer, error and
limit.

- Everything is under `/me/direct`, `/me/key-packages` and `/conversations`, apart from files.
- An app that never sends key packages, such as one of 0.4, gets none of it: no live message, no notice,
  and nobody can write to it.
- It needs `NULL9_CALL_SIGNING_KEY`, like calls. Without it, the answer is `503`.
- [Calls from a conversation](direct-message-interface.md#calls) are built here, and not in the app.

### Blocked people

| Request | Answer |
| --- | --- |
| `GET /me/blocks` | `blocked`, a list of user ids |
| `PUT` or `DELETE /me/blocks/{user}` | `204` |

- There is one list, for private messages, [pokes](#pokes), [badges](#badges), [tasks](#tasks), [quotes](#quotes), [tournaments](#tournaments) and [whispers](#whispers) alike. It holds for every
  server and every device of the person, and nobody is told that they are on it.
- `PUT` answers `204` for an id that is not in use too, and stores nothing. Another answer would tell
  someone who can't write to a person whether that account is still there.

## Whiteboards

A voice channel can have one open whiteboard, and up to 50 that were kept. **Whoever runs the
server can read them,** so an app says that the whole time a board is open, and never calls one
encrypted.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/boards` | | `view_channel` |
| `POST /channels/{channel}/boards` | `name`, and `grid` for a pattern of squares | Being allowed to draw |
| `GET /boards/{board}` | | `view_channel` |
| `PATCH /boards/{board}` | `name`, `grid`, `kept` | Managing the board. For `kept` alone, being allowed to draw |
| `PUT /boards/{board}/background` | `file_id` | Managing the board |
| `DELETE /boards/{board}/background` | | The same |
| `POST /boards/{board}/open` | | Being allowed to draw |
| `POST /boards/{board}/close` | | Managing the board |
| `DELETE /boards/{board}` | | The same |

- **Being allowed to draw** takes `send_messages` and `connect` in the channel. Being in the call is
  not checked. **Managing the board** is for whoever opened it first, while they may draw, and for
  people with `manage_messages`.
- A board has `id`, `channel_id`, `name`, `opened_by`, `grid`, `kept`, `is_open`, `background` and
  `created_at`. The list has the open one first, and then the newest first. `GET /boards/{board}`
  returns the `board` and all its `shapes`, for showing one that is closed.
- `POST` answers `409` while another board is open in the channel. `presence` has the open one of
  each channel in `boards`.
- **A board that nobody keeps is deleted when it closes.** `kept` can only be set to `true`. A kept
  one can be opened again, and still belongs to whoever opened it first.
- **A board closes 10 minutes after the last person left the call,** or later if one of the servers
  was restarted meanwhile.
- **The picture under it** is a [file](#files) of up to 10 MB: a PNG, JPEG or WebP. Announce and
  upload it in the board's channel, which takes files only while a board is open, and then name it
  as `file_id`. The server looks only at how the file starts, so an app removes where the picture was
  taken before it uploads it, and treats one that it downloads as untrusted. `background` is the
  id of the file.
- A board is deleted with its channel, and its picture with the board.

### Drawing together

Open a WebSocket at `/boards/{board}/live`, with the same sign-in as `/live`. It answers `409` for a
board that is closed. One person can have 20 of these. The server sends the whole board first, and then
every change:

| `type` | Carries | What the app does |
| --- | --- | --- |
| `reset` | `board` | Forget all shapes. They follow. This can come again at any time |
| `shapes` | `shapes` | Put these on top, in this order |
| `ready` | | That was all. Send every change again that has no answer yet |
| `details` | `board` | It has a new name or picture, or was kept |
| `added`, `restored` | `id`, `user_id`, `shapes` | Put these on top, in this order |
| `removed` | `id`, `user_id`, `shape_ids` | Take these away |
| `cleared` | `id`, `user_id` | Take everything away |
| `taken` | `id` | This change was done before the connection was lost. The board shows it already |
| `refused` | `id`, `reason` | Undo it on the screen. `reason` is `too_much`, `full`, `not_allowed`, `gone` or `invalid` |
| `draft` | `user_id`, `shape`, `from` | See below |
| `pointer` | `user_id`, `x`, `y` | Show where they point for a moment |
| `left` | `user_id` | Stop showing what they draw and where they point |
| `closed` | | The board is closed, or the person can't see it any more |

The app sends a change with an `id` of its own, a new random UUID:

```json
{ "type": "add", "id": "<change id>", "shapes": [
  { "id": "<shape id>", "kind": "stroke", "color": "yellow", "width": "thin", "points": [100, 200, 120, 210] }
] }
{ "type": "remove", "id": "<change id>", "shape_ids": ["<shape id>"] }
{ "type": "restore", "id": "<change id>", "shape_ids": ["<shape id>"] }
{ "type": "clear", "id": "<change id>" }
```

- **The server puts all changes in one order,** and everyone gets them in that order, also whoever
  made them. An app that applies them as they come has the same board as everyone else.
- **A change that is sent again counts once,** for a day. So after a lost connection an app can send
  whatever has no answer yet. All of a change is done, or nothing.
- A board is 16,000 wide and 9,000 high, in whole numbers. `points` has pairs of x and y.
- `kind` is `stroke` with 1 to 1,000 points, `line`, `arrow`, `rectangle` or `ellipse` with 2, or
  `text` with 1 and `words`: one line of up to 200 characters, counted in UTF-16.
- `color` is `white`, `yellow`, `red`, `blue`, `green` or `purple`, and `width` is `thin`, `medium` or
  `thick`. Anything that the server does not know is `invalid`.
- The server adds the `user_id` of whoever drew a shape.
- **A board holds 3,000 shapes,** and 100,000 points and characters together.
- `remove` takes the person's own shapes, or anyone's from people who manage the board. Those that
  are gone already are left out of the answer.
- `restore` brings back what the same person took away, or anything for people who manage the
  board. The newest can come back while the board is open: 3,000 shapes, and 100,000 points and
  characters together. A large `restored` comes in several messages with the same `id`, one right
  after the other.
- `clear` is for people who manage the board. Nothing comes back after it.

While someone draws, their app can show it to the others. Nobody stores this:

```json
{ "type": "draft", "shape": { "id": "<shape id>", "kind": "stroke", "color": "yellow", "width": "thin", "points": [130, 220] }, "from": 2 }
{ "type": "pointer", "x": 100, "y": 200 }
```

- `from` is the number of points that were sent before, so that a long stroke is not sent again and
  again. It is `0` when left out. Without the points before it, wait for the finished shape.
- With `null` as `shape`, the person stopped without finishing it. A finished one arrives as `added`
  with the same id.
- About 20 of these a second are enough. The server drops what is too much without an answer.

The close codes are those of [live updates](#who-is-typing). `1000` follows `closed`.

## Notifications

| Request | Body | Needs |
| --- | --- | --- |
| `GET /me/notifications` | | |
| `PUT /me/do-not-disturb` | `on` | |
| `PUT /me/pokes` | `on` | |
| `PUT /me/event-reminders` | `on` | |
| `POST /servers/{server}/members/{user}/poke` | `message` | `poke` |
| `PUT /servers/{server}/notifications` | `level` | Membership |
| `PUT /channels/{channel}/notifications` | `level` | `view_channel` |
| `PUT /servers/{server}/notifications/mute` | `on` | Membership |
| `PUT /channels/{channel}/notifications/mute` | `on` | `view_channel` |
| `PUT` or `DELETE /me/stream-follows/{user}` | | Sharing a server, for `PUT` |

These settings are the same on all of a person's devices, and nobody else can see them.
The app decides from them which live updates to show as notifications.

- `level` is `all`, `mentions` or `nothing`. `mentions` includes replies in followed
  threads, and is where every server starts.
- `GET` returns `do_not_disturb`, `accepts_pokes`, `event_reminders`, `servers`, `channels`,
  `muted_servers`, `muted_channels` and `stream_follows`. `servers` and `channels` hold levels by id.
  The last three are lists of ids. `stream_follows` has the people
  [whose streams](#following-someones-streams) the person wants to hear of. An older server leaves
  it out.
  `channels` lists only those that differ from their server. A `level` of `null` makes a
  channel follow its server again.
- A muted channel notifies about nothing, not even mentions, and neither does any channel of a
  muted server. The levels stay as they are, and count again once the mute ends. Messages still
  count as unread.
- Do not disturb silences everything. A poke then only opens its window.
- A [status](#status) of `do_not_disturb` turns it on, and lets others see it. Turning it on here
  does not, and turning it off here ends such a status.
- Load the settings again after a lost connection, since a change may have been missed.
- Leaving a server forgets its settings.

### Catch up

What was meant for someone since they last looked, from all their servers here. No
release of the app shows it yet.

| Request | Body |
| --- | --- |
| `GET /me/catch-up?before=&limit=` | |
| `PUT /me/catch-up/mentions/{message}` | `seen` |
| `PUT /me/catch-up/polls/{message}` | `seen` |
| `PUT /me/catch-up/threads/{message}` | `seq`, `instead_of`? |
| `PUT /me/catch-up/servers` | `servers`: by id, each with `seq` and `instead_of`? |

- **Entries** come newest first, from the last 30 days, 50 at a time or up to 100 with `limit`.
  Each has a `kind` and the `message`. For the next ones, send the `id` of the last entry's message
  as `before`, while `has_more` is `true`.
  - `mention`: the message mentions the person. Each mention is an entry of its own.
  - `reply` and `thread`: the newest reply in a followed thread, that the person started or that
    someone else did. It stands for `more` older replies as well, which stops at 99.
  - `poll`: an open poll of someone else that the person has not answered. It is listed once, also
    when it mentions them.
- **Only what they can see now** is there, and only what they have not read. Reading the channel or
  thread takes an entry out, and so does no longer following the thread. A poll stays until the
  person answers it or it ends.
- **Where the level is `nothing`,** and in muted channels and servers, only mentions are listed.
- **Ticking off** changes nothing about what is read. Tick off a `mention` or `poll` with `seen`.
  For the others, send the `seq` of the entry's `message` for the message that started the thread,
  which covers all replies up to there but no mentions among them.
- **"All seen":** `servers` in the answer has a `seq` and a `seen_seq` for each server. Send back
  each `seq` of the first page. What came in after that page stays.
- **Taking back** a tick: send `seen` as `false`. For threads and servers, send the `seen_seq` that
  the entry or server had before as `seq`, and what was ticked off as `instead_of`. That does nothing
  if there was another tick in between. Without `instead_of`, a mark never moves backwards.
- All of a person's devices get `catch_up_changed` after a tick. For new entries, and those that go
  because they were read or deleted, watch the other live updates.
- A server from before this answers `404`.

### Pokes

A poke asks for the attention of someone who is online. Everyone may do it until a role takes
`poke` away.

- `message` is one line of up to 100 characters, and can be left out.
- It goes to every device of that person with an open [live connection](#live-updates), as a
  `poke`. The server never stores or logs it. A phone with only the quiet connection does not
  hear of it.
- The answer is `409` if they are not online, or turned pokes off with `PUT /me/pokes`.
- Whoever is on their [list of blocked people](#blocked-people) gets the usual answer, and nothing
  arrives.

### Settings for all devices

| Request | Body | Needs |
| --- | --- | --- |
| `GET /me/settings` | | |
| `PATCH /me/settings` | `settings` | |

What a person chose in the app, so that all of their devices can be alike. Nobody else gets it,
and the server never uses it.

- `settings` holds a JSON value for each name. `PATCH` changes those it names and leaves the
  others. `null` means that a setting is back to normal, and `GET` returns that too, so that
  another device does not bring back its old value. The server remembers the last 200 of those.
- A name has up to 100 letters, digits, dots, hyphens and underscores, and a value up to 32 KB. There
  can be 1,000 settings with 1.5 MB in all, and more get `409`. Changes are limited to 30
  at once, then one every 2 seconds.
- `settings_changed` tells every device of the person, also the one that made the change. Load them
  again then, and after a lost connection. The last change to arrive counts.
- An app takes only the names and values that it knows. [What is shared, and what never
  is](security-model.md#settings-on-all-devices) has the rules.

### Following someone's streams

Someone can ask to be told when another person starts to stream.

- `PUT` answers `404` for someone who shares no server with the person, and `409` with 1,000
  followed people. Both requests can be repeated. Changes count towards the limit of
  [friends](#friends).
- When a followed person starts a stream with `tell_followers`, each device with an open
  [live connection](#live-updates) gets `stream_started`. A phone gets a notice over
  [the quiet connection](#the-quiet-connection-for-phones), if it asked for those.
- **The server only tells people who can see the channel at that moment.** It leaves out those
  with do not disturb on, those for whom the channel is muted or set to `nothing`, and everyone
  when one of the two [blocked](#blocked-people) the other. Nobody is told later instead.
- It tells each follower at most once in 10 minutes about the same person. A
  [`started`](#notices-about-events) for a planned stream counts.
- **The person who is followed is never told,** and no answer shows it. `PUT` also succeeds for
  someone who blocked the person, because nobody is told that they are blocked.
- Leaving a server doesn't end it. Deleting either account does.

### The quiet connection for phones

`/live` sends everything, which would keep waking a phone. An app in the background opens
a WebSocket at `/me/notifications/live` instead. It has nothing to send, unless it has
[voice channels on the home screen](#voice-channels-on-the-home-screen). The server sends one
kind of message by itself, at the start and whenever it changes:

```json
{
  "notices": [
    {
      "message_id": "<message id>",
      "server_id": "<server id>",
      "server_name": "Home",
      "channel_id": "<channel id>",
      "channel_name": "general",
      "thread_root_id": null,
      "seq": 1042,
      "author_name": "Ann",
      "body": "Dinner at eight, <@user id>?",
      "names": { "<user id>": "Ben" }
    }
  ]
}
```

- `notices` is everything to show now. Clear any notification that is not in it.
- It has one entry for each channel or thread: the newest unread message there that the
  person wants to hear about. It holds at most 20, from the last day.
- `direct` comes next to `notices` when there are
  [private messages](direct-message-interface.md#live-updates) to show. It never has their text.
- The server applies the settings above, and checks what the person may see each time it
  sends something.
- `tasks` is there when someone gave the person [tasks](#tasks) that they have not seen, at most 20
  from the last day. Each has `task_id`, `server_id`, `server_name`, `channel_id`,
  `channel_name`, `given_by_name` and `title`. The same rules hold for them. There are none from a
  channel that is muted or whose `level` is `nothing`.
- `costs` is there when someone asked the person to join a [list of costs](#shared-costs), at most 20. Each has `list_id`, `server_id`, `server_name`,
  `channel_id`, `channel_name`, `asked_by_name` and `name`, and no amount.
- `stand_ins` is there when a server is about to get [another owner](#a-stand-in-for-the-owner), or someone was asked to stand in. Each has `server_id`, `server_name`, `kind` and `name`, which is the other person's. **Do not
  disturb doesn't hold them back,** because the owner has to hear of it in time.

  | `kind` | For whom | What |
  | --- | --- | --- |
  | `asked` | Whoever was asked | The owner asks them to stand in |
  | `owner_wanted` | The owner | The stand-in gets the server in `days_left` days. Opening Null9 and using it stops that |
  | `stepping_in` | The stand-in | The same, in case it wasn't them |
  | `owner_is_back`, `started_anew` | The stand-in | Stepping in was called off |
  | `owner_changed` | The old owner | They can take the server back |
  | `you_own_it` | The new owner | |

  `days_left` is 14, 11, 8, 5, 2 and then 1, so that the phone wakes only for these. Alert again for each number. The last three rows go with `POST …/stand-in/seen`.
- `incidents` is there when the person was told that [something broke](#something-broke), has not seen
  it and it is still open, at most 20 from the last day. Each has `incident_id`, `server_id`,
  `server_name`, `channel_id`, `channel_name`, `opened_by_name` and `line`. The same rules hold as for tasks.
- `worlds` is there when the person still has a [shared world](#shared-worlds) after a day, or someone took one from them, and
  they have not seen that. It has the same as `GET /me/world-notices`, from the last day, and nothing from a muted
  server. On a locked phone, say no more than "A shared world".
- Changes are sent after 3 seconds, together. A message that is read at once on another
  device never reaches the phone.
- `body` holds the first 500 characters. `names` has the people it mentions. A message
  with only files has an empty `body`.
- `closed_in` is there if the message is in a talk of a [game club](#game-clubs) that is closed for the
  person. It has the `club_id` and `title` of the club. `body` then says only that, and `names` is empty.
- After losing the connection, connect again. The first message has everything, so
  remember what was shown before, and don't alert for it again.
- The server pings every 240 seconds. Add `?ping_seconds=` to choose from 30 to 900. It
  drops an app that is silent for two and a half times as long, and the app should do the
  same.
- `newcomers` is there while people [ask to be let in](#checks-for-new-members) to a server where the person may do that. Each has
  `server_id`, `server_name` and `told_at`, and nothing about who it is. Alert for each new `told_at`, which
  changes at most once an hour. `let_in` has the servers that let the person in within the last day, each with
  `server_id` and `server_name`, until `joining/seen`. Do not disturb holds both back.
- `events` is there only if there is something to tell about an [event](#notices-about-events). It
  has the same notices as `event_notice`, also those that another device has shown already. They go
  once the event starts, and a day after it was called off. `started` goes when the stream
  ends, or when the channel is read up to its `seq`. Do not disturb holds them back.
- `players` is there only if there is something to tell about [a game](#notices-about-players) that
  the person is in for. It has the same notices as `players_notice`, by the same rules as `events`.
- `spots` is there only while a [spot](#spots) is open that the person stands by for. It has the same
  notices as `spot_notice`, by the same rules.
- `game_votes` is there only if there is something to tell about
  [a vote on a game night](#notices-about-votes-on-a-game-night). It has the same notices as
  `game_vote_notice`, by the same rules.
- **Streams.** With `?streams=true`, `notices` also has each running stream that the person
  [was told of](#following-someones-streams), with `is_stream` set to `true` and the title as
  `body`, which can be empty. There can be several for one channel. One goes away when the
  stream ends, or when the channel is read up to its `seq`. Without the parameter there are none.
- An answer of [the AI](#the-hosts-own-ai) has `is_ai_answer` set to `true`, and only the person who
  asked gets it.
- [News of a game](#news-of-games) has `game_news`, the same as in the message, and `author_name` is "Game news".
- For accounts with `is_admin`, `warnings` comes too while there are any about the
  [machine](#health-of-the-machine). Show each `id` once. Do not disturb leaves them out.
- With each ping comes an empty object, `{}`, for apps that can't see pings. It changes
  nothing about the notifications.

#### Voice channels on the home screen

A phone can show who is in a few voice channels on its home screen. It asks for that over the
quiet connection, each time that it wants to know:

```json
{ "calls": { "channels": ["<channel id>", "<another>"], "names": true } }
```

The answer has the channels with someone in them:

```json
{
  "calls": {
    "<channel id>": {
      "count": 5,
      "people": [{ "user_id": "<user id>", "name": "Ann" }]
    }
  }
}
```

- **One answer for each question,** and at most one a minute on a connection. One that comes
  too early is answered once the minute is over. If there are several by then, only the newest
  counts. Without a question, the server sends nothing about this.
- **The server checks each time** what the person may see at that moment. A channel that is empty,
  hidden or deleted is left out, and nothing says which it is.
- `people` has up to three, by name. A [guest](#guests) has `is_guest`, and is there with the name that
  they typed. So show them as a guest. Without `names` it is left out, so leave `names` out if the
  person wants to see only numbers.
- The server looks at the first 20 channels, and a question has at most 1,024 bytes.
- Nothing is stored or logged, and asking makes nobody online.
- An older server never answers. The app then says that it doesn't know who is there.
- The close codes are those of `/live`. This connection does not make someone online.

## Events

An event is something that people plan to do together. It has a title, a time, a voice channel and a
list of who comes. Live updates also carry an `event`, which is something else.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /servers/{server}/events` | | Membership |
| `POST /servers/{server}/events` | `title`, `words`?, `starts_at`, `ends_at`?, `channel_id`, `post_in`?, [`spots`](#spots)?, `nonce`, [`from_message`](#planning-an-event-from-it)?, `is_stream`? | `make_events`. For a [stream](#planned-streams), what streaming there needs |
| `PUT /events/{event}` | The same without `nonce` and `from_message` | Having planned it, or `make_events` |
| `DELETE /events/{event}` | | The same |
| `DELETE /events/{event}/post` | | Having planned it, `make_events`, or `manage_messages` in the text channel |
| `PUT /events/{event}/answer` | `coming`, `spot_id`? | |
| `PUT /events/{event}/stand-by` | `on`, `spot_id`? | |
| `PUT /events/{event}/reminder` | `on` | Coming to it |

**All of these also need `view_channel` in the event's voice channel.** Whoever can't see that
channel gets nothing of the event: it is not in the list, and every request about it answers
`404`, as for one that does not exist. Someone who said yes and then lost sight of the channel
stays on the list, and is told nothing more.

An event looks like this:

```json
{
  "id": "<event id>",
  "channel_id": "<channel id>",
  "made_by": "<user id>",
  "title": "Deep Rock Galactic",
  "words": "Bring a friend who has never dug before.",
  "starts_at": "2026-12-31T05:00:00Z",
  "ends_at": null,
  "old_starts_at": null,
  "called_off": false,
  "called_off_by": null,
  "people": ["<user id>"],
  "spots": null,
  "standing_by_any": [],
  "reminder": true,
  "may_change": false,
  "is_stream": false,
  "post": { "channel_id": "<text channel id>", "seq": 1042, "may_remove": false }
}
```

- **Times** are moments, so an app shows each person their own local time. The server cuts off
  parts of a second.
- `title` is one line of up to 100 characters, and `words` up to 1,000 characters in 20 lines.
- `starts_at` is later than now and within a year. `ends_at` is after it, within a week. Without
  one, the event is over 4 hours after its start.
- `channel_id` is a voice channel that stays, so no temporary one and none for [something broken](#something-broke). Deleting that channel deletes
  its events, and tells nobody.
- When someone deletes their account, the events that they planned go too. Those who said yes are
  not told.
- The list has the events that are not over, the next one first, and one that was called off for a
  day. Nothing says when an event gets over, so the app takes it away by itself.
- `people` is everyone who comes, in the order in which they said so. Saying it again
  changes nothing. During a timeout someone can only take it back. Leaving the server does so too.
- `reminder` is whether the caller wants one, or `null` if they don't come.
- `old_starts_at` is the start before the last change of it. `PUT` replaces everything else.
- `DELETE` calls the event off, which is final. A `409` says that it is called off or over.
- A server holds 100 events that are to come, counting those that the person can see.
- The server deletes an event with its answers a day after it is over.

### Planned streams

An event with `is_stream` set to `true` is a stream that `made_by` plans. It is in the same list, and
what is said above holds for it too, apart from this:

- **Whoever may stream in the channel can plan their own there.** That takes `connect`,
  `share_screen` and `start_streams`, as for starting one, but not `make_events`. They change and
  call off only their own, and people with `make_events` do so for all. Someone who loses one of the
  three can still call theirs off, but not change it.
- Nobody can move it to a channel where `made_by` may not stream.
- `is_stream` can't be changed later. `PUT` ignores it.
- It can't be planned [from a message](#planning-an-event-from-it) that asked when people are free. That
  answers `400`.
- It has no `ends_at` and no [spots](#spots). If no stream starts, it is over an hour after `starts_at`, and nobody is told.
- **Five for each person** in a server, and 100 for all of them together. They don't count towards the
  100 of other events. More answer `409`.
- **It is over once the stream starts,** and leaves the list with a `planned_events_changed`. That is a
  [stream](#messages) of `made_by` in that channel which starts at most an hour before or after
  `starts_at`. If there are several plans, the one closest in time counts. A stream that
  began earlier and still runs counts at `starts_at`. One that was started with `is_planned` set to
  `false` never counts, and neither does a [video](#watching-a-video-together).
- When `made_by` leaves the server, their planned streams go. An app that sees them leave takes
  them away by itself.
- An app shows those of the next two weeks on the page with the streams. "Remind me" there is
  `PUT /events/{event}/answer`.

### Posting an event in a text channel

`post_in` puts the event into a text channel. That needs `send_messages` there, and slow mode counts
it as a message. The app shows a card at the place that `seq` has among the messages.

- **It is not a message.** No page of messages, search, pin, thread or notification has it, so none
  of them can give it to someone who can't see the event's voice channel. Nobody can answer it or react
  to it, and older apps don't show it.
- `post` is `null` for an event that is in no text channel, and for someone who can't see that channel.
- In a `PUT`, `post_in` can be left out for no change, or `null` to take the card away. Another channel
  moves the card there, after everything that was written before. Other changes keep its place.
- `DELETE` takes only the card away. Doing that to someone else's event goes into the log.
- `unread` of the channel doesn't count the card. An app adds those after `read_seq` from the list of
  events. [Reading](#messages) the channel up to the `seq` of a card works as for a message.
- The card goes when the event leaves the list, and when either channel is deleted.

### Notices about events

People who come are told these things, on `/live` as an `event_notice` and on
[the quiet connection](#the-quiet-connection-for-phones):

| `kind` | When | Who is told |
| --- | --- | --- |
| `reminder` | 15 minutes before the start, by the server's clock | Those who want a reminder |
| `moved` | At once. `old_starts_at` is the time that they know | Everyone but whoever moved it |
| `called_off` | At once | Everyone but whoever called it off |
| `started` | When a [planned stream](#planned-streams) starts, also early | Those who want a reminder, but not who streams |

Each has `id`, `server_id`, `server_name`, `event_id`, `channel_id`, `channel_name`, `title`,
`starts_at` and `old_starts_at`. `started` also has `stream_id`, the message of the stream. Every
notice about a planned stream has `streamer_name`. `spot_name` is the [spot](#spots) that the person has, or `null`.

- **Once.** All devices with a live connection at that moment get it. If there is none, it waits for
  the first one that connects, as long as the event has not started. `started` waits as long as the
  stream runs and the person has not read its channel up to there. A restart of the server neither
  loses nor repeats it.
- **Nobody is told twice of a stream.** Whoever gets `started` gets no `stream_started` for
  [following](#following-someones-streams) that person, and the other way round.
- An app remembers the `id`, because a phone can get the same notice on both connections.
- A newer notice about an event replaces one that was not told yet.
- Whoever says yes, or gets a new time, within the last 15 minutes gets no reminder on top.
- `PUT /me/event-reminders` turns the reminders of all events off. New times and events that are
  called off are still told.
- A muted channel or server does not hold them back. Do not disturb does so on the quiet connection.
- The server checks what the person may see at the moment when it tells them.

## Calls

`POST /channels/{channel}/call` works in voice channels and needs `connect`. It returns
`url`, `room`, `token`, `screen_limits` and [`rounds`](#rounds). Pass `url` and `token` to LiveKit.

The token is a normal LiveKit access token that lasts 5 minutes, which is enough to
connect. `room` is the channel id. The identity is `<user id>:<session id>`, so one
person can join from two devices. `speak` allows a microphone, `use_camera` a
camera, and `share_screen` a screen. The sound of a screen needs both and `share_sound`, because nobody can check what is
in it. LiveKit's own data messages are off for everyone. The Null9
server never sees call keys.

`screen_limits` holds `max_height`, `max_fps` and `max_kbps`, the most to send when
sharing a screen. `null` means no limit, and all three start that way. The app must
apply them before a share starts, and again when `server_updated` arrives. They spare
the owner's connection, but a changed app could ignore them: the media server cannot
see inside encrypted video. The [light size](watch-keys.md#two-sizes) of a share comes on top, with up to
1200 kbps. In the answer of a call or a share, each is the lower of the server's
and the one in the person's own [`limits`](#limits-for-roles). Elsewhere they are the server's alone, and
the app compares them with `share_height`, `share_fps` and `share_kbps` itself. Setting `screen_limits` replaces all three.

**Cameras.** `camera_limits` of a server holds `max_cameras`, how many may be on in one call,
from 0 to 25, and `max_height`, the most lines of a picture, from 180 to 2160 or `null` for no
limit. It starts with 10 cameras of any height. Setting `camera_limits` replaces both. A server
without it is an older one that knows no cameras.

- Each device with a camera on counts once, also while it is paused. When one too many is
  turned on, it loses the right to send a camera within about a second, though the person still
  has `use_camera`. The right comes back when there is room. The ones that came first stay on,
  also when the limit goes down.
- The app must keep to `max_height` by itself, as with `screen_limits`.
- Someone with a camera on has `has_camera_on` set to `true` in `presence`. Otherwise it is left
  out.
- The connections for shares, whispers and watching never may send a camera.

`POST /channels/{channel}/share` lets the device send its screen from a separate program,
as [call-keys.md](call-keys.md#sharing-from-a-separate-part) describes. It returns `url`,
`room`, `token` and `screen_limits`.

- It needs `connect` and `share_screen`, or it answers `403`. It answers `409` unless this
  device is in the call and has its keys, or has the watch group of a
  [stream](streams.md) that needs no call.
- The token lasts 5 minutes and allows sending `screen_share` only. It does not allow
  hearing or seeing anyone.
- With `?sound=true` it also allows `screen_share_audio`, if the person has `speak` and
  `share_sound`. Without them, they get a token for the picture alone. Ask for sound only when
  the share has some: when the person loses one of them or is muted, that
  connection ends, and the app needs a new
  token to go on with the picture.
- Its identity is `<user id>:<session id>:share`, and it has no name.
- In `presence` it counts as its device sharing, and never as someone in the call.

`POST /channels/{channel}/share-voice` lets a device send the voice of its owner to those who
watch what it shares, as [watch-keys.md](watch-keys.md#the-voice-of-the-sharer) describes. It
has no body, and returns `url`, `room` and `token`.

- It needs `connect`, `share_screen` and `speak`, or it answers `403`. It answers `409` unless
  this device has the watch group of a share in that channel, in the call or not.
- The token lasts 5 minutes and allows sending `screen_share_audio` only. It does not allow
  hearing or seeing anyone.
- Its identity is `<user id>:<session id>:voice:share`, and it has no name.
- It never shows in `presence`. The connection ends with the share, and when the person may not
  speak any more.

`POST /channels/{channel}/watch` lets a device receive a share without being in the call, as
[watch-keys.md](watch-keys.md) describes. It has no body, and returns `url`, `room` and
`token`.

- It needs `view_channel` and `connect`. It answers `409` unless this device is in the watch
  group of a share in that channel.
- The token lasts 5 minutes and allows receiving only. Its identity is
  `<user id>:<session id>:watch`, and it has no name.
- It never shows in `presence`. It takes no place in a temporary channel, and does not keep
  one alive.
- `max_viewers` of the server is how many devices outside the call may watch one share, from
  0 to 99. It starts at 25. Those who watch already stay when it goes down. People in the
  call don't count.

The apps agree on the keys over [live updates](#live-updates), with the messages in
[call-key-messages.md](call-key-messages.md).

**Losing access during a call.** About once a second, the server compares everyone in a
call with what they may do now:

- Someone who was kicked, banned, timed out or signed out, or who lost `connect` or
  `view_channel`, also through a group, is disconnected. So is everyone in a deleted
  channel. Coming back with an old token does not last.
- Someone who lost `speak`, `use_camera` or `share_screen` stays, but their microphone, camera
  or screen stops.
  LiveKit tells the app about its new permissions. Getting one back works the same way.
- A share from a separate program ends with its device's place in the call, whatever the
  reason, or with the watch group of its stream if that needs no call. After a restart of
  the Null9 server, a stream that was running has 30 seconds to start a new group. A share
  also ends when its owner loses `share_screen`, a stream also with `start_streams`, or
  when it may do anything
  other than what its token allowed. Its rights are never changed.
- Someone who only watches is disconnected when they leave the watch group, lose `connect` or
  `view_channel`, or could do anything other than receive. After a restart of the Null9
  server that is everyone who watches, because the watch groups are gone. Their apps ask
  again.
- This also works after either server restarts. While LiveKit cannot be reached, the
  server keeps trying.

### Testing the upload

`POST /me/upload-test` takes up to 1 MB (1,000,000 bytes) of filler, throws it away as it
arrives and answers `204`. An app times this to recommend settings, while someone chooses
what to share.

- `Content-Length` is needed, and can be 0 to time the way there and back.
- One test at a time for each device, or the answer is `409`. Only a few run on the whole
  server at once, or it is `503`.
- A test that takes longer than 5 seconds is stopped with `400`.
- The app sends random bytes at a steady speed, a little faster each time, and stops when
  they arrive late, because voice would then be late too. It never sends the result.

### Hearing oneself back

`POST /me/sound-check` opens a private room in which a device hears itself back from the media
server, to find out why a call sounds bad. It has no body and answers with `url`, `room`,
`send_token`, `hear_token` and `seconds`. `DELETE /me/sound-check` ends it, and answers `204` also
when there is none.

- The device joins twice, because LiveKit sends nobody their own sound. `send_token` may only send
  `microphone`, and `hear_token` may only receive. The identities are
  `<user id>:<session id>:check:send` and `:check:hear`. Both tokens are for this room alone and
  last a minute.
- The name of the room is random and starts with `sound-check:`. No request takes it, and the room
  holds two connections at most.
- The app must encrypt the sound with a key that it makes for this one check and gives to nobody.
  It must stop sending as soon as anyone else is in the room.
- **Until the check ends, the call doesn't get this device's microphone.** The server takes
  `microphone` out of its rights before it answers, and gives it back about a second after the end.
  Someone who was muted meanwhile doesn't get it back. The app has to send its microphone
  anew. The voice for those who only watch a share ends, and doesn't come back by itself.
- A device has one check at a time, and a new one takes the place of the old one. Joining a call or
  signing out ends it. So does the server after `seconds`, whatever the app does. Once a
  second it closes every such room that has no running check, also after a restart.
- It is `503` when 10 checks run on the whole server, or LiveKit can't be reached.

### Moderating a call

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/call/limits?cameras=` | | `mute_members`, `move_members` or `take_out_members` |
| `PUT` or `DELETE /channels/{channel}/call/members/{user}/mute` | | `mute_members` |
| `PUT` or `DELETE /channels/{channel}/call/members/{user}/camera-stop` | | `mute_members` |
| `PUT` or `DELETE /channels/{channel}/call/members/{user}/removal` | | `take_out_members` |
| `POST /channels/{channel}/call/members/{user}/move` | `channel_id` | `move_members` in both channels |

All of these work only on someone ranked below the caller [in that channel](#roles-in-one-channel-or-group), never on oneself or the owner.
They hold for every device of that person, and for the one voice channel.

- **Mute.** Takes away `speak`, so also the sound of a shared screen. It also takes away
  `whisper` in every channel of the server. It lasts until a
  moderator ends it, also after leaving the call or the server.
- **Removal.** Disconnects the person and takes away `connect`. It lasts until a moderator
  lets them back in, or the call has been empty for 30 seconds with nobody else streaming
  in that channel. No live update tells them
  that the call is over.
- **Move.** Works only if the person is in the call and may `connect` to the other
  channel. The server disconnects them, and their app joins the other call. They may go
  back. A mute stays with its channel and does not move along.
- **Stopping a camera** takes away `use_camera` in that channel until a moderator ends it, as a
  mute does with `speak`. It leaves their voice alone.
- `limits` lists everyone who is muted, has their camera stopped or is taken out, also when
  they are not in the call. Stopped cameras are in it only with `cameras=true`, because older
  apps would take them for mutes.
  Each has `user_id`, `kind` (`muted`, `camera_stopped` or `removed`), `set_by` and `created_at`.
- Each of these takes effect within about a second, or once LiveKit can be reached.
  A move is refused with `503` while it cannot.

The server can stop a microphone or camera but never turns one on. When a mute or a stop ends,
or after a move, **the app must keep the microphone and the camera off until the person turns
them on**.

LiveKit must be used by Null9 alone: people whom Null9 did not let in are removed from
any room that is named like a channel.

### Teams

| Request | Body | Needs |
| --- | --- | --- |
| `POST /channels/{channel}/teams` | `teams`, each with `people` and either `name` or `channel_id` | `move_members` there and in the channels of its teams |
| `POST /channels/{channel}/teams/end` | | The same |
| `POST /channels/{channel}/teams/answer` | `go` | Having been asked |
| `PUT /channels/{channel}/teams/shown` | `teams`, each with `name` and `people` | This device in the call |
| `DELETE /channels/{channel}/teams/shown` | | Having shown them, or `move_members` |

The answer to [joining a call](#calls) has `has_teams` set to `true`. Older servers leave it out,
and the app then offers none of this. `{channel}` is always the one that was split.

**Splitting** moves people out of the call, each to the channel of their team.

- A team with a `name` gets a new [temporary channel](#temporary-channels). One with a
  `channel_id` exists already, so the same request shuffles again, or moves someone later who
  stayed at first. There can be from 2 to 8 teams in all, and 100 people. People who are not
  named stay where they are.
- **A team's channel opens nothing for anyone.** It follows the same group as the first channel, or
  starts with a copy of its overrides and of the [roles held only there](#roles-in-one-channel-or-group). A later
  change to those does not reach it. Nobody can [knock](#knocking) there. Its mutes,
  stopped cameras and removals are copied at every split, so new ones reach it with the next.
  One that is lifted in the first channel stays in the team's.
  It has the same sound, and stands right below the first one in the list.
- Removals don't end while the channel is split, although its call is empty. Those of the first
  channel end as usual once the teams are gone.
- The channels of teams count towards the 50 temporary ones of a server, but not towards
  anyone's [limit](#limits-for-roles) of them.
- If the teams change at the same moment, it answers `409`, and the request can be sent again.
- The answer has `teams`, the channel of each in the order of the request, and `people`, each with
  `user_id` and `result`:

  | `result` | Meaning |
  | --- | --- |
  | `moved` | They are out, and their app was told to join the other call, with `call_moved` |
  | `asked` | They share a screen, stream, or are someone whom the caller may not move on their own, because of their rank or a [protected role](#who-may-act-on-a-role-and-who-may-give-it). They have a minute to answer |
  | `there` | They were in that call already |
  | `elsewhere` | They are in neither the call nor a team's |
  | `refused` | They may not join that channel, are a [guest](#guests), or could not be disconnected |

- **Guests stay in the first channel**, because their pass is for that one. As always, the pass ends after a
  minute without a member in that call. So whoever brought a guest stays with them, or makes another pass later.
- If nobody could be disconnected, it answers `503` and nothing changed.
- The caller can be in a team too. That is not logged. Every other move is, as
  `member_moved_out` and `member_moved_in`.

**Bringing back** moves everyone who is in a team's channel at that moment, also someone who
walked in. It answers with the same `people`. `elsewhere` are those who were in a team and have
left. The channels then go about 5 seconds after they are empty. Without it, they go 5 minutes
after the last one got empty. The first channel stays for as long as it has teams, also if it is a
temporary one itself. Its own 5 minutes begin after that. If a moderator deletes it, those of the
teams become ordinary temporary channels.

**Being asked.** `presence` has the question, so it is there again after a lost connection or a
restart. With `go` set to `true`, the server moves the person as above, and that ends what
they share. A stream that needs no call goes on. Whoever says `false`, or nothing for a
minute, stays. An answer that comes too late gets `409`.

**Showing teams** moves nobody. Only people in the call see them, in `presence`. They are in memory
only, and go when the person who shows them leaves the call, or when the call is split.
Someone else can only replace or take them away with `move_members`. During a lockdown that leaves writing
to moderators, only those can show teams.

### Guests

A guest is someone without an account who joins one call with a **pass**. [Guests](guests.md) has the
design and the reasons. These are for members:

| Request | Body | Needs |
| --- | --- | --- |
| `POST /channels/{channel}/guest-passes` | `expires_in_minutes`, from 1 to 1440. `max_uses`, from 1 to 10. `may_speak` | `invite_guests` and `connect` |
| `GET /channels/{channel}/guest-passes` | | `invite_guests` for one's own, `manage_invites` for all |
| `DELETE /channels/{channel}/guest-passes/{pass}` | | To have made it, or `manage_invites` |

- Without a body field, a pass lasts 4 hours, works once and lets the guest speak.
- A pass has `id`, `made_by`, `expires_at`, `max_uses`, `uses`, `may_speak` and `guests`, the `user_id` and
  `name` of each guest who has not left.
- **The answer to `POST` also has `code`, only this once.** The server keeps a hash of it. It belongs
  behind the `#` of a link. It also has `older_apps`: the people in the call whose app shows a guest as "Someone".
- Making one answers `403` with `guests_off` if the host turned guests off, and `409` with 50 open passes on the server.
- Ending a pass ends the calls of its guests. Guests are muted and taken out like
  [members](#moderating-a-call), with the guest's id. Taking one out ends the pass, with all its uses.
  Nothing else there works on a guest, and guests don't show in `limits`.
- Each guest in a call is in `guests` of [`presence`](#live-updates).

A pass ends when one of these happens, and the log says which `reason` it was:

| `reason` | What happened |
| --- | --- |
| `expired`, `used_up` | Its time is over, or every use is taken and every guest has left |
| `maker_left`, `maker_lost_permission` | Whoever made it left or was removed, or lost `invite_guests` or `connect` there, also through a timeout |
| `nobody_there` | A guest was in the call without a member, and no member came back within 60 seconds |
| `ended`, `taken_out` | Someone ended it, or took out one of its guests |
| `channel_deleted`, `turned_off` | The channel is gone, or the host turned guests off |

These are for guests. No address outside this table and those open to everyone answers their
token, and these answer no member:

| Request | Body | Answer |
| --- | --- | --- |
| `POST /guest/look` | `code` | What to show before asking for a name. Needs no token |
| `POST /guest/join` | `code`, `name` | Uses the pass once. `token`, `user_id`, `session_id`, `channel_id` and `expires_at`. Needs no token |
| `POST /guest/call` | | `url`, `room` and `token` for LiveKit, as for a [member](#calls) |
| `GET /guest/live` | | A WebSocket of its own kind |
| `GET /guest/terminals/{group}/live` | | A WebSocket to watch a [terminal](#the-connection-of-a-terminal) with, as a viewer |
| `GET /guest/pictures/{picture}` | | The picture of someone in the call, while the guest is in it too |
| `POST /guest/leave` | | Ends their part. The use is not given back |

- `look` answers `server_name`, `channel_name`, `made_by` (a display name), `expires_at`, `may_speak`,
  `is_recorded` (whether someone [records](#recording) the call now), `is_someone_there` (whether a member is in the call) and what [`about`](#who-runs-the-server) has, without `needs_setup`.
  Ask again while the page is open, and at most every few seconds.
- A wrong code, one that was used up and one that has ended all answer `403` with `guest_pass_not_valid`.
- `join` answers `409` with `nobody_there` while no member is in the call, `too_many_guests` when 10
  guests are, and `name_in_use` for a name that looks like the display name or username of a member.
- After the end of the pass, the token answers `401`. The name and the token are then deleted.
- A guest may speak only if the pass says so, and only while whoever made it may, in that channel. A
  guest can't send a camera or a screen, or whisper.

**The live connection** needs no first message. The server sends these, and nothing else:

| `type` | Holds |
| --- | --- |
| `ready` | `channel_id`, `user_id`, `session_id`, `expires_at` |
| `people` | `may_speak` for the guest now, and everyone in the call in `people`, by user id. Empty while the guest is not in the call |
| `talking` | `people`, the ids of those who talk |
| Those for [call keys](call-key-messages.md) and [watching](watch-keys.md) | As for members, but nothing about whispers or for those who share |

- Each person has `display_name`, `picture`, `is_guest`, `muted`, `self_muted`, `deafened`, `voice_effect`, `sharing_screen`,
  `has_camera_on`, `being_removed`, `priority`, `recording`, `watch_groups` and `terminals`, as in `presence`. A guest also has `guest_of`, if that
  person is in the call.
- The app sends [`talking`](#talking), [`voice_state`](#muted-and-deafened) and its messages for keys. What a guest
  may not do gets no answer.
- To watch a share or a terminal, the guest has to be in the call.
- It closes with `4003` when the pass ends.

### Timer

A countdown that everyone in a voice channel sees. It can repeat, with breaks.

| Request | Body | Needs |
| --- | --- | --- |
| `PUT /channels/{channel}/timer` | `round_seconds`, `break_seconds`?, `rounds`?, `name`? | This device in the call |
| `DELETE /channels/{channel}/timer` | | Having started it, or `move_members` |
| `GET /clock` | | Nothing, not even a session. Answers `now` |

- The answer to [joining a call](#calls) has `has_timer` set to `true`. Older servers leave it out, and
  the app then offers no timer.
- A round takes from 60 to 14400 seconds, a break up to 3600, and there can be 20 rounds. Without
  `rounds` there is one. There is no break after the last round. `name` has up to 40 characters.
- There is one in each voice channel. While it runs, starting another answers `409`.
- During a [lockdown](#lockdown) that leaves writing to moderators, only those can start one. Anyone else
  gets `403` with the code `read_only`, and can still stop their own.
- **The server keeps only when it began.** `presence` has that for people in the call, as
  `started_at` in milliseconds since 1970 by the server's clock. Each app works out the rest.
- **An app must not trust its own clock.** It asks `GET /clock` a few times, takes the answer that
  came back fastest, and counts by the difference. A countdown must not jump when someone changes
  the time of their computer.
- **After the end** it stays in `presence` for a minute, so that apps can say that time is up. After
  someone stopped it, it stays for 10 seconds with `stopped` and `stopped_by`. A new one can start
  at once in both cases.
- **With [teams](#teams)** there is one timer for the channel and all of its teams, whichever of them it
  was started in. `presence` has it under the channel that the person is in.
- It goes once the channel and all of its teams have been empty for 30 seconds, or when the person who
  started it deletes their account. It outlives a restart of the server.
- The sound at the end is each app's own. An app must never play it into the call.
- A [guest](#guests) is not told about it.

### Priority speakers

While a priority speaker talks, each app plays the others more quietly for its own person.

| Request | Needs |
| --- | --- |
| `PUT /channels/{channel}/call/priority` | `priority_speaker`, and this device in the call |
| `DELETE /channels/{channel}/call/priority` | |

- Nobody has `priority_speaker` at first, other than the owner and administrators. Having it
  does not make anyone a priority speaker until they ask for it.
- `presence` says who is one, with `priority`. Everyone who sees the channel gets that, within
  about a second. An app must believe only this, and never what another app says.
- The server does not know when they talk. Each app notices it in the sound that it
  decrypted, and only then makes the others quieter.
- It ends for the device that leaves the call or loses the connection for good. It also ends
  when the person loses the permission, and when this server restarts. Getting the
  permission back does not start it again.
- `DELETE` ends it for all of the person's devices in that call.

### Rounds

A round is something short that the people in one call do together. There are eight kinds: the
ready check, the wheel, four in a row, the quiz, the [quiz with a buzzer](#quiz-with-a-buzzer), bingo, pick and ban, and [secret roles](#secret-roles). Bingo can also be for the
people who watch a stream. The app does not use rounds yet.

| Request | Needs |
| --- | --- |
| `GET /channels/{channel}/round` | This device in the call |
| `GET /streams/{stream}/round` | This device watching or sharing the stream |
| `POST /channels/{channel}/round/ready-check` | This device in the call, and someone else with an account there |
| `PUT`, `DELETE /channels/{channel}/rounds/{round}/ready` | This device in the call |
| `POST /channels/{channel}/round/wheel` | This device in the call, and `send_messages` |
| `POST /channels/{channel}/rounds/{round}/spin` | This device in the call, `send_messages`, and having started the wheel, or `move_members` |
| `POST /channels/{channel}/round/four-in-a-row` | This device in the call, `send_messages`, and someone else with an account there |
| `PUT /channels/{channel}/rounds/{round}/four-in-a-row/place` | This device in the call, and `send_messages` |
| `POST /channels/{channel}/rounds/{round}/four-in-a-row/pieces`, `…/give-up`, `…/again` | The same, and playing |
| `POST /channels/{channel}/round/quiz` | This device in the call, `send_messages`, and someone else with an account there |
| `PUT /channels/{channel}/rounds/{round}/quiz/answer` | This device in the call, `send_messages`, and not being the one who asks |
| `POST /channels/{channel}/rounds/{round}/quiz/next` | This device in the call, `send_messages`, and being the one who asks |
| `POST /channels/{channel}/round/bingo` | `send_messages`, and this device in the call with someone else who has an account, or [streaming there](#bingo-beside-a-stream) |
| `PUT`, `PATCH /channels/{channel}/rounds/{round}/bingo/card` | `send_messages`, and this device in the call or watching the stream, whichever it is for |
| `POST /channels/{channel}/rounds/{round}/bingo/call` | The same, and a full line |
| `POST /channels/{channel}/rounds/{round}/bingo/verdict`, `…/deal` | The same, and being the judge |
| `PUT /channels/{channel}/rounds/{round}/bingo/judge` | This device in the call, `send_messages`, and the judge being gone for a minute |
| `POST /channels/{channel}/round/pick-and-ban` | This device in the call, and `send_messages` |
| `PUT /channels/{channel}/rounds/{round}/pick-and-ban/look`, `…/choice`, `…/decider` | The same, and being in a team |
| `POST /channels/{channel}/round/buzzer-quiz` | This device in the call, `send_messages`, and someone else with an account there |
| `POST /channels/{channel}/rounds/{round}/buzzer-quiz/press` | This device in the call, `send_messages`, and not being the one who asks |
| `POST /channels/{channel}/rounds/{round}/buzzer-quiz/open`, `…/verdict`, `…/next`, `…/points`, `PUT …/question` | This device in the call, `send_messages`, and being the one who asks |
| `DELETE /channels/{channel}/rounds/{round}` | Having started it, being the judge of bingo, or `move_members`. It also works from outside the call |

`GET` answers with the round, or `null` if there is none:

```json
{
  "id": "<round id>",
  "kind": "ready_check",
  "started_by": "<user id>",
  "text": "Mako asks if everyone is ready. Update Null9 to answer.",
  "seconds_left": 118,
  "people": [
    { "user_id": "<user id>", "ready": true },
    { "user_id": "<user id>", "ready": false }
  ]
}
```

- **Joining a call** answers with `rounds`, the kinds that this server knows. It is missing on
  older servers, and then the app offers none.
- **An app that does not know the `kind`** shows the `text`. Apps from before there were rounds
  show nothing.
- **There is one round at a time** in a channel, and one beside each stream. Starting another answers `409`.
- **Devices in the call get `round_changed`** with the whole `round` at each change, and nobody else
  does but those that [watch the stream](#bingo-beside-a-stream) it is for. In a game with secret roles, each gets only what its person may see. After joining, a lost connection or a `resync`, load the round again.
- **At the end** the round comes once more, with `ended`, and is then gone: `everyone_ready`,
  `finished` after all questions of a quiz or the last step of pick and ban, `time_up`, `leader_gone`, or `stopped`. Whoever is not `ready` in it was missing. `ended_by` is the
  id of the person who stopped it. It is missing if it stopped because fewer than two people with an
  account were left in a ready check, or nobody at a wheel or in a game,
  or because whoever asked in a quiz was gone for a minute. Splitting a call into teams can do that too. An app whose
  `seconds_left` ran out without that message loads the round again.
- **A ready check** asks everyone with an account in the call, for 2 minutes. Whoever starts it is ready. Those who come later are
  added, and those who leave are taken out. A lost connection does so after 30 seconds. `DELETE` takes
  an answer back while the check goes on. After that, the answer is `409`.
- **[Guests](guests.md) take no part.** They can't start a round or answer one, no round lists or counts
  them, and they don't hear of any. So someone alone with guests can't start a ready check, and a wheel takes a guest only as a typed name. Joining a call as a guest answers without `rounds`.
- **It belongs to a person,** so an answer on one of their devices in the call counts for all.
- **A wheel** takes 2 to 30 `entries`, which are typed or people in the call:
  `[{ "text": "Valheim" }, { "user_id": "…" }]`. A text has up to 60 characters. The same person or
  the same text twice is a `409`, whatever the capitals.
- The server picks an entry at random, each with the same chance, and only then answers. The round
  has the `entries`, the place of the picked one in them as `chosen`, how often it was spun as
  `spins`, and `turned_for`, the milliseconds since the last spin. Apps show it turning until that
  is 5000. An entry for a person has their name as `text`, and their `user_id`.
- `spin` spins it again. With `{ "take_out": true }`, the entry that was chosen last leaves first
  and goes to the end of `taken_out`. When only one is left, it is `chosen` without a spin. While the
  wheel turns, and once one entry is left, the answer is `409`.
- A wheel goes away 10 minutes after the last spin, with `time_up`. So do the games below after the
  last move, unless it says something else there.
- The server keeps rounds in memory only. They are never stored or logged, and a restart ends
  them without a message. It sends no sound. Only the night of a game with secret roles touches the call.

#### Four in a row

A round of the kind `four_in_a_row` has these too:

```json
{
  "places": [
    { "user_id": "<user id>", "kept_seconds": null },
    { "user_id": "<user id>", "kept_seconds": 42 }
  ],
  "columns": [[], [], ["second"], ["first", "first"], [], [], []],
  "turn": "second",
  "last": { "column": 3, "row": 1 },
  "over": null
}
```

- **Whoever starts it is `first`** and has the first of the `places`. The other one is `null` until someone takes it
  with `PUT …/place`. The first press counts, and everyone after that gets `409`.
- **`columns`** has the pieces of each of the 7 columns, from below. There is room for 6 in each. Columns and rows count from 0.
- **`turn`** is `null` while a place is free, and once the game is over. `POST …/pieces` with `{ "column": 3 }` drops a piece. The
  answer is `409` if it is not this person's turn or the column is full, and `403` for someone who only watches.
- **`over`** says how a game ended: `{ "how": "won", "user_id": "…", "cells": […] }`, `{ "how": "full" }`, or
  `{ "how": "gave_up", "user_id": "…", "winner_id": "…" }`. `cells` are all that are in a line, which can be
  more than four. The round goes on after that. `POST …/again` empties the board, and this time the other one begins.
- **Someone who leaves the call** keeps their place for a minute, and `kept_seconds` says how much of it is left. Then
  the place is `null`. Anyone can take it, and goes on with the pieces that are there.

#### Quiz

To start one, send all questions: 1 to 30 of up to 200 characters, each with 2 to 4 answers of up to 80. `right` is the place of the right answer,
counted from 0. Each question is open for `seconds`, which is 10, 20, 30 or 60.

```json
{
  "seconds": 20,
  "questions": [{ "text": "Which map do we always lose?", "answers": ["Dust", "Mill"], "right": 1 }]
}
```

The first question opens at once. A round of the kind `quiz` has these too:

```json
{
  "number": 3,
  "questions": 8,
  "counted": 2,
  "time_left": 14,
  "question": { "text": "Which map do we always lose?", "answers": ["Dust", "Mill"] },
  "may_answer": true,
  "answered": 2,
  "your_answer": 1,
  "your_points": 1
}
```

- **Whoever started it asks,** and does not answer. `questions` says how many there are, and `counted` how many count so far.
- **To answer,** send `{ "question": 3, "answer": 1 }`. `question` is the `number`, so that an answer that comes late does not
  count for the next one, and gets `409`. Another answer replaces it while the question is open.
- **A question closes** when its time is up. If everyone who can answer has done so, it closes earlier, but not in the first 5 seconds.
  `time_left` is then missing.
- **Which answer is `right`** is sent only once the question is closed, together with `took`, how many people took each answer. Whoever asks
  gets `right` from the start. No later question is ever sent.
- **Who answered what is never sent.** But if only one person has answered, `took` says what it was. So don't call the answers secret.
- **Someone who came while a question was open** gets no `question` until the next one opens.
- **`next`** opens the next question. After the last one it ends the quiz. While a question is open, the answer is `409`.
- **If whoever asks is gone,** `kept_seconds` says how much of a minute is left for them to come back.
- **At the end,** however it ended, `points` has everyone who has answered: `[{ "user_id": "…", "points": 2 }]`, the most
  first. Each right answer is one point. A question that was still open does not count.

#### Quiz with a buzzer

One person asks their questions aloud, and whoever presses first may answer. To start one, send how many `questions`
there will be, from 1 to 30, or leave it out. With `teams`, lists of user ids, people play in 2 to 10 teams:

```json
{ "questions": 12, "teams": [["<user id>", "<user id>"], ["<user id>"]] }
```

Everyone in a team has to be in the call, in one team only, and not be the one who asks. Without `teams`, everyone plays alone.
A round of the kind `buzzer_quiz` has these too, and everyone in the call gets the same:

```json
{
  "number": 5,
  "questions": 12,
  "buzzers": "pressed",
  "first": "<user id>",
  "wrong": "<user id>",
  "waits": ["<user id>"],
  "teams": [],
  "points": [{ "user_id": "<user id>", "points": 3 }]
}
```

- **Whoever started it asks,** and does not play. Each request but `points` names the `question` that the person had in
  front of them, counted from 1. If the quiz is at another `number` by now, the answer is `409`.
- **`buzzers`** is `closed` at first. `POST …/open` with `{ "question": 5 }` opens them. Once someone pressed, it is `pressed`, with that
  person as `first`. After a right answer it is `right`, also with what the answer was `worth`.
- **`POST …/press`** with `{ "question": 5 }` counts if it is the first one that the server handles while the buzzers are open. The
  server takes no time from an app, so a slow connection is a small disadvantage, and the app has to say so. A press
  that is too early, or after someone else's, answers `409` and changes nothing. Nobody is told of it. So does the press of someone who
  waits. Someone in no team gets `403`.
- **`POST …/verdict`** takes `{ "question": 5, "user_id": "<user id>", "right": true, "points": 1 }` about whoever is
  `first`, or answers `409` if that is someone else by now. A right answer gives 1 to 100 `points`, or 1 if they are left out. After a wrong one the
  buzzers are `open` again. The person is then `wrong`, and is in `waits` until the next question, with their whole team.
- **If whoever is `first` leaves the call** before the verdict, the buzzers are `open` again, and that person waits.
- **`POST …/next`** with `{ "question": 5 }` goes on, whether anyone knew it or not. The buzzers are `closed` then. After the last question it ends the quiz
  with `finished`.
- **`POST …/points`** with `{ "user_id": "<user id>", "by": -1 }` corrects the points of a person, or of their whole team, until the quiz
  has ended. Points can go below zero.
- **Points** are in `points` for people who play alone, the most first, and only for those who ever got any. With teams they are in `teams`:
  `[{ "people": ["<user id>"], "points": 4 }]`. The last news has them too.
- **The questions stay on the device** of whoever asks. Only `PUT …/question` with `{ "question": 5, "text": "…" }` sends one, of up to
  200 characters, and everyone gets it as `question` until the next one. Whoever runs the server could read it then, and the app says so. Nothing takes the
  answer to a question, so an app must never send it.
- **It goes on for as long as whoever asks is in the call,** and `seconds_left` stays at 600. Once they are gone, it and `kept_seconds` count
  down from 60. At 0, the quiz ends with `leader_gone`.
- **The buzzer has nothing to do with the microphone.** An app must not open it for a press.

#### Bingo

A round of the kind `bingo` starts with a list of 9 to 100 different `things`, of up to 40
characters each, a `size` of 3, 4 or 5 fields in each direction, and optionally a `title` of up to
40 characters. A card of 4 by 4 needs at least 16 things, and one of 5 by 5 needs 25. The server
shuffles a card for each person.

```json
{
  "kind": "bingo",
  "title": "Bad horror films",
  "size": 3,
  "deal": 1,
  "count": 18,
  "judge": "<user id>",
  "playing": 2,
  "players": ["<user id>", "<user id>"],
  "things": [{ "text": "A cat scares someone", "marks": 2 }],
  "your_card": {
    "fields": [4, 0, 11, 7, 2, 9, 16, 1, 5],
    "marked": [true, false, false, false, false, false, false, false, false],
    "has_line": false
  },
  "called": [{ "user_id": "<user id>", "line": [{ "text": "Slow clapping", "marks": 1 }] }],
  "winners": []
}
```

A person is sent this and nothing more:

- **Their own card,** and never the card of someone else. `fields` are places in `things`, counted from
  0 and row by row. `has_line` says that they can call bingo, and nobody else is told.
- **How many marked a thing,** as `marks`, and never who. Those of people who left stay in it, because
  a number that goes down would say what they had marked.
- **`things` only with a card,** or as the judge. Others get `count`, how many there are.
- **`playing`,** how many people have a card and are there, in the call or watching.
- **`players`,** those of them who are in the call. It is missing for people who only watch a stream.

How it goes on:

- **`PUT …/card`** asks for a card, also in the middle of the game. Nobody but whoever dealt gets one without
  asking. Asking again changes nothing.
- **`PATCH …/card`** marks things and takes marks back: `{ "deal": 1, "set": [4], "clear": [0] }`, by
  their places in `things`. An app that was offline can send many at once. If there are new cards
  since then, `deal` is another one, and the answer is `409`.
- **`POST …/call`** shows a full line of the person to everyone who takes part, in `called`. A line goes
  across, down or from corner to corner. Of several full lines, one that did not count before comes last.
  If two people call, the first one to reach the server comes first.
- **`POST …/verdict`** takes `{ "user_id": "<user id>", "counts": true }` about the first line in
  `called`, or answers `409` if it is another one by now. If it counts, the person goes to the end of
  `winners`, and can't call again before there are new cards. If not, they keep their card. The others go on.
- **`POST …/deal`** starts again with new cards for everyone who has one.
- **The `judge`** is whoever dealt the cards. While they are gone, `kept_seconds` counts down from 60. At 0,
  the first one to send `PUT …/judge` is the judge from then on.
- **Whoever runs the server can read the list and the cards.** An app says so before the cards are dealt.

##### Bingo beside a stream

With `stream_id`, a running stream of this device in that channel, everyone who watches the stream can play too.
If the device is in the channel's call, the round is for both. The round then has the `stream_id`, and `in_call` says
whether it is for the call too. Both are missing in any other round.

- **`GET /streams/{stream}/round`** answers with it, or `null` if there is none. Load it after starting to watch or stream,
  a lost connection or a `resync`. A `404` for a stream that the app can see means that the server is older and
  does not know bingo beside a stream.
- **Watching is what counts,** as it does for the picture. Whoever can't see the channel gets a `404`, and
  a device that does not watch gets a `409`. Taking part gives no right in the call.
- **Nobody is sent the names of those who play from the stream,** until one of them calls bingo. They
  don't get `players` either. They do get the ids of whoever started it, the judge, and those who called or won.
- **People who only watch can't become the judge.** Whoever streams is there for as long as the stream goes on.
- **When the stream ends,** the round ends too, or goes on in the call without `stream_id` if it was for both. People who
  watched hear nothing more, so their app closes it with the stream. The marks they made stay counted.
- **When the call ends,** a round for both goes on beside the stream.

#### Pick and ban

Two teams take turns to ban and pick names, such as those of maps:

```json
{
  "names": ["Old Harbor", "Glassworks", "Cold Storage"],
  "teams": [
    { "people": ["<user id>", "<user id>"], "decides": "<user id>" },
    { "people": ["<user id>"], "decides": "<user id>" }
  ],
  "order": [
    { "what": "ban", "team": "begins" },
    { "what": "pick", "team": "follows" }
  ],
  "has_last": true,
  "step_seconds": 30
}
```

- **It takes 2 to 200 `names`** of up to 60 characters. The same name twice is a `409`, whatever the
  capitals. The app keeps lists of names and offers the usual orders. The server knows none.
- **Everyone in a team** has an account and is in the call. Nobody is there twice. One person in each team
  `decides`, and needs `send_messages` too. Everyone else in the call watches.
- **The order** has a `ban` or a `pick` for each step. The server tosses a coin for which team
  `begins`, and the first step is always theirs. With `has_last`, the steps must leave exactly one name, and that
  one is played too. Without it, there must be a pick, and names can be left over.
- **A step** takes 10 to 300 seconds. The first one starts 5 seconds after the coin.

The round then has `names`, `has_last` and `step_seconds` as they were sent, and also:

| Field | Meaning |
| --- | --- |
| `steps` | `what`, and the `team` as 0 or 1. Once it is done, the `name` by its place in `names`, and `by` with the id of the person. Without `by`, the time was up and chance decided |
| `current` | The step that is next, or `null` at the end |
| `seconds_left` | What is left for this step. It stands still while `waits` is there |
| `starts_in` | Seconds until the first step. Rounded down, so a choice can come up to a second too early at 0 |
| `waits` | For how many seconds the time still stands still at most, or `null` |
| `looks_at` | The name that is about to be chosen. Only the team whose turn it is gets it, and `null` goes to everyone else |
| `teams` | `people`, `decides`, and `free_in`: while whoever decides is gone, the seconds until a teammate can take over |
| `last` | At the end, the name that was left, if `has_last` |

- **`PUT …/pick-and-ban/choice`** with `{ "step": 3, "name": 2 }` settles a name for good. `step` is the one that the
  person had in front of them, so a second press doesn't count for the next step. It is a `409` when it is not their turn, the name is gone
  or the time was up, and a `403` for someone who doesn't decide.
- **`PUT …/look`** takes the same, or `null` as `name`. The other team gets a `round_changed` in which nothing is new.
- **When the time is up,** the server takes one of the names that are left, each with the same chance.
- **When whoever decides leaves the call** during their turn, the time stops for up to a minute in
  each step. If they are not back by then, the step starts over with its full time. Once they
  were gone for a minute, a teammate can take over with `PUT …/decider`.
- **After the last step** the round comes once more with `ended` as `finished`. The server keeps nothing, so
  an app that wants to post the result sends it as a normal message.

#### Secret roles

A kind of [round](#rounds) for games such as Werewolf. The server deals the roles, collects what
people pick at night, and mutes everyone who plays meanwhile. It knows no rules, so whoever
starts it leads the game. They don't play, aren't muted, and see every role and every pick.

| Request | Body | Needs, besides this device in the call |
| --- | --- | --- |
| `POST /channels/{channel}/round/secret-roles` | `roles`, `others` | `send_messages`, and someone else with an account there |
| `PUT /channels/{channel}/rounds/{round}/player` | | `speak` and `send_messages`. Joins the game until the roles are dealt |
| `DELETE /channels/{channel}/rounds/{round}/player` | | Nothing, not even the call. Leaves the game |
| `PUT /channels/{channel}/rounds/{round}/pick` | `user_id` | Having a role that picks, at night |
| `PUT /channels/{channel}/rounds/{round}/roles` | As at the start | Leading the game, before the roles are dealt |
| `POST /channels/{channel}/rounds/{round}/deal` | | Leading the game |
| `PUT`, `DELETE /channels/{channel}/rounds/{round}/night` | | Leading the game. Starts or ends a night |
| `PUT`, `DELETE /channels/{channel}/rounds/{round}/players/{user}/out` | | Leading the game. Says that someone is out, or still plays |
| `DELETE /channels/{channel}/rounds/{round}/players/{user}` | | Leading the game. Takes someone out of it |

```json
{
  "roles": [
    { "name": "Werewolf", "count": 2, "know_each_other": true, "picks": true },
    { "name": "Seer", "count": 1, "picks": true }
  ],
  "others": "Villager"
}
```

There are 1 to 10 `roles`, each for at least one person, with different names of up to 30 characters.
Everyone else gets the role in `others`, and at least one person has to.

**Before someone joins, the app has to say** that the game can mute them at night, that whoever
leads sees every role and every pick, and that whoever runs the server could. Nobody else can make
someone join.

Besides what every round has, the round holds:

| Key | What it is | Who gets it |
| --- | --- | --- |
| `phase` | `asking`, `day` or `night` | Everyone |
| `roles` | `name` and `count` of each. The last one is for everyone else, and has no `count` | Everyone. Whoever leads also gets `know_each_other` and `picks` |
| `needed` | How many have to join before the roles can be dealt | Everyone |
| `people` | `user_id` and `is_out` of everyone in the game | Everyone |
| `night` | How many nights have begun | Everyone |
| `night_seconds_left` | When the night ends at the latest | Everyone, at night |
| `night_ended` | How the last night ended: `by_leader`, `time_up` or `leader_gone` | Everyone, by day |
| `kept_seconds` | How long the game still waits for whoever leads | Everyone, while that person's app is gone |
| `you` | `role`, its place in `roles`. `know`, the others with that role if they know each other. `picks`, whether they pick a name | Everyone in the game, only about themselves |
| `picked` | `by` and `user_id` of what was picked in this night, or in the last | Whoever picked, those who know each other with them, and whoever leads |
| `all_roles` | `user_id` and `role` of everyone who got one, also if they left the game since | Whoever leads. At the end, everyone who got one |

- **Nobody else learns that someone picked.** Only the devices of those who may see a pick get
  `round_changed` for it.
- **At night, the server mutes everyone in `people`,** whatever their role is and whether they are out.
  Within about a second it takes away everything that carries sound, as a [mute by a moderator](#moderating-a-call)
  does: the microphone, the sound of a share, the voice for those who watch it, and whispers into any
  channel. The picture of a share goes on. The sound of a share comes back only when the app starts the
  share again.
- **That mute is kept nowhere but in the game,** so it ends within about a second when the night or the game does,
  when the person leaves either, and when the server restarts. It is apart from a mute by a
  moderator, and neither ends the other. `muted_by_game` in [who is in a call](#live-updates) shows it.
- **After a night, the app must keep the microphone off** until the person turns it on, as after any mute.
- **Leaving always works,** also during a night and from another device. It is how someone unmutes at
  night. Leaving the call leaves the game too. Nobody joins once the roles are dealt.
- **A night ends** when whoever leads ends it, after 5 minutes, or once their app has been gone for 30 seconds.
- **The game ends** with `leader_gone` once their app has been gone for a minute, and with `stopped` when nobody plays any more or
  someone ends it. While it asks for people, it ends 10 minutes after the last change, with `time_up`. After that,
  the 10 minutes don't count while whoever leads is there, and `seconds_left` stays at 600.
- Nothing about it is stored or logged.

### Predictions

Someone asks "Who wins?", and people put points on an answer. It is for the people in a call, for those
who [watch a stream](streams.md), or for both. `has_predictions` in `GET /servers/{server}` says that this server has
them. In the app they are under "Activities", for people who try what comes after the next release.

| Request | Needs |
| --- | --- |
| `GET /channels/{channel}/predictions` | Seeing the channel. Lists only what this device may see |
| `POST /channels/{channel}/predictions` | `send_messages`, and this device in the call or streaming there |
| `PUT /channels/{channel}/predictions/{prediction}/guess` | `send_messages`, and this device in the call or watching the stream, whichever it is for. Not for whoever asked |
| `POST /channels/{channel}/predictions/{prediction}/close` | Having asked |
| `POST /channels/{channel}/predictions/{prediction}/result` | Having asked, and that it is closed |
| `DELETE /channels/{channel}/predictions/{prediction}` | Having asked, or `move_members`. It also works from outside the call |

To ask, send a `question` of up to 120 characters and 2 to 6 different `answers` of up to 60:

```json
{ "question": "Who wins?", "answers": ["Red", "Blue"], "seconds": 60, "stream_id": "<stream id>" }
```

- **`seconds`** is from 10 to 600. Without it, the prediction closes only when whoever asked says so.
- **`stream_id`** is a stream of this device in that channel. Everyone who watches it can then guess. If the
  device is in the channel's call too, the prediction is for both.
- **A guess** is `{ "answer": 0, "points": 25 }`, where 0 is the first answer. Another one replaces it, until the prediction
  closes. After that, the answer is `409`. Someone can always guess with 0 points.
- **The result** is `{ "answer": 0 }`. It can't be taken back, so the app waits 10 seconds before it sends it.

Someone who guessed sees this:

```json
{
  "id": "<prediction id>",
  "started_by": "<user id>",
  "in_call": true,
  "stream_id": "<stream id>",
  "question": "Who wins?",
  "answers": [{ "text": "Red" }, { "text": "Blue" }],
  "closed": false,
  "seconds_left": 42,
  "guessed": 5,
  "points": 75,
  "own": { "answer": 0, "points": 25 }
}
```

- **Until it closes,** each person is sent only their own guess and how many people have `guessed`. Whoever asked gets no more
  than that. When someone changes their guess, only their own devices hear of it.
- **Once it is `closed`,** each answer also has its `points` and `people`, without names. One that was called off
  before never has them.
- **`points`** is what the person has left. Everyone has 100 at the start of an evening, in each server. A new day
  starts at 6 in the morning, by the clock in [`NULL9_TIME_ZONE`](#running-it).
- **Devices that it is for get `prediction_changed`,** and nobody else does. Load the list again after joining a call, starting to watch or
  stream, a lost connection or a `resync`.
- **At the end** the prediction comes once more, with `ended`, and is then gone. `own` then has what the person `gets`, with what they
  put in. `ended` has:
  - `why`: `settled`, `called_off`, `stream_ended`, `call_ended`, `asker_gone` or `new_day`
  - `by`, the id of the person who did it, if someone did
  - `right`, the answer that whoever asked chose
  - `returned`, whether everyone got their points back
  - `best`, after it was settled, only for whoever asked and people who guessed. It names everyone whose guess was
    settled in this channel this evening, with what they `gained` there. That is below 0 if they lost more than they won.
- **All points go to those who were right,** in proportion to what each put in. Parts of a point are rounded down, and
  nobody who was right gets less than they put in.
- **Everyone gets their points back** if it was not settled, if nobody was right, or if those who were right put in 0
  points.
- **If whoever asked is gone** after it closed, or before that if it has no time, `away_seconds_left` counts down from 10 minutes. Then it
  ends. For one on a stream they are there as long as the stream goes on.
- **There is one in a call at a time, and one beside each stream.** Another answers `409`. [Rounds](#rounds) go on beside them.
- **[Guests](guests.md) take no part,** and don't hear of any.
- **Points can't be bought, given away or swapped.** There is no way to do so, and there must never be one.
- The server keeps all of it in memory only. It is never stored or logged. A restart ends every prediction without a message, and everyone
  has 100 points again. Whoever runs the server could read the guesses, and the app says so.

### Dice and turns

For playing at a table together: dice that everyone in the call sees, a game master with rolls
that only they see, and whose turn it is.

| Request | Body | Needs, besides this device in the call |
| --- | --- | --- |
| `GET /channels/{channel}/table` | | |
| `POST /channels/{channel}/table/rolls` | `dice`, and optionally `hidden` | `send_messages`. To hide it, being the game master |
| `PUT /channels/{channel}/table/game-master` | | `send_messages`, and no other game master |
| `PUT /channels/{channel}/table/turns` | `revision`, `turns`, and optionally `current` and `round` | `send_messages`. If there is a game master, being them |
| `POST /channels/{channel}/table/turns/next` | `revision` | The same, or that it is the person's own turn |
| `DELETE /channels/{channel}/table/game-master` | | Being the game master, or `move_members`. It also works from outside the call |

`GET` answers with everything. `rolls` has the oldest first:

```json
{
  "game_master": "<user id>",
  "revision": 4,
  "round": 1,
  "current": "<turn id>",
  "turns": [
    { "id": "<turn id>", "name": "Bob the Bard", "user_id": "<user id>", "initiative": 17 },
    { "id": "<turn id>", "name": "Goblin" }
  ],
  "rolls": [
    {
      "id": "<roll id>", "user_id": "<user id>", "rolled_at": "2026-12-30T12:00:00Z",
      "dice": "2d6+3", "what_for": "climbing",
      "rolled": [{ "sides": 6, "faces": [2, 5], "minus": false }],
      "total": 10, "hidden": false
    }
  ]
}
```

- **Dice** are parts such as `2d6`, `d20`, `d%` and `3`, joined by `+` or `-`. There is at least
  one die and there are at most 100, with 2 to 1,000 sides, in 20 parts and 100 characters. Each
  number that is added is at most 10,000. Behind a space can stand what they are for, in up to
  50 characters: `2d6+3 climbing`. The answer is `201` with the roll, or `400` with the reason.
- **The server rolls,** with random numbers that are made for secrets. So nobody can change
  their app to roll better, or work out the next roll. Whoever runs the server could.
- **A hidden roll** reaches only the game master who made it, on their devices in the call. Nothing
  tells the others that there was one. It is deleted when their part ends.
- **The part of the game master** ends when they step down, when someone with `move_members` ends it,
  or 5 minutes after their last device left the call.
- **The list of turns** is replaced as a whole. Its order is what counts, and `initiative`, from
  -1,000 to 1,000, is only shown. The app makes up each `id`. `user_id` is for a turn that a person
  plays, who has to be in the call when they are added. There are at most 50 turns, with names of
  up to 64 characters. Without a game master, everyone in the call who has `send_messages` can
  change it.
- **`revision`** is that of the list that the person sees. If someone changed it since, the answer is
  `409`, and the app loads the table again. Otherwise the answer is the new list.
- **`next`** goes to the first turn if there is no `current`, and starts a new `round` after the last.
- Devices in the call get `dice_rolled` with `roll`, and `table_changed` with everything but
  `rolls`. After a lost connection or a `resync`, load the table again.
- The server keeps this in memory only, with the last 50 open and the last 50 hidden rolls. It is
  never stored or logged. It goes 10 minutes after the last person left the call, and when this
  server restarts. Deleting an account takes out that person's rolls and turns.
- Dice in a text channel are a [message](#messages) instead.

### Waiting list for a full team

For a call with more people than can play at once: who plays this round, and who comes in next. It only says so.
Nobody is moved, muted or put into a game by it. The app does not use this yet.

| Request | Body | Needs |
| --- | --- | --- |
| `GET /channels/{channel}/waiting-list` | | `view_channel` |
| `POST /channels/{channel}/waiting-list` | `seats`, `change` | `send_messages`, and this device in the call |
| `PUT /channels/{channel}/waiting-list/me` | | The same |
| `POST /channels/{channel}/waiting-list/round-over` | `step` | The same, and being on the list |
| `PATCH /channels/{channel}/waiting-list` | `step`, `seats`, `change` | The same |
| `POST /channels/{channel}/waiting-list/take-back` | `step` | The same |
| `POST /channels/{channel}/waiting-list/people/{user}/replace` | `step` | The same, and playing this round |
| `PUT /channels/{channel}/waiting-list/me/in` | | Being on the list, and this device in the call |
| `PUT` or `DELETE /channels/{channel}/waiting-list/me/sit-out` | | The same |
| `DELETE /channels/{channel}/waiting-list/me` | | Nothing |
| `DELETE /channels/{channel}/waiting-list` | | `view_channel`, and being on the list or `move_members`. It also works from outside the call |

`GET` answers with the list, or `null` if there is none. `POST` to start one answers `201` with it, and everything else `204`:

```json
{
  "revision": 7,
  "step": "<step id>",
  "round": 3,
  "seats": 2,
  "change": 1,
  "playing": [
    { "user_id": "<user id>", "rounds": 1, "answered": true },
    { "user_id": "<user id>", "rounds": 0, "answered": false }
  ],
  "waiting": [{ "user_id": "<user id>", "sits_out": false }],
  "next": ["<user id>"],
  "last_step": { "kind": "round_over", "user_id": "<user id>" },
  "can_take_back": true
}
```

- **Starting** puts only the caller on the list. `seats` is how many can play, up to 99. `change` is how many
  change after each round, from 1 to all of them. A call has one list at most, and another one answers `409`.
- **Joining.** People put only themselves on the list. The first ones play, and the others wait in that order.
  Doing it again changes nothing. It has at most 100 people, and another one answers `409`.
- **`round-over`** sends whoever played longest in a row to the end of the line, and brings in the next. `rounds` is how many
  someone has finished in a row. If fewer wait than `change`, only that many go out. If nobody waits, it only counts the round.
- **`next`** is who would come in if the round was over now. A seat that gets free goes to the next one at once.
- **`step`** is that of the list that the person sees. Each `round-over`, `replace`, `PATCH` and `take-back` makes a new one, so two
  people who press at the same moment do it once. The other one gets `409`.
- **`answered`** is false for someone who came in without doing anything for it, until `PUT …/me/in`. Until then, or once they are
  not in the call any more, anyone who plays can take the next one instead, with `replace`. That person then sits out, with the
  first place in the line. It answers `409` if nobody else can come in.
- **Sitting out** lasts until `DELETE …/me/sit-out`. They keep their place, and are passed over. Someone who plays makes
  way at once, and gets the first place in the line.
- **`last_step`** says who pressed last: `round_over`, `replaced`, `changed` for a new size, or `taken_back`. It is `null`
  before the first one. While `can_take_back` is true, `take-back` brings back how it was before. Whoever joined, left or sat out
  since then still did.
- **Away.** Someone who left the call keeps their place for 10 minutes, and is passed over until they are back. Then they are
  taken off. The list ends with the last person on it, so 10 minutes after the call is empty at the latest.
- **Live.** Everyone who can see the channel gets `waiting_list_changed` with the whole `waiting_list`, or `null` once it is over.
  Nothing says who was on a list that is over. `your_turn` is there, and `true`, on the devices in the call of someone who just
  came in and has not answered. The app tells them, as their notification settings, do not disturb and quiet hours allow.
  It has no number and is not repeated, so load the list again after a lost connection or a `resync`.
- The server keeps this in memory only. It is never stored or logged, and a restart ends it. Deleting an account takes the
  person off. [Guests](#guests) take no part, and are not told.

### Raised hands and breaks

| Request | Needs |
| --- | --- |
| `PUT /channels/{channel}/call/hand` | This device in the call |
| `DELETE /channels/{channel}/call/hand` | |
| `DELETE /channels/{channel}/call/members/{user}/hand` | `mute_members` |
| `PUT /channels/{channel}/call/break` | This device in the call |
| `DELETE /channels/{channel}/call/break` | |

- `presence` shows both to everyone who sees the channel, within about a second. A person who
  shows neither has none of the fields below.
- `raised_hand` is the place among the raised hands, from 1 for the one that went up first. The
  others move up when a hand goes down. Raising a hand that is up keeps its place.
- Someone with `mute_members` can lower anyone's hand, also of someone ranked higher. It isn't
  logged. The person's devices get `hand_lowered`, which says who did it.
- `break_minutes` is for how many full minutes the person has been on a break. The server
  counts them, so that everyone sees the same, whatever their clock says. Starting a break that
  is running does not start it anew.
- **The app mutes first:** it closes the microphone, says so with
  [`voice_state`](#muted-and-deafened), and then starts the break. The break shows only while the
  person is muted on all of their devices in the call. It ends for good when one of them says
  `"muted": false` for this channel, when it hasn't shown 5 seconds after it started, and when
  it hasn't shown for 30 seconds later on. A break that ended never comes back by itself.
- The server never turns a microphone on, and the app must not do so when a break ends.
- Both belong to the person, not to a device. They end when their last device leaves the call or
  loses the connection for good, which takes 30 seconds, and when this server restarts.
- They are in memory only, and never stored or logged. Any app can claim them.
- The answer to [joining the call](#calls) has `has_signs` set to `true`. Older servers leave it out, and
  the app then offers neither.

### The line on a voice channel

| Request | Body | Needs |
| --- | --- | --- |
| `PUT /channels/{channel}/call/line` | `text` | `speak`, and this device in the call |
| `DELETE /channels/{channel}/call/line` | | `manage_channels`, also from outside the call |

- One line says what the people in the call are doing right now, such as "last round", so that
  others know before they join. The [topic](#channels) is for what holds every day.
- `text` is up to 60 characters. The newest line replaces the one before, whoever wrote that. An
  empty one takes it away.
- During a [lockdown](#lockdown) that leaves writing to moderators, a line from anyone else answers
  `403` with the code `read_only`. An empty one still works.
- `presence` has it in `lines`, for everyone who sees the channel, within about a second. It
  says who wrote it.
- It stays when its writer leaves, and ends when the last person leaves the call. It also ends when
  this server restarts.
- It is in memory only, and never stored or logged. Like a topic, it can be read by whoever runs
  the server.
- The answer to [joining the call](#calls) has `has_line` set to `true`. Older servers leave it out, and
  the app then doesn't offer to write one.

### Knocking

Someone who can see a voice channel but can't get in can knock. Someone inside can then let
them in, for one visit.

| Request | Body | Needs |
| --- | --- | --- |
| `PUT /channels/{channel}/call/knock` | `message`? | `view_channel`, and one of the two cases below |
| `DELETE /channels/{channel}/call/knock` | | |
| `GET /channels/{channel}/call/knock` | | `view_channel` |
| `GET /channels/{channel}/call/knocks` | | This device in the call, `connect`, and not being a visitor |
| `POST /channels/{channel}/call/knocks/{user}/let-in` | | The same |

- **A full channel:** a [temporary channel](#temporary-channels) with no room, when the person
  has `connect` there. A visit lets them in although it is full.
- **A private channel:** one with `allows_visitors`, when the person lacks `connect` there. It
  does not work for someone in a timeout or [taken out](#moderating-a-call) of that call. Without
  the switch, the answer is `403`.
- `message` is one line of up to 100 characters. Only the people in the call get it, as `knock`.
  It is never stored or logged.
- During a [lockdown](#lockdown) that leaves writing to moderators, a `message` from anyone else
  answers `403` with the code `read_only`. A knock without one still works. People who knock are
  members already, so a pause of joining doesn't stop them.
- A knock waits for 2 minutes. An app counts down from `seconds_left` and then takes it away,
  because nothing is sent when the time is up. `GET` of the knocks lists who waits, for an app that has just
  joined or connected again.
- `GET` of the own knock is for an app that lost its connection while the person waited. It answers
  `let_in_by`, which is `null` while they wait, and `seconds_left`. Once the knock is over, or the
  person has joined, the answer is `404`.
- **"Not now" stays in the app.** It has no request, and nobody is told. A person whom everyone in
  the call [blocked](#whispers) gets the same answer as anyone else, and waits for
  the full 2 minutes.
- The first one who lets the person in counts, and the next one gets `409`. The person's devices
  get `knock_let_in`, and have 2 minutes to join. Everyone inside gets `knock_ended`, with
  `by`.
- `presence` shows `let_in_by` for a visitor, to everyone who sees the channel.

**A visit to a private channel is no permission.** It counts only for joining that call, staying
in it and getting its keys:

- The visitor can talk, and use their camera, if their roles allow that. They can't share a
  screen, watch one, whisper there, or let others in.
- It ends when the person's last device leaves the call. Coming back takes a new knock.
- It ends within about a second when the person is timed out, taken out, kicked or banned, or can
  no longer see the channel, and for every visitor when `allows_visitors` is turned off.
- It ends once nobody with `connect` of their own has been connected to the call for 30 seconds.
  Someone with a [guest pass](guests.md) doesn't count.
- It is only in memory, so a restart of this server ends it.
- Whenever it ends, the server takes the person out as it does with a removal: the others
  agree on new keys that the visitor doesn't get ([call keys](call-keys.md)).
- The log says who let whom in. It never has knocks, their words, or visits to a full channel.

### Recording

People record a call on their own device. This server only passes on the sign, with the
messages in [call-key-messages.md](call-key-messages.md#recording).

- `recording_allowed` in a server's settings starts as `true`. With `false`, this server
  refuses every new recording, and ends running ones within about a second. The app then
  does not offer it.
- It needs `record_calls` in the channel, which everyone has at first. Who loses it can't go
  on: the recording ends within about a second. The server's switch counts for everyone,
  whatever a role allows.
- `presence` says who records, with `recording`. Everyone who sees the channel gets that, so
  people know before they join.
- A changed app, or another program, can record without telling this server.
- Nothing about a recording is stored or logged.

### Away channel

A server can have a voice channel for people who are away. Set it with `away` in
`PATCH /servers/{server}`: `{ "channel_id": …, "minutes": … }`, or `null` to turn it off. It
starts turned off. `minutes` is from 5 to 1440, and the channel has to be a voice channel
that the person can see, that is not temporary, and that is not for [something broken](#something-broke).

The server only keeps this setting. Each person's own app does the rest, so that the server
never learns who talks or whether someone is at their computer:

- The app decides that the person is idle, and warns them shortly before `minutes` is over.
  It sends the server nothing about that.
- It then leaves its call and joins the away channel like any other, with the microphone off.
  It says why, and offers the way back.
- It moves only its own device, never the person's other ones. There is no request to move
  someone for being away, and no `call_moved` arrives, so that one always means a moderator.
- It stays where it is while it shares a screen or streams one, when the person lacks
  `connect` in the away channel, or when the call is in another server.

`GET /servers/{server}` gives `away` in the same form, or `null` when it is off. It is also
`null` for someone who cannot see the channel. Deleting the channel turns this off. The owner
and administrators then get `channel_id` as `null` with the old `minutes`, so that the
settings can say why.

### Whispers

Someone in a call can talk to only some of the people in voice channels of the same
server. [whisper-keys.md](whisper-keys.md) explains how, and
[call-key-messages.md](call-key-messages.md#whispers) has the messages.

| Request | Body |
| --- | --- |
| `POST /channels/{channel}/whisper` | |
| `GET /me/whispers` | |
| `PUT /me/whispers` | `on` |
| `PUT` or `DELETE /me/whispers/blocked/{user}` | |

- Whispering to a channel needs `whisper`, `view_channel`, `connect` and `speak` there. A role of the
  listener can say [who may whisper to them](#who-may-act-on-a-role-and-who-may-give-it).
  Whoever may `speak` has `whisper` too, until someone changes that.
- `POST /channels/{channel}/whisper` gives a token for
  [the extra connection](call-key-messages.md#the-extra-connection) to a channel that this
  device is not in. It returns `url`, `room` and `token`. It answers `409` while nobody
  there listens to this device, or when the device is in that channel's call.
- `GET /me/whispers` returns `on`, which starts as `true`, and `blocked`, the list of
  [blocked people](#blocked-people). `/me/whispers/blocked/{user}` is an older address for it. These
  hold for every server and every device of the person. A change reaches running whispers within
  about a second.
- Nobody is told that they are blocked, or that someone turned whispers off. To a speaker
  it looks as if the person were not there.
- A whisper connection never shows in `presence`. It does not count as being in the call.
- Blocking someone also ends a [friendship](#friends) with them.

## Friends

Two people who both agreed. Only they are told of it, or of a request.

| Request | Body |
| --- | --- |
| `GET /me/friends` | |
| `PUT` or `DELETE /me/friends/{user}` | |

- `GET` returns `friends`, `received` and `sent`, the newest first. `received` holds requests that
  wait for the person's answer. Each entry has the `id`, `username`, `display_name` and `picture`
  of the other person, `server_ids`, the servers both are in, and `since`, when they became
  friends or one of them asked. Without a server in common, `picture` is `null`.
- `PUT` asks someone, or accepts their request. It can be repeated. It answers `404` for someone
  who shares no server with the person, as for an account that never was, and `409` after the
  person blocked them, or with 1,000 friends or 100 requests of their own.
- `DELETE` ends the friendship, deletes the other's request, or takes back the person's own. It
  answers `204` also if there was none.
- **Whoever asked is not told that their request was deleted.** It stays in their `sent`, and
  asking again reaches nobody. The same holds for a request to someone who blocked them. The
  person who deleted it can still ask or accept later with `PUT`.
- A friendship that ends is gone from both lists, so the other person can notice that, also when
  the reason is a block.
- Friends can write to each other without a request, also when one of them chose "Nobody new". The
  [private messages](direct-messages.md#who-may-write-to-you) say more.
- Being friends gives no other access: who is online and what they play still comes with the
  `presence` of a server that both are in.
- Changes are limited to 30 at once, then one every 5 seconds.

## Games in common

The games that people let others compare with their own.
[Finding a game to play together](games-in-common.md) has the design.

| Request | Body |
| --- | --- |
| `GET /me/games` | |
| `PATCH /me/games` | `add` and `remove`, both optional |
| `DELETE /me/games` | |
| `POST /servers/{server}/games/compare` | `user_ids` |

- A person shares nothing until their app sends a game. **Send only games that the person chose to
  share.** `DELETE` forgets the whole list.
- `shares_games` in the person's own account says whether they share any. A server without it is too
  old to compare games.
- `PATCH` changes the list instead of replacing it, so that each device can add the games it
  knows. `add` holds games with a `name` and, if known, `steam_app`, Steam's number for the game.
  `remove` holds names. One request changes at most 1,000 games, and a list has at most 5,000. It
  answers `400` and changes nothing if that is too many, or if a name breaks the rules for a
  display name or has over 128 characters.
- Two games with a `steam_app` are the same if it is the same. One without joins the game that has
  its name, without capitals, spaces, punctuation and signs. Adding a game again changes how its name is written.
- `compare` takes up to 50 people and always counts the person too. It answers `409` if they share
  nothing themselves. `games` holds each game that at least two of them have, with its `name` and
  `user_ids`, those who have it. It leaves out `steam_app`, though it compares by it, so made-up
  entries can still find out who has a game on Steam. Those that most people have come first, and
  there are at most 1,000.
- `not_sharing` holds the others. It does not say why: they may share nothing, not be in this
  server, or have blocked the person, or been blocked by them.
- Changes are limited to 60 at once, then one every 2 seconds, and comparing to 10 at once, then
  one every 10 seconds.

## Live updates

Open a WebSocket at `/live` and send one message within 10 seconds:

```json
{ "type": "resume", "cursors": { "<server id>": 1042 }, "knows_messages_deleted": true }
```

An app that shows [guests](#guests) by their name and mark adds `"knows_guests": true`. Then nobody is warned that this
person's app doesn't.

A cursor is the `seq` of the last thing the app knows about in that server, either
from `GET /servers/{server}` or from the last live event. Servers without a cursor
start from now. `knows_messages_deleted` says that the app knows that event. Without it, the app gets
a `resync` instead. The server then sends:

| `type` | Meaning | What the app does |
| --- | --- | --- |
| `ready` | Updates have started, from `cursors` | Show that it is connected |
| `event` | Something changed in `server_id` | See below, then store `seq` |
| `resync` | Too much was missed, or an account was deleted | Load the server again, and any open channel |
| `joined` | The person joined `server_id` | Load it |
| `removed` | They left, or it was deleted | Forget it |
| `presence` | Who is `online` and in `calls` in `server_id` | Replace what it showed before |
| `talking` | Who is talking in the calls in `server_id` | Replace what it showed before. See [Talking](#talking) |
| `connections` | The ping and packet loss of people in the calls in `server_id`. Only for the owner and administrators | Replace what it showed before. See [Connections](#connections) |
| `poke` | `user_id`, called `user_name` and with that `username`, pokes the person from `server_id`, with a `message` that can be empty | Show it at once, with the username if it differs: others can take the same name. See [Pokes](#pokes) |
| `video`, `video_closed`, `video_clock` | How a video is that this device watches | See [Watching a video together](#watching-a-video-together) |
| `round_changed` | The `round` in the call in `channel_id` started, changed or ended | Replace what it showed before. See [Rounds](#rounds) |
| `prediction_changed` | The `prediction` in `channel_id` started, changed or ended | Replace what it showed before. See [Predictions](#predictions) |
| `event_notice` | Something about an event that the person comes to | Tell them. See [Notices about events](#notices-about-events) |
| `players_notice` | Something about a game that the person is in for | Tell them, with a button to join when it started. See [Notices about players](#notices-about-players) |
| `spot_notice` | A spot opened that the person stands by for | Tell them, with a button to take it. See [Spots](#spots) |
| `game_vote_notice` | The result of a vote on a game night, or a tie that the person decides | Tell them. See [Notices about votes on a game night](#notices-about-votes-on-a-game-night) |
| `event_reminder_changed` | Another device turned the reminder of `event_id` on or off | Load the events again |
| `dice_rolled` | Someone in the call in `channel_id` made this `roll` | Show it. See [Dice and turns](#dice-and-turns) |
| `table_changed` | The game master or the turns changed in the call in `channel_id` | Replace what it showed before |
| `waiting_list_changed` | The `waiting_list` of the call in `channel_id` as it is now, or `null` | Replace what it showed before. With `your_turn`, tell the person. See [Waiting list for a full team](#waiting-list-for-a-full-team) |
| `counters` | All `counters` of `channel_id` in `server_id` as they are now | Replace what it showed before. See [Counters](#counters) |
| `costs_changed` | Something changed in the [list of costs](#shared-costs) `list_id` | Load it again if it is shown, and the lists of the channel too. On a `404`, the person is not on it any more |
| `cost_list_asked` | Someone asked the person to join the list of costs `list_id` in `channel_id` in `server_id` | Load the lists of the channel again |
| `ai_questions` | All `questions` that wait for [the AI](#the-hosts-own-ai) in `channel_id` of `server_id` as they are now | Replace what it showed before |
| `sign_in_rests` | The [login service](#when-a-session-ends-or-rests) can't confirm this sign-in, and the session rests from `at` on | Say when, and offer to sign in anew |
| `picks_changed` | The list of who picks next in `channel_id` in `server_id` changed | Load it again if it is shown. See [Who picks next](#who-picks-next) |
| `health` | The `warnings` about the [machine](#health-of-the-machine). Only for accounts with `is_admin` | Replace what it knew before, and show each `id` once |
| `typing` | `user_id` is typing in `channel_id`, or stopped | See [Who is typing](#who-is-typing) |
| `stream_reactions` | People reacted to a stream that this device watches or sends | See [Reactions to a stream](#reactions-to-a-stream) |
| `channel_read` | Another device read `channel_id` up to `seq`, or [marked something as unread](#messages) there. Then `seq` is lower than before | Update its unread marks |
| `thread_read` | Another device read the thread `root_id` up to `seq` | The same |
| `thread_followed` | `following` changed for the thread `root_id` | Add or remove it |
| `call_camera_stopped`, `call_camera_allowed` | The same for their camera | Say who did it. Keep the camera off |
| `call_muted`, `call_unmuted` | `by` did this to the person in `channel_id` | Say who did it. Keep the microphone off |
| `call_removed`, `call_let_in` | `by` took them out of `channel_id`, or let them back in | Say who did it |
| `hand_lowered` | `by` lowered the hand that the person had [raised](#raised-hands-and-breaks) in `channel_id` | Say who did it |
| `knock` | `user_id` [knocks](#knocking) at the call of `channel_id` that this device is in, with `user_name`, `username`, `message`, which may be empty, and `seconds_left` | Show it, with a way to let them in |
| `knock_ended` | The knock of `user_id` at `channel_id` is over before its time. `by` let them in, or is `null` if they took it back or got in without help | Take it away. Ignore one that the app doesn't know |
| `knock_let_in` | `by` let this person into `channel_id`. They have `seconds_left` to join | Offer to join, with the microphone off |
| `call_moved` | `by` moved them from `channel_id` to `to_channel_id` | Say who did it, and join the other call with the microphone off |
| `notifications_changed` | Another device changed a notification setting | Load `GET /me/notifications` again |
| `settings_changed` | A device changed one of the [settings for all devices](#settings-for-all-devices) | Load `GET /me/settings` again |
| `reports_changed` | A report in `server_id` changed that the person may read. `is_new` is true for one that just came in | Load the list again if it is open. Say that there is a new report |
| `report_handled` | Something that the person reported in `server_id` was closed | Say so once, without an outcome |
| `stream_started` | Someone whom the person [follows](#following-someones-streams) started the stream `message_id` in `channel_id` of `server_id` | Load the message for the name and title, and show a notification |
| `badges_changed` | The person was given a badge in `server_id`, lost one, or answered on any device | Load [their badges](#badges) there again, and ask about each that is `waiting` |
| `later_changed` | The messages that the person keeps [for later](#for-later) changed, on any device | Load `GET /me/later` again |
| `shelf_changed` | Something that the person can see on the [game shelf](#game-shelf) of `server_id` changed | Load it again |
| `world_notices_changed` | There is something new about a [world](#shared-worlds) that the person has or had, or they saw it on any device | Load `GET /me/world-notices` again |
| `friends_changed` | A friend or a request came or went, on any device | Load `GET /me/friends` again |
| `welcome_seen` | The person saw the message of the day in `server_id`, or finished or skipped its welcome page, on any device | Load the [welcome](#welcome-page-and-message-of-the-day) of that server again |
| `catch_up_changed` | Something was ticked off in [Catch up](#catch-up), or that was taken back, on any device | Load it again if it is on the screen |
| `wall_news` | Someone put a picture of theirs on the [wall](#photo-wall), or another device showed that | Load `GET /me/wall` again |
| `task_given` | Someone gave the person the [task](#tasks) `task_id` in `channel_id` of `server_id` | Load it, and notify as for a mention |
| `joining_changed` | The person is on their way into `server_id`, and something about that changed | Load `GET /me/joining` again. See [Checks for new members](#checks-for-new-members) |
| `newcomers_changed` | Who waits to be let in to `server_id` changed. Only for those with `let_in_members` | Load them again. Tell the person if `is_new` is `true`, which is at most once an hour |
| `stand_ins_changed` | Something about a [stand-in](#a-stand-in-for-the-owner) in `server_id` concerns the person | Load `GET /me/stand-ins` again |
| `task_seen` | The task `task_id` is not new to the person any more | Take the notification away |
| `club_marked` | The person did something in the [game club](#game-clubs) `club_id` in `channel_id`, on any device | Load it again if it shows, and the messages of its talks |
| `incident_opened` | [Something broke](#something-broke) in `server_id`, and the person should know. It is `incident_id` in `channel_id` | Load it, and notify as for a mention |
| `incident_seen` | `incident_id` is not new to the person any more | Take the notification away |
| `match_ready` | The person can play match `number` of `tournament_id` in `channel_id` now. See [Tournaments](#tournaments) | Tell them, as their notification settings allow |
| `quoted` | Someone else saved the quote `quote_id`, about this person, in `server_id` | Tell them. See [Quotes](#quotes) |
| `quote_question` | Someone typed what this person said in `server_id`. The question has the id `question_id` | Ask them. See [Quotes](#quotes) |
| `quotes_changed` | Another device showed the new quotes in `server_id`, answered a question about one, or changed whether others may quote the person. Or a question was taken back | Load the server again |
| `whispers_changed` | Another device changed whose whispers the person accepts | Load `GET /me/whispers` again |
| `direct`, `blocks_changed` and others that start with `direct_` | Something about private messages. Only for a device that has sent key packages | See [their list](direct-message-interface.md#live-updates) |

| `kind` of event | Carries | What the app does |
| --- | --- | --- |
| `message_created`, `message_updated` | `message` as it is now | Show it. A deleted one has `deleted` set |
| `messages_deleted` | `channel_id`, `message_ids` (up to 500), `thread_root_ids` | Show each as deleted. `thread_root_ids` are the threads that some of them were replies in: load their counts again |
| `member_joined`, `member_left` | `user_id` | Update the member list. After `member_left`, also load the [events](#events), [tournaments](#tournaments) and [game clubs](#game-clubs) again: the person is in none of them any more |
| `tournament_changed` | `channel_id`, `tournament_id` | It was made, changed or deleted. Load it again if it shows |
| `club_changed` | `channel_id`, `club_id` | It was made, changed or ended, or its people went on. Load the [game club](#game-clubs) again if it shows |
| `decisions_changed` | `channel_id` | Load the [decisions](#decisions) again if those of the channel are shown |
| `task_changed` | `channel_id`, `task_id` | Load the [task](#tasks) again if the channel's tasks are shown |
| `incident_changed` | `channel_id`, `incident_id` | Load what [broke](#something-broke) again if the channel shows: its timeline, and who is in charge |
| `member_updated` | `user_id` | They have a new display name, look, picture, banner, join sound, status, `about` or [badge](#badges) that they show, or changed what they [can help with](#who-can-help-with-what). Load the members again, and their profile and the list of who can help if they are open |
| `server_updated`, `channels_changed`, `access_changed` | | Load the server again, and its events |
| `planned_events_changed` | | Load the [events](#events) again |
| `emoji_changed` | | Load the [emoji](#emoji) of the server again |
| `welcome_changed` | | Load the [welcome page and message of the day](#welcome-page-and-message-of-the-day) again |

- After losing the connection, connect again with the stored cursors. Nothing is
  missed for up to 7 days away. Wait a little longer after each failed attempt.
- `seq` skips numbers when something happens that the person may not see.
- The messages after `presence` in the first table have no number, and are not repeated
  after a lost connection. Load the server again to get the current unread state, and
  whether the person is muted or taken out. The server sends `resync` if it had to skip
  any.
- An event can arrive twice, so apply it by message id.
- Answer pings, which WebSocket libraries do by themselves. The server drops an app
  that is silent for 75 seconds.

`presence` always holds everything about its server, at most once a second:

```json
{
  "type": "presence",
  "server_id": "<server id>",
  "online": ["<user id>"],
  "calls": { "<channel id>": { "<user id>": { "sharing_screen": true, "muted": false, "being_removed": false, "priority": false, "recording": false, "watch_groups": ["<group id>"] } } },
  "lines": { "<channel id>": { "text": "Last round", "user_id": "<user id>" } },
  "streams": { "<channel id>": { "<stream id>": { "user_id": "<user id>", "watch_group": "<group id>" } } },
  "boards": { "<channel id>": { "id": "<board id>", "name": "Raid plan" } },
  "activities": { "<user id>": { "name": "Hollow Hills", "details": "Ranked", "state": "In the lobby", "party": [2, 4], "since": 1767000000 } },
  "idle": ["<user id>"],
  "splits": { "<channel id>": { "teams": ["<channel id>"], "is_ending": false, "waiting": ["<user id>"], "question": { "to_channel_id": "<channel id>", "by": "<user id>" } } },
  "shown_teams": { "<channel id>": { "by": "<user id>", "teams": [{ "name": "Team 1", "people": ["<user id>"] }] } },
  "timers": { "<channel id>": { "by": "<user id>", "name": "Round", "started_at": 1767000000000, "round_seconds": 900, "break_seconds": 300, "rounds": 4 } },
  "guests": { "<channel id>": { "<guest id>": { "name": "Gus", "guest_of": "<user id>", "may_speak": true, "expires_at": "2026-12-30T22:20:00Z" } } }
}
```

- After `ready`, take everyone to be away until the first one arrives.
- Channels without a call, or that the person cannot see, are left out.
- Someone is online while an app of theirs is connected. After a lost connection that
  can take 75 seconds to end.
- `sharing_screen` is true if any of the person's devices is sharing, also while nobody
  watches and so nothing is sent.
- `has_camera_on` is true if any of the person's devices has a [camera](#calls) on. It is left
  out otherwise. People outside the call can't get the picture.
- `watch_groups` has the group of each share that others can ask to watch. It is left out
  when there is none. It says nothing about who watches.
- `terminals` has the group of each [terminal](#the-connection-of-a-terminal) that others in the call can
  ask to watch. It is left out when there is none, and doesn't count for `sharing_screen`.
- `lines` has [what people in a call say they are doing](#the-line-on-a-voice-channel), and who
  wrote it. It is left out when there is none.
- `streams` has the streams that others can ask to watch, whether the person is in the call or
  not. It is left out when there are none. Only `calls` says who is in the call.
- `boards` has the open [whiteboard](#whiteboards) of each channel. It is left out when there are
  none.
- `activities` has [what people play](#what-someone-plays), if they want others to know. It is
  left out when there is none.
- `idle` has those who [use none of their devices](#using-no-device), if they want others to know.
  It is left out when there is nobody.
- `splits` has the voice channels that are split into [teams](#teams). `is_ending` is true once
  everyone was brought back. `waiting` has those who were asked and have not answered, and only
  people with `move_members` get it. `question` is what this person is asked. Both are left out
  when there is nothing in them, and so is `splits`.
- `shown_teams` has [teams that someone shows](#teams), only for people in that call.
- `timers` has the [timer](#timer) of a call, only for people in it. `name` is left out when it is
  empty, and `stopped` and `stopped_by` unless someone stopped it.
- `guests` says who in `calls` is a [guest](#guests), with the name they typed, who made their pass, whether
  it lets them speak and when it ends. It is left out when there is none. Guests are never in `online`. An older app
  finds no name for the id, and must show the person all the same.
- `muted` means muted by a moderator. `muted_by_game` means muted by the night of a game with
  [secret roles](#secret-roles), and is left out when it is not so. `camera_stopped` is the same for a camera, and is left out
  when it is not so.
- `self_muted` and `deafened` are there, and `true`, while the person closed their own
  microphone, or hears nothing of the call. See [Muted and deafened](#muted-and-deafened).
- `voice_effect` is there, and `true`, while an app of the person changes how they sound. It says nothing about
  how. See [Muted and deafened](#muted-and-deafened) too.
- `priority` means that the person is a [priority speaker](#priority-speakers) now.
- `raised_hand` and `break_minutes` are there while the person [raised a hand or takes a
  break](#raised-hands-and-breaks).
- `let_in_by` is there while the person is in the call only because someone [let them
  in](#knocking), and says who did.
- `recording` means that one of the person's devices [records the call](#recording), as its app
  says.
- `being_removed` means that the person has a device that may not be in the call any more,
  but may still hear it: the media server has not disconnected it, or the call's keys have
  not changed yet. This normally lasts a second or two. It lasts longer when the media
  server cannot be reached. Show "not yet removed" to moderators.
  If the Null9 server restarts while the media server is away, only people who still have
  the call's keys are marked, until the media server answers.
- A person with `being_removed` can have left the server already.
- This comes from the media server and is for the channel list only. During a call, the
  app shows who can listen from the call's own member list, as in
  [call-keys.md](call-keys.md).

### Muted and deafened

While a device is in a call, its app says over the same connection what the person closed:

```json
{ "type": "voice_state", "channel_id": "<channel id>", "muted": true, "deafened": false, "voice_effect": false }
```

- Send it on joining, with every change, and again after every `ready`. Send it with both set
  to `false` on leaving. The server keeps only the last one from each device.
- Someone who is deafened is muted too. Someone who may not speak counts as muted. A microphone
  that push to talk or voice activation closes does not.
- `voice_effect` is for a voice that is changed before it is encrypted. An app can leave it out, which counts as
  `false`. It never says which effect.
- The server passes it on in `presence` to everyone who can see the channel, for as long as
  this connection lasts and the device is in that call. Someone in the call on several devices
  is muted, or deafened, only if they are on all of them. They have a voice effect if one of them has.
- During a call, see by yourself whose microphone is closed, and show someone as deafened only
  if it is.
- The server keeps this in memory only. It is never stored or logged. Any app can claim it, so
  it does not prove that someone hears nothing. Nor does a missing `voice_effect` prove that a voice is
  someone's own, so an app must not let it decide anything, such as whether
  [a code can be confirmed](call-keys.md).

### What someone plays

If the person turned this on, their app says over the same connection which game they play:

```json
{ "type": "activity", "activity": { "name": "Hollow Hills", "details": "Ranked", "state": "In the lobby", "party": [2, 4], "since": 1767000000 } }
```

- Send it when it changes and after every `ready`, at most every 4 seconds. Send it with
  `activity` set to `null` when they stop, or turn this off. That always counts, however often
  something was sent before.
- `since` is when they started, in seconds since 1970. `party` is how many are in their group and
  how many fit, up to 100,000. `details`, `state` and `party` can be left out.
- Each text is one line of at most 128 characters, with the same rules as a display name. If one
  breaks them, the server shows nothing for that device. A `party` that makes no sense is left out.
- Everyone who shares a server with the person gets it in `presence`, for as long as this device is
  connected. If several devices say something, the newest counts.
- The server keeps this in memory, and never logs it. It stores the name only for people who joined in the
  [stats](#stats).
- Any app can claim any game. Show it as plain text, and never where people check who someone is.

### Using no device

If the person turned this on, their app says over the same connection when nobody has used its
device for 10 minutes, and when someone does again:

```json
{ "type": "idle", "idle": true }
```

- Send it when it changes, and again after every `ready` while it is `true`. `false` always counts,
  however often something was sent before.
- Everyone who shares a server with the person gets it in `presence`, once each of the person's
  `/live` connections says so. A device that says nothing counts as used.
- Show the person as away, unless their [status](#status) says something else. Never show since
  when, and never send how long it was.
- The server keeps this in memory only, for as long as this device is connected. It is never stored
  or logged.

### Watching a video together

Each app plays [its own copy](watch-together.md), and the server keeps the moment. `POST` starts a
video, paused at `position_ms`, or at 0 without one. It makes the same message as for a stream, with
`video_from` set to `youtube`, and the video's id is the id of that message. So a video is in the
lists of streams, and an app that doesn't know videos shows a stream with a chat and no picture.

A person has one video at a time, so a new one ends the one before. The server ends one when nobody
has watched it for a minute, or when the person who started it may not stream there any more. Being
muted is no reason. It forgets which video it was when it ends.

Over the live connection, an app says that it watches one, or stops:

```json
{ "type": "video_watch", "video_id": "<message id>" }
{ "type": "video_leave", "video_id": "<message id>" }
```

It needs `connect`. A connection watches one video at a time, and stops when it ends. After losing
it, send `video_watch` again. Everyone who watches gets this at the start and after each change:

```json
{
  "type": "video",
  "video_id": "<message id>",
  "channel_id": "<channel id>",
  "started_by": "<user id>",
  "youtube_id": "<11 characters>",
  "viewers_control": true,
  "playing": true,
  "position_ms": 95000,
  "moved_at": 1798624800000,
  "revision": 2,
  "changed_by": "<user id>",
  "viewers": ["<user id>"]
}
```

- `position_ms` is where the video was at `moved_at`, in milliseconds since 1970 on the server's
  clock. While `playing`, add the time since then.
- To compare clocks, send `{ "type": "video_clock", "sent": <any whole number> }`. The answer has the
  same `sent`, and the server's time as `now`. Do so a few times, and trust the fastest answer.
- `PUT /videos/{video}/playback` plays, pauses and skips for everyone, and answers with the new
  state. Send the `revision` that the change was made from. If it is not the newest, the answer
  is `409` with the code `stale`: show the new state, and don't send the change again.
- `changed_by` is who last did that, or who started the video. It is `null` after they deleted their
  account.
- While `viewers_control` is false, only the person who started it can use `playback`.
- `position_ms` is a whole number from 0 to 86,400,000, which is 24 hours. `youtube_id` is 11
  characters from `A` to `Z`, `a` to `z`, `0` to `9`, `-` and `_`. The server refuses anything else,
  and an app must check both again.
- `GET /videos/{video}` gives the same without `type`, also to someone who doesn't watch. It answers
  `404` once the video has ended.

`{ "type": "video_closed", "video_id": "<message id>", "reason": "over" }` says that this device
doesn't watch it, or not any more. The `reason` is `over` when it has ended, `not_allowed` when the
person may not watch it or there is none, and `try_again` when something failed or the app asked
too often.

### Who is typing

While someone writes, their app sends this over the same connection:

```json
{ "type": "typing", "channel_id": "<channel id>", "root_id": "<message id>", "typing": true }
```

- `root_id` is the message that started a thread, and is left out for the channel itself.
- Send it when they start, and again at most every 4 seconds while they go on. Send it once
  with `typing` set to `false` when they send the message, empty the box or go elsewhere.
- Never send anything about the text, not even its length.
- Send nothing if the person turned this off. Null9's app has a switch for it, for each device.
- The server passes it on, with their `user_id`, to everyone else who can see the channel. It
  keeps and logs nothing.
- It needs `send_messages`. In a voice channel it works only with the `root_id` of a stream,
  for its chat. Anything else is ignored without an answer.
- Stop showing someone after 8 seconds without news, or when their message arrives.

### Reactions to a stream

Someone who watches a [stream](streams.md#reactions) can send emoji that float over its picture for
everyone. Their app sends each one over the same connection:

```json
{ "type": "stream_reaction", "stream_id": "<message id>", "emoji": "🔥" }
```

For an emoji of the server, send its id as `custom_id`. `emoji` is not read then. Everyone who watches gets this,
and so does whoever streams:

```json
{ "type": "stream_reactions", "stream_id": "<message id>", "reactions": [
  { "emoji": "🔥", "count": 12 },
  { "emoji": ":party:", "custom_id": "<emoji id>", "count": 1 }
] }
```

- The server counts for a quarter of a second, and then tells everyone at once. So an app gets at
  most four of these a second for a stream, however many people press. One has at most 20 different
  emoji, and the server drops the rest.
- Nobody is told who sent one, not even whoever streams. The person who sent it gets it back like everyone else.
- Only a device in the [watch group](watch-keys.md) of the stream can send one, and it needs
  `add_reactions` in that channel. Anything else is ignored without an answer.
- A [guest](#guests) can watch, but neither sends reactions nor gets them. A [lockdown](#lockdown)
  that stops writing leaves them alone, like reactions to messages.
- The server keeps and logs nothing.
- An app shows its button only when `has_stream_reactions` is `true` in the details of the server.

| Close code | Meaning |
| --- | --- |
| 1012 | The server is restarting. Connect again |
| 1013 | Something failed. Connect again after a pause |
| 4000 | The first message was not a valid `resume` |
| 4001 | The session has ended. Sign in again |
| 4002 | The account was deleted |
| 4003 | The session [rests](#when-a-session-ends-or-rests). Keep the token, and try again later |

### The connection of a terminal

A [shared terminal](shared-terminal.md) has a connection of its own, so that a program that prints a
lot never holds up the keys of a call. Open a WebSocket at `/terminals/{group}/live`, with the id
of the terminal's [group](call-key-messages.md#sharing-a-terminal).

- **The sharer** opens it after `watch_started`, and sends each sealed message as one binary frame.
  It gets nothing back.
- **A viewer** opens it after `watch_ask`, or later. The first message comes once they are in the group. A
  viewer never sends anything: any frame but a ping, a pong or a close ends the connection.
- [Guests](#guests) watch at `/guest/terminals/{group}/live`, and can't share.
- Any other device gets `404`, as for a terminal that isn't there. So does a viewer whose
  `watch_ask` the server hasn't handled yet, so try again after a moment.
- The server takes only a sealed MLS message for this group. It passes it on, unchanged, to those
  who watch at that moment, if it was sealed for the newest epoch. It drops one for another epoch
  without a word. It can't read any of them, and keeps and logs nothing.
- **Limits:** 61 KB for a message, which is 60 KB of content and what sealing adds. A device can send
  600 KB at once and then 50 KB a second, and each message counts as at least 2 KB. If it sends more,
  the server reads more slowly. So send only the newest state, and wait while the connection is full.
- For each viewer, up to 8 messages wait. A viewer who is slower misses some, which the number in
  the next message shows. The others get all of them.
- A new connection of the same device takes the place of the old one.
- It ends when the device leaves the group, asks to watch again, or loses the right to it. The
  reason comes over `/live`, as `watch_ended`. It doesn't make anyone online.

| Close code | Meaning |
| --- | --- |
| 1000 | The device has no part in this terminal any more, or has a newer connection for it |
| 4003 | The session rests, or the guest pass has ended |
| 4004 | It sent something that it may not send |
| Others | As for `/live` |

### Talking

While a device is in a call, its app says over the same connection when the others in that
call start and stop hearing its microphone:

```json
{ "type": "talking", "channel_id": "<channel id>", "talking": true }
```

- Say it again every few seconds for as long as it goes on. The server forgets it after 10
  seconds, when the live connection ends, and once the device is no longer in the call.
- The server ignores it from a device that is not in that call, and shows nothing for someone
  who is muted by a moderator or being removed. There is no answer. Someone who says it more
  than 5 times a second for long is not heard.
- Never say it about a whisper, or while the microphone is muted or closed. It says nothing
  about loudness.

The server tells everyone who can see the channel, in the call or not:

```json
{
  "type": "talking",
  "server_id": "<server id>",
  "channels": { "<channel id>": ["<user id>"] }
}
```

- It always holds everyone who is talking in that server, at most 4 times a second, and only
  when something changed. Channels that the person cannot see are left out.
- After `ready`, take nobody to be talking until the first one arrives. While nobody talks,
  none arrives.
- For the call that the app is in, use its own measurement instead.
- The server keeps this in memory only. It is never stored or logged.

### Connections

While a device is in a call, its app says over the same connection how its own way to the media
server does:

```json
{
  "type": "connection",
  "channel_id": "<channel id>",
  "ping": 40,
  "lost_sent": 1,
  "lost_received": 0
}
```

- `ping` is in milliseconds, there and back. Round it to 10, and send at least 10, because an
  exact one hints at how far away someone is. The server rounds it again.
- The other two are the part of the voice that got lost lately, in whole percents: what this
  person says, and what they hear. Leave out what is not known, as while nobody talks.
- Say it every 5 seconds. The server forgets it after 15 seconds, when the live connection ends,
  and once the device is no longer in the call.
- The server ignores it from a device that is not in that call, without an answer. It takes at
  most a minute of `ping` and a loss of 100.
- Send nothing else, such as a network address.

The server tells the owner of the server and everyone with the `administrator` permission, and
nobody else, not even the person themselves:

```json
{
  "type": "connections",
  "server_id": "<server id>",
  "channels": {
    "<channel id>": { "<user id>": { "ping": 40, "lost_sent": 1, "lost_received": 0 } }
  }
}
```

- It always holds everyone in a call in that server whose app said something, at most every 2
  seconds, and only when something changed. For someone with two devices in a call, each number
  is the worse of the two.
- Any app can claim any numbers, so they are a help and no proof.
- The server keeps this in memory only. It is never stored or logged.

## Limits

| What | Limit |
| --- | --- |
| Failed sign-ins from one address for one username | 10, then 1 a minute |
| Failed sign-ins from one address | 50, then 1 every 5 seconds |
| Reading `about` or looking at a guest pass from one address, and anything under `/takeover`, together | 60, then 1 a second |
| Wrong passwords and second steps for letting a spare take over, for one username from any address | 5, then 1 every 12 minutes |
| Sign-ins in the browser started from one address | 20, then 1 every 3 minutes |
| Sign-ins in the browser that failed when the app handed them in, from one address | 20, then 1 a minute |
| Messages of the login service that someone signed out, from one address | 200, then 2 a second |
| Registrations, tries at `setup`, uses of a guest pass and wrong codes for one, from one address, together | 20, then 1 a minute |
| Guest passes open on one server | 50 |
| Guests in one call | 10 |
| Requests by one person | 200, then 20 a second |
| New display names by one person | 10, then 1 a minute |
| Messages and edits by one person, private ones too, days added for [celebrations](#celebrations), and changes to tournaments and [news of games](#news-of-games) | 20, then 2 a second |
| Reactions, pins, pictures on the wall, decisions, votes, answers about free times and to games, changes to their spots and saved sets by one person, together | 20, then 1 a second |
| Previews of links added by one person | 20, then 1 every 2 seconds |
| Tasks made or changed by one person | 20, then 1 every 2 seconds |
| Times that one person says that [something broke](#something-broke) | 3, then 1 every 10 minutes |
| Changes to what broke by one person, with its timeline | 20, then 1 every 2 seconds |
| Events planned or changed by one person | 10, then 1 every 20 seconds |
| Answers to events, and reminders turned on or off, by one person | 20, then 1 every 2 seconds |
| Game clubs started, changed or ended by one person | 10, then 1 every 20 seconds |
| Joining and leaving game clubs, finishing parts and opening talks by one person, together | 40, then 1 a second |
| Changes to counters by one person, to what their stream shows of them, and to the list of who picks next, together | 20, then 2 a second |
| Changes to [shared costs](#shared-costs) by one person. Leaving, taking someone off and deleting a list always work | 30, then 1 every 2 seconds |
| Badges made, changed, given, shown or hidden by one person. Taking away and giving back always work | 30, then 1 every 5 seconds |
| Quotes saved or typed by one person, together | 10, then 1 every 20 seconds |
| Pokes by one person | 10, then 1 every 5 seconds |
| Rounds, predictions and waiting lists started by one person, together | 5, then 1 every 20 seconds |
| Answers to rounds, spins, moves in games, guesses, closing or settling predictions, and changes to a waiting list by one person, together | 20, then 1 a second |
| Pokes from one person to another | 3, then 1 every 20 seconds |
| Dice rolled by one person | 30, then 1 a second |
| Changes to the game master and the turns by one person | 30, then 1 a second |
| News about typing from one device | 10, then 1 a second |
| Watching a video, leaving it and comparing clocks, from one device, together | 30, then 1 a second |
| Playing, pausing and skipping videos, and changing who may, by one person, together | 20, then 1 a second |
| Changes on whiteboards by one person | 100, then 10 a second. A large one counts as more: once more for every 2,000 points and characters, with 20 added for each shape, or for every 500 shapes that are taken away |
| Points shown while drawing, from one device. Each message counts as 5 more | 3,000, then 500 a second |
| Reactions to streams from one person | 5, then 3 a second |
| News about games from one device | 5, then 1 every 4 seconds |
| Reports by one person | 10, then 1 every 5 minutes |
| Reports by one person with one of the two most serious reasons, counted apart | 10, then 1 every 5 minutes |
| News about its connection from one device | 5, then 1 every 2 seconds |
| News that nobody uses a device, from one device | 5, then 1 every 10 seconds |
| New statuses by one person. Removing one always works | 10, then 1 every 20 seconds |
| Pictures sent by one person for the backgrounds of channels | 10, then 1 a minute |
| Emoji and GIFs added by one person, together | 50, then 1 every 10 seconds |
| Changes to the game shelf and its worlds by one person, with taking them and giving them back | 30, then 1 every 2 seconds |
| Searches, with filtered lists of files and links, and questions about who could read a section, by one person | 10, then 1 a second |
| Questions to the AI by one person | 20 an hour, and one waiting |
| Questions to the AI on the whole machine | One at a time, and 20 waiting |
| Files announced and GIFs sent by one person, and words given for pictures, together | 50, then 1 a second |
| Temporary channels made or changed by one person | 10, then 1 a minute |
| Splitting a call or bringing everyone back, by one person | 10, then 1 every 20 seconds |
| Teams shown, or answers to being asked, by one person | 20, then 1 every 2 seconds |
| Moving in, by one person | 5, then 1 a minute |
| Raised hands and breaks started by one person, together | 10, then 1 every 5 seconds |
| Lines on voice channels written by one person | 5, then 1 every 10 seconds |
| Knocks by one person | 3, then 1 a minute |
| Choices on welcome pages by one person | 10, then 3 a minute |
| Call key messages from one device | 60, then 5 a second |
| Joining a call, or reporting a problem with its keys, from one device | 10, then 1 every 10 seconds |
| Whisper messages from one device | 200, then 5 a second |
| Starting a whisper group, choosing its listeners, or reporting a problem with it, from one device | 30, then 1 every 5 seconds |
| Sound checks by one person | 10, then one every 30 seconds |
| Upload tests by one person | 12 MB, then 50 KB a second |
| Upload tests on the whole server | 40 MB, then 2 MB a second |
| Live connections by one person | 20, and 20 more for whiteboards |
| Members asked to be a stand-in by one person. Only questions that were asked count | 5, then 1 every 5 hours |
| Private conversations made by one person | 20, then 1 every 5 minutes |
| Everything else about private messages | See [their limits](direct-message-interface.md#limits) |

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
| `NULL9_MAX_EMOJI_MB` | Space for the [emoji](#emoji) of each server, in MB. 50 unless set |
| `NULL9_MAX_GIFS_MB` | Space for the [GIFs](#gifs) of each server, in MB. 500 unless set. It comes on top of the space for files |
| `NULL9_DATABASE_DISK` | A folder on the disk that holds the database, to [warn](#health-of-the-machine) before that is full. The server only asks how full it is |
| `NULL9_UPLOAD_MBPS` | How much the line can send, in Mbit/s, to warn before it is full. Without it, there is no such warning |
| `NULL9_HOST_NAME` | Who runs the server, up to 60 characters. **Anyone can read it** |
| `NULL9_HOST_CONTACT` | How to reach them, up to 200 characters. **Anyone can read it** |
| `NULL9_BACKUP_STATUS` | Folder where the [nightly backups](self-hosting.md#back-up-every-night) say how they went, to [warn](#nightly-backups) the host. Without it, they count as off |
| `NULL9_UPDATE_DIR` | Folder shared with the helper for [updates from the app](self-hosting.md#update-from-the-app). They are off without it |
| `NULL9_GAMES_DIR` | Folder shared with the program for [game servers](self-hosting.md#show-your-game-servers). They are off without it |
| `NULL9_SETUP_CODE` | A random code of 16 characters or more, which the app asks for to make the first account. Without it, only `create-admin` can make that |
| `NULL9_TWO_FACTOR_KEY` | 64 random hexadecimal digits, such as from `openssl rand -hex 32`. Encrypts the keys of authenticator apps in the database. Without it, nobody can turn on two-factor sign-in. It also encrypts what the sessions of tied accounts are renewed with. After a change, people who have two-factor sign-in need a recovery code |
| `NULL9_DOMAIN` | The domain name at which apps find this server, such as `voice.example`. [Security keys](#security-keys) are bound to it. Without it, nobody can use one |
| `NULL9_GUESTS` | `off` turns [guests](#guests) off and ends the passes that are open. `on` unless set |
| `NULL9_TIME_ZONE` | Whose clock says when a [day begins](self-hosting.md#set-the-clock) and when [days are celebrated](#celebrations), such as `Europe/Berlin`. `UTC` unless set |
| `NULL9_LOGIN_SERVICE` | The address (issuer) of the [host's own login service](#the-hosts-own-login-service), with `https://`. It needs the next two, `NULL9_ADDRESS` and `NULL9_TWO_FACTOR_KEY` too, and stays off until `test-own-login` worked |
| `NULL9_LOGIN_CLIENT_ID`, `NULL9_LOGIN_CLIENT_SECRET` | What that service calls this server, and the secret for it |
| `NULL9_LOGIN_CA` | The certificate authority to trust for that service, in the PEM format, if its certificate is not from a public one |
| `NULL9_LOGIN_NEW_PEOPLE` | `everyone` lets anyone from that service make an account without an invite. `invited` unless set |
| `NULL9_ADDRESS` | Where browsers find this server, such as `https://voice.example`. The login service sends them back there |
| `NULL9_YOUNGEST_AGE` | The youngest age that the app states, from 1 to 99. 16 unless set |
| `NULL9_PRIVACY_URL` | Web address of the host's privacy notice, starting with `https://` |
| `NULL9_AI_URL`, `NULL9_AI_MODEL` | Where [the host's own AI](#the-hosts-own-ai) is, such as `http://127.0.0.1:11434`, and the name of the model there. Both or neither. Only private addresses work. `/v1/chat/completions` is added to an address without a path |
| `NULL9_AI_NAME` | What members read about the model, up to 60 characters. The name of the model unless set |
| `NULL9_AI_KEY` | The key of that program, if it wants one |
| `NULL9_AI` | `off` turns the AI off for the whole machine. `on` unless set |
| `NULL9_GAME_NEWS` | `on` lets the server ask Steam for [news of games](#news-of-games). `off` unless set. Where it asks can't be changed |
| `NULL9_MACHINE_NUMBER` | The number of this machine, if the group has [several](#several-machines). The first one has 1. The three settings after this go with it |
| `NULL9_SPARE_KEY` | 64 random hexadecimal digits, the same on each machine. Signs who is in charge |
| `NULL9_SPARE_DIR` | A folder on this machine where the server keeps who is in charge. It must be outside the database and in no backup, or an old one could set it back. If a record lies there and one of the other three settings is missing, the server doesn't start |
| `NULL9_MACHINES` | A JSON file with `group`, a random UUID, and `machines`. Each has a `number`, the `address` for apps, and for the other machines `ask`, where this server reaches them through an encrypted tunnel, such as `http://spare-way:9002`. A machine with `"moved": true` has no `ask`, and only its records count. The server reads the file again each time |
| `NULL9_MOVE_ROOTS` | A file with certificates in PEM, to trust besides the usual ones when a server that moved asks the old machine. Only for a host with a certificate authority of their own |
| `LIVEKIT_PUBLIC_URL` | Where apps reach the LiveKit of this machine, such as `wss://voice.example`. It doesn't have to be `NULL9_DOMAIN`, which stays the same on a spare |
| `LIVEKIT_URL` | Where this server reaches LiveKit. `http://127.0.0.1:7880` unless set. Not encrypted, so use only the same machine or a private network |
| `NULL9_CALL_SIGNING_KEY` | 64 random hexadecimal digits, such as from `openssl rand -hex 32`. Signs what the server asks of the people in a call, and cannot decrypt anything. Without it, apps cannot agree on call keys. Changing it ends calls |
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

These commands work on the machine itself. `create-admin` makes an account that can create
servers. The first two read the password from standard input:

```sh
null9-server create-admin ann
null9-server reset-password ann
null9-server turn-off-two-factor ann
null9-server delete-account ann --give-servers-to ben
null9-server give-server Home ben
null9-server sign-record-again
null9-server take-over --main-is-off
null9-server standing
null9-server newest-migration
null9-server sign-move 2
null9-server keep-record
null9-server arrive 1 https://voice.example 203.0.113.5:443
null9-server who-answers
null9-server open-door --word 12ab-34cd
null9-server take-back --new-was-opened
null9-server test-own-login
null9-server untie-all
null9-server check-game-servers game-servers.conf
null9-server healthcheck
null9-server check-backups
```

`reset-password` leaves two-factor sign-in on. `turn-off-two-factor` is for someone who has lost
their authenticator app or security keys, and their recovery codes. For a tied account, `reset-password` also takes off the tie.

`test-own-login` goes through the [login service](self-hosting.md#sign-in-with-your-own-login-service) with a test person, and turns it on if everything worked. The server has to run
meanwhile. `untie-all` is for a new login service: it asks once more, ends all sessions of tied accounts, and shows a code for each.

`give-server` gives a server to another member, for when its owner is gone and picked no [stand-in](#a-stand-in-for-the-owner), or an
account was stolen. It takes the name of the server, or its id if several have that name. It shows what it will do and reads the
name once more to confirm. It ends the stand-in and any way back, and everyone there reads that the host did it.

`delete-account` shows what will go and reads the username once more to confirm. Without
`--give-servers-to`, it refuses while the person owns a server. The new owner must be a
member of all of them.

`check-game-servers` asks the game servers in that list once. `ask-game-servers` with the list and a folder
goes on asking them, and leaves the answers in that folder. Neither needs the database.

`take-over` lets a spare [take over](#several-machines), also with an old copy. It needs no account, and asks the server that
runs on the same machine. Without `--main-is-off`, it only does so if the main answers and stops first. If the copy is more than an hour old,
everyone has to sign in again.

`sign-record-again` is for `deploy/spare.sh`. It reads a new `NULL9_SPARE_KEY` from standard input and signs the
record of who is in charge with it, while the server is stopped.

The ones from `standing` to `take-back` are for `deploy/move.sh`, which asks the host what they need to know. Each of them
says in `null9-server --help` what it does. None can be reached over the network.

`check-backups` runs until it is stopped, next to the [nightly backups](self-hosting.md#back-up-every-night). When a
backup was restored into the database that `DATABASE_URL` names and a table `backup_check.answer` is there, it
starts the server on that database for a moment. It then writes `ok`, `failed`, or `older` if the
database is from a newer version. Never point it at the real database.

`GET /healthz` answers `200` when the server and its database work. While another machine is in charge, it says only that
the server runs.
