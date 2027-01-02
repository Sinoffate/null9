# 0012: Let the people who run a server update it from the app

**Status:** Accepted, 2026-12-29. The project owner asked for it, and chose that test
versions may update a server if its host turns that on. `security-engineer` checked the
design, with conditions that are part of it now.

## Context

Updating a server takes a terminal and several commands. The people who run one want to press
a button in the app instead.

The Null9 server can't replace itself. It runs without rights, and only Docker can start the
new version. Whoever can give orders to Docker controls the whole machine. So the hard part
is to keep that power away from the Null9 server, which strangers can reach.

## Decision

A small helper runs beside the server, if the host turns it on. It can do one thing: install
the newest Null9 version that our keys signed. The server can only ask it to start.

### What people see

Accounts that can create servers get an **Update server** button on the Updates page in the
server's settings. The app says that calls will end and that the server will be away for a few
minutes, and asks for the password again, and for a code from people with two-factor sign-in.
So a stolen session can't end everyone's calls. Then it shows each step, waits while the server is away, and says how
it ended. Where the helper is off, the page links to the guide, as it does now.

### The request says nothing

The server and the helper share two folders, and no network connection:

| Folder | Server | Helper | Holds |
| --- | --- | --- | --- |
| `update/request` | Writes | Looks and deletes | One empty file, which means "update now" |
| `update/status` | Reads | Writes | The step, the version, how it ended, and a sign of life |

- The helper never opens anything in the first folder. It only looks whether something with that
  name is there, follows no link, and removes what it finds. It also does that when it starts,
  so an old request counts for nothing.
  So there is no version, address or command that a harmful server could choose.
- One answer changes what the next press means: after "too little space to try it", another press
  goes on without trying that version. The helper remembers that from its own status, which the
  server can't write, so a harmful server can't choose to skip the check.
- The status holds fixed words, version numbers and one number of seconds. The app has the sentences for them. Errors
  from Docker stay in the helper's own log on the machine.
- The helper runs one update at a time, and starts at most one every 10 minutes.

**A server that someone took over can therefore only start an update to a newer, signed
version.** The worst it can do with that is end calls.

### What the helper trusts

- Each version gets one more file, `null9-server-linux-x64.tar.gz`, with the built server
  and the files of `deploy/`. It is in the signed list of
  [decision 0006](0006-signed-updates.md), so the same keys cover it. The files name the exact
  hash of every other image, such as the database.
- The helper holds the public keys, copied into it when the host turns it on. It checks the
  signature with `minisign` before it reads the list, then the version, size and hash.
  Downloads go only over HTTPS to GitHub.
- It checks the file's hash before it unpacks or runs any of it.
- It installs only a version that is higher than the one that runs. A server that was built by
  hand has no exact version. Then the version has to be made from newer source than the day
  that server was built. That date is in the signed file.
- The host picks stable or test versions on the machine when turning the helper on, and stable
  is the default. Neither the app nor the server can change that. The script warns about test
  versions. As in [decision 0009](0009-test-versions.md), the test key counts only for
  test versions.
- **An update never changes the helper or its keys.** The host does that by hand, by turning it
  on again. So no version can loosen these rules by itself.

### The steps

1. Find the version, download it to the disk, check it, load the server's image and pull the
   others. The server still runs. If any of this fails, nothing has changed.
2. Start the new version on a copy of the database, as described below. If it does not start,
   the update ends here, and the server was never away.
3. Stop the web proxy and the Null9 server. From here on nobody can change anything.
4. Back up the database to `deploy/backups/`, which only root can read. The newest three
   stay. Also set aside the files that the next step changes, with `secrets/`.
5. Put the new files in `deploy/` and run the new `setup.sh` with the answers it had before, so
   that new keys get made. `settings.env`, `secrets/` and `files/` stay as they are.
6. Start everything but the web proxy, and wait until the server, the database and the media
   server are well.
7. Start the web proxy and report the new version.

