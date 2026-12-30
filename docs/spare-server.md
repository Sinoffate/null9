# A spare server

How a second machine follows a Null9 server all the time and can take its place, without two servers ever running side by side for long, and without
bringing back someone who was removed. This is the security design for "A spare server" in the
[plan for chat and hosting](https://github.com/Sinoffate/null9/pull/560). **Nothing of it is built or tried.**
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
| An old call group lets a removed person hear again | Calls end, and saved groups are deleted before the spare serves |
| The app is led to a wrong server | [It goes only to addresses it already knows](#how-apps-find-the-one-in-charge) |
| Deleted things live on in the copy | They go within a minute. [A spare that is away](#a-spare-that-is-away) is thrown off after 7 days |

**Whoever has the spare has everything that the server can read:** messages in channels, files, password hashes, and the keys of authenticator apps. Like the main, it can't hear calls or read private
messages. The guide says this first, and advises an encrypted disk if the machine stands in someone else's home. The page about who runs the server says how many spares there are, so
members know that there are copies.

## Adding a spare

- **Only with commands on the two machines,** `spare.sh add` on the main and `spare.sh join` on the spare, as root. The Null9 server has no address for it and the app no button. So someone who takes over an administrator's account,
  or the Null9 server itself, can't make it copy everything to them this way.
- `add` prints a code for one use within 15 minutes. It holds the main's private address, the fingerprint of its certificate and a secret. `join` makes the spare's own key, which never leaves it, and the main notes its
  certificate. From then on both sides accept only the certificate they noted.
- `spare.sh remove` on the main ends it: the certificate is refused, and the database drops the spare's place. It then makes a new `spare-key` and a new `two-factor-key`, and seals the stored keys of authenticator apps with that. It asks before it replaces `link-key`, because that ends all links.
- **The old copy is still on that machine.** The guide says how to erase it. If the machine was stolen or sold with it, people have to change passwords and set up their authenticator apps again.

## The way between the machines

- **The database stays without a network.** Today only the containers beside it reach it, through a folder. A small tunnel program next to it listens on the private address of the machine, Tailscale or WireGuard, and on no other. It refuses to start on a public one.
- **TLS 1.3 with certificates on both sides,** also inside Tailscale or WireGuard. So another device in the same private network gets nothing.
- We use a tunnel that is looked after and don't write one. [Ghostunnel](https://github.com/ghostunnel/ghostunnel) does this between a network and a local socket, is under the Apache 2.0 licence and had a release in December 2026. The trial
  decides, with a licence and dependency check.
- **What goes through it:** the database's own [streaming](https://www.postgresql.org/docs/17/warm-standby.html), with a database role that can only do that and has a password of its own, and reading shared files. Nothing in it can change the main or give it orders.
- **Files** never change and never get the same name twice. The spare fetches those that its database names and it doesn't have, checks their length and hash, and deletes those that the database no longer names.

**What a spare holds of the secrets:**

| Secret | Copied? | Why |
| --- | --- | --- |
| `two-factor-key` | Yes, once, through the tunnel | Without it, nobody with an authenticator app could sign in after a takeover |
| `link-key` of [linked servers](linked-servers.md) | Yes | Otherwise a takeover ends all links |
| `spare-key`, new, signs [takeovers](#one-in-charge) | Yes | Each spare must be able to take over |
| `call-signing-key` | **No** | Groups start again after a takeover, and apps get the key when they join. So each machine has its own |
| Keys of the media server | **No** | Each machine has its own media server |
| `setup-code` | **No** | It is for a server without accounts |

## While it waits

- A spare runs the same version of Null9, on the same kind of processor. The spare is updated first. Its Null9 server changes nothing while its database only follows.
- It answers only `about`, "how is the copy?" and "take over". Everything else says that another server is in charge.
- The main writes the time into the database every 10 seconds. From that the spare knows how old its copy is.
- **The main never waits for a spare** with ordinary messages. A spare that is slow or gone must not stop the group.

### A spare that is away

The main keeps what a missing spare still needs, but not without end, because that would fill its disk: `max_slot_wal_keep_size` gets a limit, 5 GB at first. Beyond it, or after 7 days, the spare has to copy
everything again. Until then, what people delete stays on the spare, as in a backup. The host is told after one hour, and again after a day.

## Taking over

**If the main is still running,** a takeover is a planned change. The main stops taking changes, the spare confirms that it has everything, and only then takes over. Nothing is lost.

**If the main can't be reached,** the app says how old the copy is and asks: "Is the other machine switched off or without a network?" It says what happens if not.

- The button needs an account that can host, the password, and a second step if the person has one. Tries are limited to 5 an hour for each account. A used code is noted in memory until the database takes
  changes. The command on the spare needs no account.
- Then, in this order: raise the term and sign it, make the database take changes, delete saved calls and what [a restored backup](direct-messages.md#deleting-an-account-and-backups) leaves out for private messages, end sign-ins if the
  copy is old, and only then open the door.
- **An old copy ends all sign-ins.** If the last sign of life in the copy is more than an hour old, everyone signs in again. Nobody can say who was signed out or changed their password in between. In a planned change, sign-ins stay.
- The log of the server says who took over, when, and how old the copy was. Everyone sees one line: "Null9 runs on the spare since 21:14. What was written after 21:13:52 may be missing."

### Removals that were not copied yet

For messages, losing seconds is a nuisance. For a ban it lets someone back in. So for these the main asks the spare at once: kicks, bans, timeouts, ending a sign-in, changing a password, turning off a second step, taking
away a role or permission, deleting an account, and ending a link.

- The change counts on the main right away, as today. The main then waits up to 5 seconds until a spare has it on its disk.
- **If that takes longer,** the person who did it sees "Not on the spare yet". Their app remembers the change for up to 7 days, until the main says that a spare has it.
- **After a takeover,** the app shows those changes and offers to do them again. Permissions are checked anew, and nothing happens by itself.
- With several spares, the change has to be on the one that takes over. So the app compares with that one, and doesn't rely on "some spare has it".

We looked at PostgreSQL's own way of waiting for a copy (`synchronous_standby_names`). There a missing spare stops every change that waits, also a ban. That would make a second machine a new way to fail.

## One in charge

A machine that was only cut off, and doesn't know that it was replaced, is the hard part.

**The takeover record.** With each takeover, the spare signs: the id of this group of machines, the new term, the time, and which of the known addresses is in charge. It is a JSON Web Token
with Ed25519, `typ` `null9-takeover+jwt`, signed with `spare-key`.

- **Every machine and every app keeps the record with the highest term.** On a machine it lies in a file next to the database, so that no backup or copy sets it back.
- **The main asks its spares** every 10 seconds, and before it opens the door after a start. If one has a higher record, it stops at once: no answers, no calls.
- **Apps carry it too.** An app that comes back to the old main shows it the record. The old main checks the signature and stops. A bare claim "there is a higher term" does nothing, or anyone could switch a server off with it.
- An app that has a higher record never talks to a server with a lower one.
- When a main starts and reaches no spare within 30 seconds, it serves. Otherwise a broken spare would keep the group out. So for a short time, two can serve people who can't reach the same machines. It ends with the first app or machine that
  has the record.

**The old main comes back** as a spare, after the host says yes on that machine. Its database is set back to where the two parted (`pg_rewind`, which our databases are ready for because they have checksums). If it took changes after that, they are not
mixed in. A dump of them is set aside on that machine, readable by root only, and deleted after 30 days. The host is told how many messages and removals it holds.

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
- We compare tools for it before writing anything. [pg_auto_failover](https://github.com/hapostgres/pg_auto_failover) had its last release in April 2025, so whether someone still looks after it is the first question.

## What this does not stop

- **Whoever controls any one of the machines** can read all that the server can, and take over. More machines mean more places to look after.
- **A dishonest host** of the main or a spare, as today.
- **Two at once for a short time,** as described, when the host says that the main is off and it isn't.
- **Mistakes and harmful changes** are copied within seconds. A spare is no backup, and the guide keeps asking for one.

## How it is tried and tested

On two and three machines, or containers with separate networks:

1. The main is unplugged during a call with chat. The spare takes over. The time until people talk again is measured, and the lost messages are counted.
2. The line between the two is cut, and the host takes over all the same. The old main stops when the first app with the record comes, and nothing of its later changes is mixed in.
3. A made-up record, one with an old term, one from another group and one with an unknown address change nothing.
4. A ban while the spare is cut off, then a takeover: the moderator's app offers the ban again. The banned person's old sign-in works at most until then, and not at all if the copy is over an hour old.
5. Someone removed from a call before the takeover isn't in any new group after it.
6. The spare's certificate, the database role and the tunnel from another device in the same private network: nobody without the noted certificate gets a byte, and with it nobody can change anything on the main.
7. From the public side, no port of the tunnel or the database is open.
8. A deleted message, file and account are gone from the spare within a minute.
9. A spare that is off for a week doesn't fill the main's disk.
10. Updating the spare, then the main, and going back from a failed update.
11. A security key signs in on a spare from the list, and is refused by the app for any other address.
