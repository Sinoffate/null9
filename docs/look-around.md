# Looking around in a copy before an update

How a host can look at a new version with their own server's data, before anyone else notices anything, and without a second door to that data. This is the security design for step 2 of "Try an update first" in the
[plan for everyday tools](plans/everyday-tools-and-moving.md#try-an-update-first). **Nothing of it is built or tried.** Step 1, which only checks that the new version [starts on a copy](decisions/0012-server-updates-from-the-app.md#trying-it-on-a-copy), is built. If that turns out to be enough, this is not built.
[Decision 0028](decisions/0028-look-at-a-copy-through-the-real-server.md) has the choice behind it. It builds on [updates from the app](decisions/0012-server-updates-from-the-app.md).

| Word | Meaning |
| --- | --- |
| **Real server** | The one that everyone uses, in the version from before |
| **Copy** | The new version on a copy of the data, for two hours |
| **Helper** | The program beside the server that installs updates |

## The idea

**The copy can't be reached from anywhere, and reaches nothing.** It has no network at all, only a socket in a folder that it shares with the real server. The host's app asks the real server, as always. That one checks who asks, and passes the question on.

So there is no second address, port, sign-in or certificate. Nobody but the person who started it can talk to the new version, not even to be refused. And [security keys](security-model.md#security-keys) work, because the host confirms at the real server.

## What can go wrong

| Danger | Answer |
| --- | --- |
| The new version has a hole, and stands on the internet with real data | [It doesn't stand there](#how-the-host-gets-in). Only the real server reaches it |
| The copy sends notices, asks an AI, or opens a call | [No network](#the-copy), and none of the keys for it |
| The host sees what they may not see on the real server | [The copy knows who asks](#how-the-host-gets-in), and the same permissions hold |
| Someone who took over the Null9 server gets more through the helper | [The request still says nothing](#starting-and-ending) |
| The copy stays behind on the disk | [Three things end it](#starting-and-ending), each on its own |
| The app mixes up the two, and people miss messages | [The app keeps nothing of the copy](#in-the-app) |

## Starting and ending

- **Who may:** accounts that can create servers, as for an update. The app asks for the password and the second step again, with a purpose of its own. A yes for looking around can't start an update, and the other way round.
- **The request stays empty.** The server can leave three empty files for the helper now: `now` for an update, `look`, and `stop`. No version, no account, no address. The helper takes the newest signed version, by [its rules](decisions/0012-server-updates-from-the-app.md#what-the-helper-trusts).
- One copy at a time, and never while an update runs. The helper starts at most three a day, also if the Null9 server asks more often.
- **What ends it:** the host's "Stop", two hours after it opened, or an update. The real server also stops passing anything on when that sign-in ends or the person may not host any more, and asks the helper to stop.
- **The two hours don't depend on one program.** The helper counts them, and so do both containers of the copy, with a clock that nobody can set. The one with the database deletes its data when it ends. If the machine restarts, the copy doesn't: Docker is told not to start it again.
- **If the real server restarts,** it no longer knows who started the copy. So it passes on nothing, and asks the helper to stop.
- **Whatever is left is deleted when the helper starts,** and when the host turns the helper off.
- **"Switch over" installs exactly the version that the host looked at,** not one that came out since. The helper keeps it for that, and checks it again. If there is a newer one, the app says so.

## The copy

- **Two containers,** the new Null9 server and a PostgreSQL of its own, without network, without rights, with a user of their own and a read-only system. They get a limit for memory and processor, so that calls on the real server don't suffer.
- **The helper starts them from the signed version's image.** How the two are locked in stands in the helper, and no version can change it.
- **It gets no secrets.** Not `two-factor-key`, `link-key`, `spare-key`, `call-signing-key`, the keys of the media server, the client secret of a login service with the key for its renewal tokens, or the key for the host's AI. Nor `settings.env`, which can hold more. It gets the server's name and who runs it, one by one.
- **It is never in charge.** On a server with [spares](spare-server.md), the copy knows nothing of that, so it signs no record.
- **Shared files** are mounted so that it can only read them.
- **The data is made for this,** and isn't what step 1 used. Step 1 needs everything, or it wouldn't find what breaks, but nobody ever sees it. For looking around, this stays out:

| Left out | Why |
| --- | --- |
| Sign-ins, passwords, second steps, security keys, recovery codes | Nobody signs in to the copy |
| All `direct_` tables, `conversations`, `conversation_people`, and the rows of `files` that belong to a conversation | Who writes with whom is private too. A second server that answers for them would confuse the apps |
| Friends, blocks, and what people set only for themselves | Nobody else sees these on the real server, so nothing is missing |
| `call_groups`, guests and their passes, invites | Nobody can come in |
| Addresses for notices to phones, links to other servers, tokens of any kind | It must not be able to act for anyone |

- **Tables and columns are sorted by hand,** and the list names what may go in: each table, and each of its columns. For a table with private rows, it names the column that marks them, such as `conversation_id` in `files`. Rows in which that column is filled stay out. **Everything that isn't in the list stays out.** So a new column with a secret, in a table that was sorted long ago, doesn't slip in.
  A column that stays out is empty or has its default. **Where the database allows neither, the helper puts in the same fixed text or zero for everyone.** `users.password_hash` gets `-`, which is no hash, so no password fits it. If that isn't possible either, for example because each value has to be different, a test fails before the version is released. The list comes with the version that runs now, in `deploy/`, because the copy is made from its tables. The helper reads only names of tables and columns from it, never a rule or a command. A table or column that nobody sorted, one way or the other, makes a test fail.
- **After the changes to the database, the copy only gets a role that can read.** So a mistake in the new version changes nothing, whatever address someone finds.
- What people delete on the real server stays in the copy until it ends, for two hours at most. The page before starting says so, and [children's privacy](childrens-privacy.md) has to when it is built.

## How the host gets in

1. The helper makes the copy and waits until it is well. The status says so.
2. The host's app asks the real server at `/api/look/...`. **Only the sign-in that started it** may, not another device of the same person and not another host.
3. The real server checks that sign-in and the right to host **for each request,** and then passes it on through the socket, with the id of the account. It passes on `GET` only, and of what the app sent only the path, the query and the part of a file that is wanted. **Never the sign-in token.**
4. The copy believes that id, because nobody else reaches the socket. It has no other way to say who someone is. **In this mode it takes no token, and has no sign-in, no registration and no setup.**
5. **It answers with that person's permissions,** by the same code as always. A channel that the host can't see on the real server isn't there, and `GET` addresses for hosts only work as on the real one.
6. It answers from **a list of addresses** that only read. Everything else says "This is a copy". A new address is not in the list until someone puts it there.
7. The real server gives back the status, the contents and their kind, and no other header. It waits 30 seconds at most, and for shared files it sets [the same rules as for its own](security-model.md). It never reads what comes back.

There are no live updates. The app loads again when the host asks for it.

The folder with the socket is shared by these two alone. The web proxy doesn't have it.

## In the app

- **A frame around everything, all the time:** "This is a copy with version 0.6.0. Nobody sees what you do here." With "Stop" and "Switch over".
- **It keeps nothing.** All of it is in memory, apart from the real server's data, and goes with the window. No reading positions, no search index, no pictures on the disk.
- **It takes nothing over from the copy:** no list of spares and no takeover record, no `about`, no notices, no themes or sounds.
- **It tells it nothing:** no device, no keys, no key packages, no status.
- What can't work is gray and says why: writing, calls, private messages.
- A link to a message opens in the copy only if it was pressed there.
- A look at the new version of the **server** isn't one at a new app. The page says so.

## What this does not stop

- **A harmful version that we signed.** The copy is locked in, but the update after it isn't. See [what the helper doesn't stop](decisions/0012-server-updates-from-the-app.md#what-this-does-not-stop).
- **Someone who took over the real server** can claim to be anyone at the copy. They have the same data already, and more.
- **Someone with the host's password and second step** sees what the host sees, as today.
- **A new version that shows more than it should.** The host may see that in the copy. It is one of the things that looking around can find.
- **Load.** Making a copy reads the whole database once. The limits only hold afterwards.

## What the code must do

1. The copy and its database have no network. A test looks from inside for any way out, also to `127.0.0.1` of the machine.
2. The new files for the helper are empty, and it never opens them.
3. The real server checks the sign-in and the right to host for each request, and passes on no token.
4. The mode for looking is chosen when the program starts, from the helper. No request can turn it on or off. **Without it, the server never believes an account id from outside.**
5. The mode refuses to start with a secret, a media server or an address to listen on.
6. The role of the copy's server can only read.
7. Logs of the copy hold no contents and go with it.
8. Every change to the helper needs a security review, as always.

## How it is tested

1. From the internet and from the machine itself, nothing answers but the real server. From inside the copy, no address can be reached.
2. The helper, the machine or the copy's program stops at every step. Afterwards nothing of the copy runs, and nothing is on the disk once the helper has started again.
3. After two hours the copy and its data are gone, also with the helper stopped, and with the machine's clock set back.
4. A host without the right to see one channel doesn't find it in the copy: not in the list, in search, in files or by its id.
5. Another sign-in of the same host, another host, a member and a stranger get nothing from `/api/look/`. So does the host after losing that right, or after signing out.
6. A list of all addresses, taken from the code: each that isn't in the list to read is refused, with every method. Afterwards the copy's database is unchanged.
7. All tables and columns, taken from the database, are sorted. A made-up new table, and a new column in an old one, stay out, and the copy starts all the same. Every account in it has the same `password_hash`, and it fits no password. The copy is searched for password hashes, tokens, the contents of `direct_` tables, the ids of conversations and of their files, and who is in them. There are none.
8. The real server with a made-up copy behind it, which sends strange headers, a redirect, an endless answer and none at all: the app and the real server stay well.
9. The normal server, asked with the header that names an account, takes no notice of it.
10. After looking around, the app's own files are the same as before, and the real server has the same reading positions and devices.
11. A newer version comes out in between. "Switch over" installs the one that was looked at.
12. A call on the real server goes on while a copy is made and used, and packet loss and delay stay the same.