If step 4, 5 or 6 fails, the helper puts back the old files and keys, the old image and the database
from step 4, and starts the old version. Nobody could reach the server in between, so nothing
is lost and nobody has to sign in again.

If the machine restarts in the middle, the helper finds its own note of the step when it
starts, and goes back to the old version in the same way.

### Trying it on a copy

Added on 2026-12-31. Going back worked, but everyone was sent away for it.

- `deploy/try-update.sh` does it, and hosts can run it by hand too. The helper has its own copy of the
  script in its image, so an update can't change that one.
- The copy is a database server of its own, in volumes of its own. The new version gets only that: no
  network, no shared files, no `settings.env`, and none of the server's keys. Both containers have a
  read-only system and no rights.
- The copy holds everything that the database does except the groups of calls, because a change can fail
  on any table. It never leaves the machine. It is deleted at the end, when the helper starts, and when it is
  turned off.
- It needs three times the size of the database, and 2 GB that stay free, because the real database is on the
  same disk. Both containers give way when the real server needs the processor.
- What the new version and the database say can hold a piece of a message. So only the number of the change, the
  code of PostgreSQL's error and how the program ended go to the helper's log.
- It counts as started when it is healthy twice in a row within ten minutes, as in step 6.

### How the helper runs

- It is a container of its own project, so that an update of the server never touches it.
  `deploy/app-updates.sh on` builds and starts it, and `off` removes it. It is off by default.
- It gets Docker's socket, `deploy/`, and the machine's network, which `setup.sh` needs to find
  addresses. It listens on nothing, has a read-only system, and can do no more than
  change the owner of files and read those of others.
- The new `setup.sh` runs in a container of its own, with `deploy/` but without the socket, the
  helper's script or its keys. A test tries to reach them from there.
- **With Docker's socket it is as powerful as root.** The limits above are what its script does,
  not walls around it. So the script stays short, and any change to it needs a security review. The same goes for
  what it installs: a signed `compose.yaml` can ask Docker for anything.

### In the package for new servers

Added with `deploy/install.sh`, which [sets up a server](../self-hosting.md#set-it-up-with-one-command) from the same package. The package has a second
folder, `first/`, with `app-updates.sh`, the helper's files and the public keys, because such a server has no source to take them from. Only
`install.sh` uses it. The helper takes files from `deploy/` in the package alone, so an update still can't change the helper or its keys.

## What this does not stop

- **A stolen signing key** can put harmful code on machines with the helper on, as root, once an
  admin presses the button. For test versions, taking over our GitHub account is enough,
  because that key is there.
- **Someone who has an admin's password**, and a code if they use two-factor sign-in, can start
  an update.
- **Hiding a version.** Someone who controls our releases can keep new ones from being found.

## What follows

- The server's machine contacts GitHub, but only after an admin pressed the button. GitHub then
  sees its address. The security model and the self-hosting guide have to say so.
- Every change to `server/` or `deploy/` on `main` has to make a test version too.
- A server built for a test version has to know its full name, such as `0.3.0-test.57`.
- The backup covers the database, not the shared files, which an update doesn't touch. The guide
  still asks hosts to make full backups of their own.
- A new main version of PostgreSQL can't be installed this way. The helper refuses before
  it stops anything, and the guide has to say what to do.
- It starts with x86-64. Servers on ARM are updated by hand until there is a file for them.
- Hosts update by hand once more, to get the helper.

## Other ways we looked at

- **Docker's socket in the Null9 server** needs no helper, but one hole in the server would give
  away the machine.
- **Building the newest source on the machine** is what the guide does by hand. Nothing in it is
  signed, and it is slow on small machines.
- **Watchtower and similar tools** follow a tag in a registry. They know neither our signatures
  nor the backup, and can't change `compose.yaml` or run `setup.sh`.
- **A program on the machine without a container** can't be installed the same way everywhere.
  Unraid, for one, doesn't use systemd.
- **Updating without asking** goes against decision 0006: nothing is installed until a person
  presses the button.
