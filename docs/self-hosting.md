# Run your own server

Null9's server runs in Docker, so it works the same on a home machine, a rented
server or a virtual machine. It includes accounts, text chat and calls. The app is
not ready yet, so for now this is for testing.

## What you need

- A Linux machine you control, at home or rented, with a public IPv4 address.
  It must be x86-64 or 64-bit ARM.
  Some internet providers share one address between customers. If `setup.sh` warns
  about an address between 100.64 and 100.127, ask yours for a public one.
- Docker Engine with its Compose and Buildx plugins, and Git. The next section
  installs them.
- A domain name, or a free dynamic DNS name, that points to that address. Apps
  need it for a trusted HTTPS connection.
- These ports open in the firewall, and forwarded if the server is behind a home
  router. Nothing else on the machine may use them.

| Port | Used for |
| --- | --- |
| 80 and 443, TCP | Getting the certificate, and everything except media, over HTTPS |
| 7882, UDP | Voice, video and screen sharing |
| 7881, TCP | The same, for networks that block UDP |
| 3478, UDP | Telling an app its own public address, so that no outside company is asked |

## Install Docker

Ubuntu and Arch Linux are supported first, and every change to the server package is
tested on both. Other systems need Docker Engine 25 or newer, installed with
[Docker's own steps](https://docs.docker.com/engine/install/).

**Ubuntu 24.04 or newer:**

```sh
sudo apt update
sudo apt install git docker.io docker-compose-v2 docker-buildx
```

**Arch Linux:**

```sh
sudo pacman -Syu git docker docker-compose docker-buildx
sudo systemctl enable --now docker.service
```

Run every command below as root, or with `sudo` in front of it. You can also add
yourself to the `docker` group, but anyone in that group has full control of the
machine.

**Windows:** not supported yet. Docker Desktop can't give the media server the
machine's real address, so calls would fail.

## How much upload speed you need

The server sends every speaker to every listener, so upload speed is the usual
limit on a home connection. These are estimates, not measurements yet:

- **Voice:** about 0.1 Mbit/s for each speaker and listener pair. Ten people in a
  room with two talking at once need about 2 Mbit/s.
- **Screen sharing:** about 5 Mbit/s for each viewer of a sharp, moving picture.
  One share to nine viewers needs about 45 Mbit/s, which is beyond many home
  connections.

## Start it

```sh
git clone https://github.com/Sinoffate/null9.git
cd null9/deploy
./setup.sh voice.example.org
docker compose up -d
```

The first start builds the Null9 server, which takes a few minutes.

`setup.sh` creates the server's keys on your machine and looks up its public
address from the domain. If that finds the wrong address, add the right one:
`./setup.sh voice.example.org 203.0.113.7`. Do the same, then
`docker compose up -d`, if your address changes. The keys are kept, but an address
you gave by hand is not, so give it each time.

The first start gets a free certificate from Let's Encrypt, which can take a
minute. Opening `https://voice.example.org` should then show "This is a Null9
server." with no certificate warning.

Now create the first account, which can create servers and invite people. Type a
password of at least 10 characters, which shows on the screen, press Enter, then
Ctrl+D:

```sh
docker compose exec -T server /null9-server create-admin yourname
```

## Look after it

| To | Run in `deploy/` |
| --- | --- |
| See if it is running | `docker compose ps` |
| Read the logs | `docker compose logs` |
| Update | `git pull && ./setup.sh voice.example.org && docker compose up -d --build --force-recreate` (this ends calls in progress). Give `setup.sh` the same domain, and address if you gave one, as the first time |
| Set a forgotten password | `docker compose exec -T server /null9-server reset-password theirname` |
| Stop it | `docker compose down` (adding `--volumes` deletes every account and message) |

### Back up and restore

Back up before every update. This works while the server is running:

```sh
(umask 077; docker compose exec -T database pg_dump -U null9 -Fc null9 > null9.backup)
```

Copy `null9.backup` to another machine, and keep it private: it holds every message
and a hash of every password. To put it back:

```sh
./restore.sh null9.backup
```

This replaces everything on the server with what is in the file, and everyone has to
sign in again. Password changes, bans and removals made after the backup are undone,
so repeat the ones that matter. If the file can't be read, nothing changes.

The keys in `deploy/secrets/` are not in the backup. Losing them is harmless,
because `setup.sh` makes new ones. Anyone who has them can join any call as anyone,
though call encryption is designed to keep the sound from them.

To replace the keys, delete `deploy/secrets/`, then run `setup.sh` and
`docker compose up -d --force-recreate`. Everyone must join again.

## What runs

| Part | Why | Licence |
| --- | --- | --- |
| Null9 server | Accounts, channels, messages and access to calls | See the [README](../README.md) |
| [PostgreSQL](https://www.postgresql.org/) | Stores accounts and messages | PostgreSQL Licence |
| [LiveKit](https://github.com/livekit/livekit) | Relays the calls | Apache 2.0 |
| [Caddy](https://github.com/caddyserver/caddy) | HTTPS, with certificates it renews itself | Apache 2.0 |

LiveKit has to know the machine's real addresses, so the servers use the machine's
own network. The database has no network at all: only the Null9 server can reach it,
through a shared folder. LiveKit's admin API is reachable only from the machine
itself. Logs leave out access tokens, but they do contain the network addresses of
callers. Callers can see the server's private network address as well as its public
one, so that people on the same network can connect directly.

The service on port 3478 is LiveKit's TURN server with all forwarding turned off, so
nobody can send traffic to other machines through it. The exact versions of all parts
are fixed in [compose.yaml](../deploy/compose.yaml).

## Test a change to the packaging

`deploy/test.sh` starts a throwaway server, signs in, restores a backup, places a
short call with LiveKit's own test tool, and removes it all again. It uses ports
18080 and 18443 in place of 80 and 443, needs 3478 and 7879 to 7882 free, and refuses
to run while a Null9 server is set up in that folder or running on the machine.
