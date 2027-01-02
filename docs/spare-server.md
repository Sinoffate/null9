# A spare server

How a second machine follows a Null9 server all the time and can take its place, without two servers ever running side by side for long, and without
bringing back someone who was removed. This is the security design for "A spare server" in the
[plan for chat and hosting](plans/chat-and-hosting.md). **Adding a spare, copying and removing it are built,** in [`deploy/spare.sh`](../deploy/spare.sh). So is [taking over](#taking-over). The part in the app is
still a plan, and so is taking over by itself. The [guide](self-hosting.md#keep-a-copy-on-a-second-machine) is for hosts. A [trial](https://github.com/Sinoffate/null9/issues/619#issuecomment-8221687780) on one computer tried the copying, the tunnel and
taking over, and this design follows what it found.
[Decision 0022](decisions/0022-spare-server-with-one-in-charge.md) has the choice behind it. Read
[run your own server](self-hosting.md) first.

| Word | Meaning |
| --- | --- |
| **Main** | The machine in charge. Only it takes changes |
| **Spare** | A machine with a copy, which waits. There can be several |
| **Term** | A number that goes up by one with each takeover |

## What can go wrong

| Danger | Answer |
| --- | --- |
| Someone attaches a spare of their own and gets everything | [Only by hand on both machines](#adding-a-spare), never from the app or over the server's interface |
| Someone reads the copy on its way | [An encrypted tunnel](#the-way-between-the-machines), inside a private network |
| Both machines think that they are in charge | [Terms with a signature](#one-in-charge) |
| A ban or a sign-out from the last seconds is lost | [The moderator is told](#removals-that-were-not-copied-yet), and old copies end all sign-ins |
| An old call group lets a removed person hear again | Calls end, and [saved groups are deleted](#before-the-door-opens) before the spare serves |
| Apps silently miss messages, because numbers are given out twice | [New numbers](#before-the-door-opens), and everything is loaded again |
| The app is led to a wrong server | [It goes only to addresses it already knows](#how-apps-find-the-one-in-charge) |
| Deleted things live on in the copy | They go within a minute. [A spare that is away](#a-spare-that-is-away) is thrown off after 7 days |

**Whoever has the spare has everything that the server can read:** messages in channels, files, password hashes, and the keys of authenticator apps. Like the main, it can't hear calls or read private
messages. The guide says this first, and advises an encrypted disk if the machine stands in someone else's home. The page about who runs the server says how many spares there are, so
members know that there are copies.

## Adding a spare

- **Only with commands on the two machines,** `spare.sh add` on the main and `spare.sh join` on the spare, as root. The Null9 server has no address for it and the app no button. So someone who takes over an administrator's account,
  or the Null9 server itself, can't make it copy everything to them this way.
- `add` prints a code for one use within 15 minutes. It holds the main's private address, the fingerprint of its certificate and a secret. The secret is a key for the tunnel, made for this one time, so it is never sent, and nobody without it gets past the tunnel. It can't be guessed, so wrong tries are not counted: otherwise any device in the private network could end a code. `join` makes the spare's own key, which never leaves it. Both machines then
  show the fingerprint of the spare's certificate, and the main notes it **only after a yes there**. So a code that leaked is not enough. From then on both sides accept only the certificate they noted.
- The spare also says where the others and apps find it: its private address and a public name of its own. The main shows both before the yes, and the database names them to all machines. So only the host can add an address.
- `spare.sh remove` on the main ends it: the certificate is refused, connections that are open are cut, and the database drops the spare's place. It then makes a new `spare-key`, signs the record of who is in charge with that, and makes a new `two-factor-key`, and seals the stored keys of authenticator apps with that. The same key seals the renewal tokens of a [login service](own-login.md), so they get the new one in the same step. `remove` then tells the host
  what is left to do at that service: replace the client secret, end all sign-ins of Null9 there, and take out the spare's address. It asks before it replaces `link-key`, because that ends all links.
- **The old copy is still on that machine.** The guide says how to erase it. If the machine was stolen or sold with it, people have to change passwords and set up their authenticator apps again.
- **New keys don't end stolen ones everywhere.** Other groups trust the old `link-key` until their owner [ends the link](linked-servers.md#the-statement), so the command lists those links and says whom to ask. Apps keep
  trusting the old `spare-key` until they have reached the main once.

## The way between the machines

- **The database can't be reached from outside.** Today only the containers beside it reach it, through a socket in a shared folder. A small tunnel program next to it listens on the private address of the machine, Tailscale or WireGuard, and on no other. It refuses to start on a public one.
- **The tunnel never gets that socket.** On it, the database takes the role `null9` without a password, so whoever came through the tunnel could write everything. Instead, the two share an internal network that nothing else is in and that leads nowhere, also not to the machine itself.
  There the database has one rule: the roles for copying, one for each spare, with their password, and only for a [physical copy](https://www.postgresql.org/docs/17/auth-pg-hba-conf.html). Every other role and database is refused, with the right password too.
- **Docker doesn't open the private address,** because after a restart of the machine it gives up on one that is not there yet, and Tailscale's comes late. A small program on the machine's own network waits for the address, listens there and carries the bytes to the tunnel as they are.
  It has no key and sees only what is encrypted. It checks the address each time it starts.
- **TLS 1.3, and nothing older, with certificates on both sides,** also inside Tailscale or WireGuard. So another device in the same private network gets nothing.
- We use a tunnel that is looked after and don't write one. [Ghostunnel](https://github.com/ghostunnel/ghostunnel) did all of this in the trial. It accepts one exact key (`--allow-spki-pin`), so no certificate authority is needed. It is under the Apache 2.0 licence and had a release in
  December 2026. Its [dependency check](https://github.com/Sinoffate/null9/pull/755) is done.
- **What goes through it:** the database's own [streaming](https://www.postgresql.org/docs/17/warm-standby.html), with the role from above, and reading shared files. Nothing in it can change what the main holds. The role can still make and drop the places that the main keeps for spares. So `max_replication_slots` limits how many
  there are, and with several spares, one can force another to copy everything again. It can't do more to it.
- **The Null9 servers reach each other through it too,** in both directions, to ask who is in charge. A spare could always ask the main's server like anyone on the internet, and gets nothing more this way.
  It can only say that a request comes from another address than it does, which gets around the limits for tries. But whoever has a spare has the password hashes already.
- **All machines run the same parts.** Each part looks at the [record](#one-in-charge) to see whether this machine is in charge: only then does its tunnel let the others copy, and only otherwise does it copy itself. So a takeover needs nothing but the server that waits.
- **Shared files and secrets** come from a small program on the main, behind the same tunnel and certificate, at an address of its own. It can only read, and only the folder with the files. It never sees the folder with the secrets. While `spare.sh join` runs, `spare.sh` on the main hands over the ones that the table
  below names, once and against the code. The code is marked as used on the disk before anything goes out. `spare.sh` sends a new one the same way after a removal, with a new code for each spare that stays.
- **Files** never change and never get the same name twice. The spare fetches those that its database names and it doesn't have, checks their length, and deletes those that the database no longer names. That includes the files that only a [report](self-hosting.md#reports-that-only-you-can-read) still keeps. The database holds no hash of a file.
  The tunnel already protects the way, and a spare believes its main in everything else too.

**What a spare holds of the secrets:**

| Secret | Copied? | Why |
| --- | --- | --- |
| `two-factor-key` | Yes, once, through the tunnel | Without it, nobody with an authenticator app could sign in after a takeover |
| `link-key` of [linked servers](linked-servers.md) | Yes | Otherwise a takeover ends all links |
| `spare-key`, new, signs [takeovers](#one-in-charge) | Yes | Each spare must be able to take over |
| The client secret of the [login service](own-login.md) | Yes, if there is one | Otherwise nobody with a tied account could sign in after a takeover. `two-factor-key` also seals its renewal tokens |
| The key for the host's [own AI](own-ai.md) | Yes, if there is one | Otherwise it stops answering after a takeover |
| `call-signing-key` | **No** | Groups start again after a takeover, and apps get the key when they join. So each machine has its own. That alone keeps nobody out of an old group: [deleting the groups](#before-the-door-opens) does |
| Keys of the media server | **No** | Each machine has its own media server |
| `setup-code` | **No** | It is for a server without accounts |

## While it waits

- A spare runs the same version of Null9, on the same kind of processor. The spare is updated first.
- **Its Null9 server waits in a mode of its own,** which starts no migrations, opens no live updates and writes nothing. The server as it is today stops at once on a database that only follows.
- It answers only `about`, "how is the copy?" and "take over". Everything else says that another server is in charge.
- The main writes the time into the database every 10 seconds. From that the spare knows how old its copy is. A spare that lost its place goes on answering from its old copy, so only this age and whether it really follows count, never that it runs.
- **The main never waits for a spare** with ordinary messages. A spare that is slow or gone must not stop the group.

### A spare that is away

The main keeps what a missing spare still needs, but not without end, because that would fill its disk: `max_slot_wal_keep_size` gets a limit, 5 GB at first. PostgreSQL has no limit by time, so the main also drops the place itself after 7 days. Time that the main itself was off doesn't count. After either, the spare has to copy
everything again. Until then, what people delete stays on the spare, as in a backup. The host is told after one hour, and again after a day. For now that is only in the log and in `spare.sh status`, not in the app.

The list of spares and the time of the last sign of life are in a database of their own, `spares`, so that backups and restoring leave them alone. The role `null9` can read that time and call a few functions. They write it and drop old places, name the machines, say who follows, and end the waiting of a copy. It can't choose what the functions do.

## Taking over

**If the main is still running,** a takeover is a planned change. The main stops taking changes, the spare confirms that it has everything, and only then takes over. Nothing is lost.

**If the main can't be reached,** the app says how old the copy is and asks: "Is the other machine switched off or without a network?" It says what happens if not.

- **The button works only while the copy is at most an hour old.** The spare checks the password and the rights against its own copy. In an old one, someone who may not host any more still could, and a healthy main would stop for them. After
  that hour only the command on the spare is left.
- The button needs an account that can host, the password, and a second step if the person has one. Tries are limited to 5 an hour for each account. A used code is noted in memory until the database takes
  changes. The command on the spare needs no account.
- **An old copy ends all sign-ins.** If the last sign of life in the copy is more than an hour old, everyone signs in again. Nobody can say who was signed out or changed their password in between. In a planned change, sign-ins stay.
- The log of the server says who took over, when, and how old the copy was. Everyone sees one line: "Null9 runs on the spare since 21:14. What was written after 21:13:52 may be missing."

### Before the door opens

The spare does these in this order. If one fails, the door stays shut and the next start goes on there:

1. It raises the term, saves it and signs the record.
2. It makes the database take changes.
3. **It empties `call_groups`.** In the trial, someone who had been taken out of a call got straight back into the old group when this was left out, although the spare had a `call-signing-key` of its own.
4. **It gives out new numbers for events:** it raises `last_event` of each server by a million and empties `events`. Otherwise it would use the numbers of lost events again, and an app that saw those skips the new ones without a word. In the trial an app missed 7 of 10 messages
   that way. Every other number that apps use to ask "what is new?" gets the same, such as `last_number` of private conversations.
5. It deletes what [a restored backup](direct-messages.md#deleting-an-account-and-backups) leaves out for private messages, and asks each app to announce its device again, because the sign-ins may go on.
6. It ends sign-ins if the copy is old.
7. It starts every count of days for a [stand-in](stepping-in.md#counting-days) anew.

**Game servers are off after a takeover,** planned or not. The list and its programs stay on the machine that had them, because the containers are there. They come back once the host copies `game-servers.conf` to the spare and runs `./game-servers.sh on` there.

In a planned change nothing is lost, so only steps 1 to 3 and 7 are needed.

**An app also remembers under which record it got its numbers.** If the record is another one now, it loads everything again, whatever the numbers say. That covers two spares that both gave out the same new numbers.

**The media server's address** has a setting of its own on each machine. Today it is made from `NULL9_DOMAIN`, which has to stay the main's name for [security keys](#how-apps-find-the-one-in-charge). Calls would go to the machine that is gone.

### Removals that were not copied yet

For messages, losing seconds is a nuisance. For a ban it lets someone back in. So for these the main asks the spare at once:

- kicks, bans, timeouts, and taking someone out of a call
- ending a sign-in, changing a password, turning off a second step, and deleting an account
- taking away a role or permission, also a role that someone holds in one channel only, and also by moving a channel or group or by letting it follow another group
- taking a game, a section or a shared world off the [game shelf](server-api.md#game-shelf), or choosing who sees it
- no longer sharing [games](server-api.md#games-in-common), all of them or one
- keeping people from picking a [role themselves](server-api.md#roles-that-people-pick-themselves), also by changing the welcome page
- deleting an invite, ending a [guest pass](guests.md) or taking out a guest
- taking someone off a list of [shared costs](server-api.md#shared-costs), leaving one, and deleting one
- ending a [stand-in](stepping-in.md), calling off that they step in, and taking a server back
- refusing someone who asks to be let in, and changing the [checks for new members](server-api.md#checks-for-new-members)
- starting or changing a [lockdown](server-api.md#lockdown)
- shutting out a [visitor](linked-servers.md), and ending a link
- leaving the [stats of a group](security-model.md#stats-of-a-group), because otherwise the server counts that person again

For all of them:

- The change counts on the main right away, as today. The main then waits up to 5 seconds until a spare has it on its disk, without holding up anyone else. The role `null9` can't see that by itself, so it gets one small
  function for it that shows nothing more.
- **If that takes longer,** the person who did it sees "Not on the spare yet". The note goes once a spare has it.
- **Their app remembers the change** for up to 7 days, or until the main says that every spare has it.
- **After a takeover,** the app shows those changes and offers to do them again. Permissions are checked anew, and nothing happens by itself.
- With several spares, the change has to be on the one that takes over. So the app compares with that one, and never forgets a change because "some spare has it".

We looked at PostgreSQL's own way of waiting for a copy (`synchronous_standby_names`). There a missing spare stops every change that waits, also a ban. In the trial that held up all chat in the group. That would make a second machine a new way to fail.

## One in charge

A machine that was only cut off, and doesn't know that it was replaced, is the hard part.

**The takeover record.** With each takeover, the spare signs: the id of this group of machines, the new term, the time, and the number of the machine in charge. Each machine gets its number when it is added, and no number is used twice. It is a JSON Web Token
with Ed25519, `typ` `null9-takeover+jwt`, signed with `spare-key`.

- **Which record counts:** the one with the higher term. **If two have the same term, the one with the lower machine number.** That happens if two spares take over while they can't reach each other. Machines and apps all use this one rule, so
  exactly one goes on. "Higher" below always means this order.
- **A machine never signs two records with the same term.** It writes the new term to its disk before it signs.
- **Every machine and every app keeps the highest record.** On a machine it lies in a file next to the database, so that no backup or copy sets it back.
- **The main asks all other machines** every 10 seconds, and before it opens the door after a start. If one has a higher record, it stops at once: no answers, no calls.
- **The check is in the Null9 server itself,** before it opens the door. Docker starts the containers again after a power cut without asking any script. In the trial the old main came back that way, and both took messages.
- **A record that it can't read keeps the door shut.** Every server gets the folder for the record, also one that never had a spare. If a record lies there and the number, the key or the list of the machine is missing, the Null9 server doesn't start and says which one. So a lost
  setting never opens a door. That is also why `spare.sh remove` leaves the number, the key and the list in place if there ever was a takeover or [a move](move-server.md). Only the tunnel goes.
- **Apps carry it too.** An app that comes back to the old main shows it the record. The old main checks the signature and stops. A bare claim "there is a higher record" does nothing, or anyone could switch a server off with it.
- An app that has a higher record never talks to a server with a lower one.
- When a main starts and reaches no spare within 30 seconds, it serves. Otherwise a broken spare would keep the group out. So for a short time, two can serve people who can't reach the same machines. It ends with the first app or machine that
  has the record.

**The old main comes back** as a spare, after the host says yes on that machine. **It copies everything anew,** also after a planned change, because one way that always works is easier to trust. That took 21 seconds for 2.2 GB on a fast line. Only told to follow, it would stay up with its own later changes
and look fine, so `spare.sh` goes on only when the database says that it follows. PostgreSQL's `pg_rewind` would be faster, but it needs [a sign-in that can read any file of the
database](https://www.postgresql.org/docs/17/app-pgrewind.html), and that would break the one rule of the tunnel. If the old main took changes after the two parted, they are not mixed in. Its old database is set aside on that machine as a backup, without private messages like all of them, readable by root only, and deleted
after 30 days. The host is told how many messages and entries of the server's log came after the parting. The same goes for a spare that took over and lost to another.

## How apps find the one in charge

- While signed in to the main, the app gets the list of addresses of the spares, and keeps it with the public half of `spare-key`. The host is the only one who can change that list, on the machine.
- **The app goes only to addresses in that list,** over HTTPS with a valid certificate for each. A record can only pick one of them. So a stolen record or a changed answer leads nowhere new.
- If the main doesn't answer for 30 seconds, the app asks the others "are you in charge?", and believes only a record. Sign-in tokens go only to a server that has shown one.
- **[Security keys](security-model.md#security-keys) and certificates are bound to the main's name.** That protects from fake servers, because the app fills in the name itself. For a spare in its list, and only then, the app fills in the main's name. It learned that list
  at the main's own address, so a stranger can't get there.
- A device that was never signed in doesn't know the spare. It uses the main's name, which the host can point to the other machine if the change is to last.

## Taking over by itself

This is step 2 of the plan, and gets its own trial and review. Its conditions:

- **Three machines.** Two of three have to agree. The third, the **witness**, holds no messages, keys or names, only the term and who was last heard from. Someone who takes it over can cause a takeover or prevent one, and read nothing.
- **The main stops first.** Whoever is in charge has a permit that both others renew every few seconds. Without the witness and without a spare, it closes the door after 15 seconds. The others wait at least 45 seconds before they agree on a new one. Each measures with a clock that nobody can set.
- **Only a spare with a fresh copy** takes over by itself: at most 60 seconds behind. Otherwise it calls the host.
- **At most once in an hour.** After that a person decides.
- It is off until the host turns it on, on the machines.
- **Which program does it is open.** The [trial](https://github.com/Sinoffate/null9/issues/619#issuecomment-8221687780) compared pg_auto_failover and Patroni. Both look after the database only and know nothing of the Null9 server, calls or our record. pg_auto_failover also needs more than the one rule
  of the tunnel allows, and had its last release in April 2025.

## What this does not stop

- **Whoever controls any one of the machines** can read all that the server can, and take over. More machines mean more places to look after.
- **A dishonest host** of the main or a spare, as today.
- **Two at once for a short time,** as described, when the host says that the main is off and it isn't.
- **A former host within the hour.** If the line between the machines is cut and someone loses the right to host just then, they can still press the button on the spare for up to an hour. The main tells whoever took the right away that it is "Not on the spare yet".
- **A stolen spare** and its keys. The main takes only the new `spare-key` at once. An app that has not reached the main since still takes the old one, and if the main is silent for 30 seconds, it can be led to the stolen machine, because that address was in its list.
- **Mistakes and harmful changes** are copied within seconds. A spare is no backup, and the guide keeps asking for one.

## How it is tested

On two and three machines, or containers with separate networks. The trial left out real machines, sound, a real security key, private messages, several spares and the signed record, so those come first:

1. The main is unplugged during a call with chat. The spare takes over. The time until people talk again is measured, and the lost messages are counted.
2. The line between the two is cut, and the host takes over all the same. The old main stops when the first app with the record comes, and nothing of its later changes is mixed in.
3. A made-up record, one with an old term, one from another group and one with an unknown address change nothing.
4. A ban while the spare is cut off, then a takeover: the moderator's app offers the ban again. The banned person's old sign-in works at most until then, and not at all if the copy is over an hour old.
5. Someone is taken out of a call, then a takeover. If that was copied, they are in no new group after it. If it was not, the moderator's app offers it again. The same for each other kind in the list of removals.
6. The spare's certificate, the database role and the tunnel from another device in the same private network: nobody without the noted certificate gets a byte. With it, signing in as `null9`, `postgres` and the role for copying to an ordinary database is refused, with and without a password, and nothing on the main can be changed. The same with a join code that was used, that is too old, that two machines use at once, or that was used just before a restart, and with a spare that is removed while it is connected. What a removed spare has of the keys opens nothing that the main stores from then on.
7. From the public side, no port of the tunnel or the database is open.
8. A deleted message, file and account are gone from the spare within a minute.
9. A spare that is off for a week doesn't fill the main's disk.
10. Updating the spare, then the main, and going back from a failed update.
11. A security key signs in on a spare from the list, and is refused by the app for any other address.
12. The line is cut, a host loses that right on the main, and an hour goes by. Their button on the spare is refused, and the main goes on.
13. Two spares that can't reach each other take over with the same term. When they, or an app that has met both, meet again, the one with the lower number goes on and the other stops, in whichever order the records arrive.
14. An app that saw events which the spare never got comes back late, when the spare has written more than was lost. It shows every message. The same for private messages, and for an app that was on a spare that lost.
15. Calls after a takeover go to the media server of the spare, while security keys still work.
16. All containers of the old main restart by themselves. It doesn't open its door while another machine has a higher record and can be reached.
17. A power cut at each of the steps before the door opens. The next start finishes them, and no old call group or number is used.
