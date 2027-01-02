# Moving a server to another machine

How a group's server gets to a new machine with everything on it, without two servers ever running side by side, and without a file that is worth anything to someone who finds it later. This is the security
design for "Move the server to another machine" in the [plan for everyday tools](plans/everyday-tools-and-moving.md#move-the-server-to-another-machine). **It is built,** and [tried](#how-it-is-tested) with servers on one machine, not with two
real ones yet. The [guide](self-hosting.md#move-to-another-machine) has the steps for a host.
[Decision 0027](decisions/0027-move-as-a-planned-takeover.md) has the choice behind it. It builds on [a spare server](spare-server.md), so read [one in charge](spare-server.md#one-in-charge) first.

## What can go wrong

| Danger | Answer |
| --- | --- |
| Someone gets the file on its way, or finds it years later | [It is locked for the new machine alone](#the-lock), and that key is deleted |
| Someone puts in a key of their own, and gets a file that they can open | [The old machine asks for the check](#the-lock) that the new one shows |
| The new machine opens a file that someone else made | The new machine asks for the check that the old one shows |
| The old server comes back after a power cut, and both take messages | [A signed record on its own disk](#the-old-server-stays-off) keeps its door shut |
| Someone who was removed is back | Nothing is set back: [the old server stops first](#packing) |
| Someone turns the old one on again after the new one was opened | [Undoing](#changed-your-mind) asks the server's address first, and one of the two always loses |
| Whoever takes over an administrator's account, or the Null9 server, carries everything away | [Only commands on the two machines](#the-commands). The app has no button and the server no address for it |

## The commands

All of them are `deploy/move.sh`, as root, on the machine itself:

| Where | Command | What it does |
| --- | --- | --- |
| New | `move.sh receive` | Makes the key and a small **request file** with the public half. Shows a check |
| Old | `move.sh pack <request file> <folder>` | Asks for that check, stops the server, and writes the locked file. Shows a second check |
| New | `move.sh open <locked file>` | Asks for the second check, and takes over |
| Old | `move.sh status` | Says whether this server is off, and the word for it |
| Old | `move.sh undo` | Turns the old server on again, if the new one was never opened |
| New | `move.sh cancel` | Deletes the key and what was unpacked |
| Old | `move.sh erase` | Deletes everything of the old server, after the move |

The host carries both files, with `scp` or a disk. Neither machine connects to the other, so nothing new listens.

**With a [spare server](spare-server.md), nobody needs this.** `pack` refuses while there is one, and says what to do: add the new machine as a spare, and let it take over. Without that rule, a spare would follow a server that is gone.

## The lock

- **[age](https://github.com/FiloSottile/age)** locks the file (BSD 3-Clause licence, looked after). We write nothing of it ourselves. A dependency check comes before we take it.
- **The new machine makes the key,** once for each move. The secret half stands in a file that only root can read, and never leaves that machine. So there is no password to choose, lose or send.
- **Only age's newer kind of key** (`age1pq1...`), which should also hold against quantum computers. age 1.4 [warns about the older kind](https://github.com/FiloSottile/age#legacy-non-pq-keys). The file has password hashes and everything that the group wrote, so it has to stay shut for decades.
  That needs age 1.3 or newer, and many systems have an older one. So we bring a fixed version with its hash, as for the [tunnel](spare-server.md#the-way-between-the-machines), and don't use the system's.
- **The public half has about 2,000 characters,** so nobody can type or compare it. That is why it goes in a file, with a check.
- **Both checks are the first 128 bits of a SHA-256,** as 8 groups of 4 characters: one of the whole request file, one of the whole locked file. The other machine **asks for it and compares it itself.** It shows nothing before, and never asks "is this the same?", because people say yes to that.
- **Why two:** age keeps a file secret, but it doesn't say who made it. Everyone who saw the request file could lock something for the new machine.
- **Checked first, opened after.** The new machine compares the check of the whole file before it unlocks any of it.
- **The key is deleted** as soon as the new server has opened its door, and with `cancel`. From then on, nobody can open the file, also not with both machines. On an SSD, deleting is no guarantee, so the guide advises to delete the file too.

## What is in the file

A list in `move.sh` names each thing, and nothing else gets in. For keys and secrets, it is the same list that says what [a spare holds](spare-server.md#the-way-between-the-machines), so the two can't drift apart.

| What | In it? | Why |
| --- | --- | --- |
| The database, with sign-ins and everything of private messages | Yes | The server has stopped, so nothing is set back. That is the difference to a backup, which has to leave out the `direct_` tables |
| `call_groups` | **Never** | Calls end, and an old group could let someone back in |
| Shared files | Yes | |
| `settings.env`, and the server's name | Yes | The rest of `.env` is about the old machine. `setup.sh` makes it anew |
| `two-factor-key`, `link-key`, `spare-key` | Yes | Otherwise authenticator apps, links and the record stop working |
| The client secret of the [login service](own-login.md), and the certificate of its authority | Yes, if there are any | Otherwise nobody with a tied account could sign in. `two-factor-key` protects its renewal tokens too |
| The key for the host's [own AI](own-ai.md) | Yes, if there is one | |
| `call-signing-key`, the media server's keys, `setup-code` | **No** | The new machine makes its own |
| The certificate for HTTPS | **No** | The new machine gets one, once the address points to it |
| `game-servers.conf` | **No** | Its addresses and containers belong to the old machine. Game servers are off after a move, until the host copies the list and runs `./game-servers.sh on` |
| Backups | **No** | They hold what people deleted since. The new machine starts its own |
| Helpers such as the one for [updates from the app](decisions/0012-server-updates-from-the-app.md), and [the programs for game servers](security-model.md#game-servers) | **No** | They are as powerful as root. The host turns them on again by hand |

**Why sealing keys and `direct_` tables may come here,** though they stay out of [a copy to look around in](look-around.md#the-copy) and out of backups: those stand beside a server that goes on. A copy that is older, or a second one, could bring back someone who was removed.
Here the only copy with a future is the new one, and it holds the last state of the old. It is the same rule as for [a planned change to a spare](spare-server.md#before-the-door-opens). New sealing keys would protect nothing, because the old machine holds what they seal as well. [Erasing it](#afterwards) does.
**If that rule is broken, private groups are emptied:** when `undo` can't rule out that the new server was open, the old one first does what [an old copy](spare-server.md#before-the-door-opens) does. It ends all sign-ins, empties what a backup leaves out, and gives out new numbers.

At the front stands a **note**: the id of the group of machines, the time, the version of Null9, the newest migration, the old machine's address on the network, and the takeover record from below. At the end stands a list with the size and SHA-256 of every part.

`pack` lists the settings that hold an address in a private network, because the new machine may not reach it.

## Packing

1. **Everything that can fail comes first,** while the server runs: the check of the request, the version, whether there are spares, and whether the folder has room. It says how long it will take, and asks the host to type the server's name.
2. If this server never had a spare, it makes what [the check at the door](#the-old-server-stays-off) needs: a `spare-key`, an id for the group of machines, this machine's number, and the list of machines. It gives the new machine the next number that was never used, and puts it in the list.
3. **The server stops,** with the web proxy, the media server, the backups and the helper for updates. Everyone sees that the server is away. Then the Null9 server alone starts for a moment, without the proxy, and has to answer with its number, the id and "in charge". If it doesn't, it wouldn't look at a record either, and `pack` ends here. After that it stops again, before anything is copied.
4. **It signs the takeover record** for the new machine, with the next term. As with [every takeover](spare-server.md#one-in-charge), it notes that term on its disk first, so no term is ever used twice. The record doesn't count here yet.
5. It writes the locked file under a name that ends in `.part`. Nothing unlocked lands in that folder, which can be a disk that someone carries away.
6. **It keeps the record on the old machine.** From here on, the old server is no longer in charge.
7. **The old server starts again, and has to answer that its door is shut** by exactly this record. It goes on running that way, only to say that it moved.
8. Only then the file gets its real name, and the check is shown.

If anything fails before step 6, the old server goes on as if nothing had happened, and the `.part` is deleted. After a power cut, Docker leaves off what `pack` had stopped. Then the host runs `pack` again, or `docker compose up -d` to go on. From step 6 on its door stays shut. If something goes wrong between 6 and 8, there is no usable file yet. `pack` finishes when it is run again, or `undo` goes back.

## The old server stays off

**The record is the lock on its door.** It names another machine, and [the Null9 server itself](spare-server.md#one-in-charge) reads it before it opens the door. So neither a power cut, nor Docker, nor an update starts the old one. There is no second mark that could say something else.

- **The Null9 server looks at a record only if the machine has a number** (`NULL9_MACHINE_NUMBER`), and one that never had a spare has none. So `pack` turns that on, in `spare/settings`, from which `setup.sh` writes `.env` each time. It stays through `setup.sh`, updates and going back from one. It is only the number, the key and the list. A server that moved needs no tunnel and no private address for this.
- **If the settings get lost, the door stays shut too.** Every server gets the folder with the record, also one without spares. If a record lies in there and the machine has no number, key or list, the Null9 server refuses to start. So a missing setting never opens a door.
- **A machine that has a record keeps its number, key and list for good.** Without them, by the rule above, a server that had moved would never start again. So with the last spare, `spare.sh remove` takes away only what belongs to the tunnel if there is a record.
  It also makes a new `spare-key`, which the record doesn't fit. So the machine in charge signs the same record again with the new key, with nothing else changed, before it uses that key. If this is cut short, the next run finishes it. Until then the record lies there twice, signed with each key, so the server starts with either.
  **After that, the new server ignores an `undo` of the old machine,** because that one only has the old key. So `remove` first tells the host to erase the old machine.
- The record lies in a file next to the database, outside of it. So [a restored backup](self-hosting.md#back-up-and-restore) doesn't take it away.
- **Both lists name both machines.** The Null9 server takes no record of a machine that isn't in its list. So the old one needs the new one there, and the new one needs the old one, or it would ignore the record of an [`undo`](#changed-your-mind).
- **The other one is marked as "moved"** in the list. That means: its records count, and nothing else. It is no spare: the page about who runs the server doesn't count it, no ban waits for it, nobody is told that it is away, and a later `pack` or `spare.sh add` doesn't refuse because of it.
  The mark stays for good, because its number is never used again. Its entry holds only the server's name. The old machine's address on the network stands in a file of its own that only `move.sh` and the Null9 server read, because [members can see the addresses in the list](server-api.md).
- **It says so.** The old server answers only "This server moved", with the record, as [a server that lost its place](spare-server.md#while-it-waits) does. `move.sh` and the log say it too.
- **Apps carry the record too.** An app that was on the new server, and lands on the old one because its network still has the old address, shows it. Here that is only the second lock.

## Opening

1. The new machine has to be empty: a Null9 without accounts. It never mixes two servers.
2. It asks for the check, and compares it with the whole file.
3. It unlocks the note, the record and its key, and refuses, with a reason, if it has no key for the file, if the file is too old, or if this Null9 is older than the one that made it. A newer one is fine.
4. **It [asks the old server](#asking-the-old-server)** whether it is still off.
5. It unpacks everything, and compares every size and SHA-256. Shared files have to have a name as Null9 makes them. It takes no links and no paths.
6. It keeps the record, puts back the database, and starts everything but the web proxy. The Null9 server [does the rest](spare-server.md#before-the-door-opens) of a planned takeover.
7. When all of it is well, it asks the host: "From now on, the old server can't be turned on again. Open?"
8. **After the yes, it asks the old server again,** because step 5 can take hours, and someone may have run `undo` meanwhile. Only then it opens the door, and deletes the key and what was unpacked.
9. The log and one line for everyone say that the server moved, and when.

**Until step 8, the old server can be turned on again.** The step that was reached stands on the disk. Until it says "open", the Null9 server keeps its door shut, also when Docker starts it after a power cut. `open` then goes on, and never skips step 8.

**How old is too old:** 24 hours after packing. A large server on a slow line can take longer, so `pack` can be told up to 7 days, and proposes that itself if its estimate is long. The number is in the file and can't be changed on the new machine.
This limit isn't what keeps the two apart, the record is. It is there so that a forgotten file is worthless soon.

**The address** is pointed to the new machine by the host. If the server gets a new name, [security keys and certificates](security-model.md#security-keys) have to be added again, and people type the new address.

### Asking the old server

- **It goes to the old machine itself,** at the address from the note, over HTTPS and with the server's name in the certificate. So it doesn't matter whether the name already points to the new machine. It asks at the name too.
- **"Off, by this record" from the old machine** is the good answer. `open` goes on.
- **A higher record, or "in charge", from anyone in the group** stops it. The file is worthless then, and `open` says that someone turned the old server on again.
- **If only this machine itself answers,** because the name points here already or both stand behind the same connection at home, that counts as no answer.
- **If nobody answers,** `open` can't know. It says so, and asks the host to run `move.sh status` on the old machine and to type what it shows: a word that is different for "off" and "on", made from the record. If the old machine is broken or gone, the host says that instead, and `open` says what happens if it isn't.
- **For a day after opening,** the new server goes on asking every 10 seconds, and then deletes that address. That covers an `undo` in the same moment, also if no app carries the record.

## Changed your mind

`undo` turns the old server on again. It can't see for sure whether the new one was opened, so:

- It asks the server's address who is in charge. **If the new machine answers, it refuses.**
- If nothing answers, or only the old machine itself, it asks: "Was the new server ever opened? Then everything since would be lost: messages, and also bans, removed roles and changed passwords."
- **It signs a record of its own with the next higher term,** and only then opens its door. So the file is worthless from then on: when the new machine meets that record, at step 4 or 8 or from any app, it stops.
- If the host can't rule out that the new one was opened, the old one first [empties its private groups and ends all sign-ins](#what-is-in-the-file).
- It reminds the host to run `cancel` on the new machine.

So exactly one of the two goes on, whatever people do, as soon as one app or machine has seen both.

## Afterwards

- **The old machine still holds everything,** also all keys. `erase` deletes the database, shared files, secrets, settings and backups there. It also deletes the web proxy's volumes, with the certificate and its key, the programs for game servers with their list, `update/work`, where an update that was cut short can leave a whole copy of the database, the volumes for trying backups and versions, and the containers with their logs. It asks the server's address first, and refuses unless the new machine answers there. The guide advises to wait a week.
- It names what it can't reach: the second folder of the backups, copies made by hand, and copies of the disk.
- **If the old machine is given away or sold,** the guide says to erase the whole disk.
- **If someone else could have had the old machine,** keys have to be new. That is the same as for [a spare that was stolen](spare-server.md#adding-a-spare), and the guide links to it.

## What this does not stop

- **Whoever is root on either machine** has everything, as today.
- **Two at once for a short time,** if the host says that the new one was never opened and it was. It ends with the first app that has the higher record. What was written on the other is lost.
- **A copy of the old machine's disk from before the move,** such as a snapshot of a virtual machine. It has no record, so its door opens. An app that was on the new server doesn't talk to it, because it has the higher record. An app that wasn't there yet does, if it lands there. The guide says to delete snapshots, and never to go back to one after a move.
- **A file that was opened on a new machine that was already taken over.** The checks prove which machine it is, not that it is clean.

## What the code must do

1. No part of the move can be reached over the network, from the app or from the Null9 server.
2. The secret half of the key is never shown, logged or copied. Nothing unlocked is written into the folder for the file. What the scripts need for a moment lies where only root can read it, and goes when they end.
3. No check is shown next to the question for it.
4. The record is on the old machine's disk, and synced, and the old server has answered that it is shut by it, before the file gets its name.
5. The Null9 server decides from the record whether it opens its door. The script never does. A record without the settings to read it keeps the door shut.
6. Between the old server's last answer and the open door of the new one lies nothing that takes time.
7. Nothing in the file counts before the check of the whole file fits.
8. The list of keys and secrets that may be copied is one list, for moving and for spares. A new secret or a new folder that nobody sorted into it makes a test fail.
9. Messages of the scripts and logs hold no contents, keys or full paths of shared files.

## How it is tested

`deploy/test_move.py` does this with servers on one machine, each at an address of its own, and the tests of the Null9 server try each refusal. **Not tried yet:** two real machines, and everything in 11. Of 4, an update from the app
on a machine that the server moved away from is not tried, only what it does there: `setup.sh` and new containers. Of 1, the test has no security key. It looks into the database for the groups of private messages.

1. A server with accounts, files, an authenticator app, a security key and private messages moves. Nobody signs in again, private messages go on in their groups, and nobody is in an old call group.
2. The wrong check at each of the two places, a request file with another key, a file with one changed byte, one that was cut off, one locked by a stranger: each is refused, and nothing was unlocked.
3. The power goes out after every single step of `pack` and `open`. Afterwards one server can go on, never none and never two. Containers restart by themselves each time.
4. **On a server that never had a spare:** after `pack`, all containers of the old machine are started by hand, a backup is restored there, `setup.sh` runs, it is updated, and an update fails and goes back. Its door stays shut each time. The same with the settings for machines taken out of `.env` and `spare/settings`. If the server doesn't use them at step 3, `pack` ends there and the server goes on.
5. `undo` before opening: the old one goes on with everything. Then `open` on the new one is refused. **The same with `undo` between steps 4 and 8,** at each step, with the power cut in between, and with the name already pointing to the new machine. If the old machine can't be reached and the host types the wrong word, the door stays shut. If they say that it is gone and it isn't, the new one stops when the first app comes that has the record, or as soon as the two reach each other.
   The new machine takes that record, although it never had a spare.
6. `undo` after opening is refused if the new one answers. If the host insists while it doesn't, exactly one is left once an app has seen both. Someone who was removed from a private group on the new one can't read in it on the old one.
7. A file from the day before yesterday, a second opening after the first, a file for another machine, and one from a newer Null9 are refused.
8. After the move, the key is gone from the new machine, and the file can't be opened with anything on either.
9. After a move, the new server shows no spare and no address of the old machine, a ban waits for nobody, and it can be moved once more. **It gets a spare, loses it again and restarts:** it opens its door, also if `remove` was cut short at any step, and takes no record with the old `spare-key`. `pack` with a real spare refuses before it stops anything. The same with too little room.
10. The locked file, the logs and the output of all commands are searched for known keys, messages and names of files. There are none.
11. Another kind of processor on the new machine.
