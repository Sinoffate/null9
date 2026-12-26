# Run your own server

Null9's server runs in Docker, so it works the same on a home machine, a rented
server or a virtual machine. This runs the call server for the test client. There are no accounts or text
chat yet, and it is not ready for daily use.

## What you need

- A Linux machine you control, at home or rented, with a public IPv4 address.
  It must be x86-64 or 64-bit ARM.
- [Docker Engine](https://docs.docker.com/engine/install/) with the Compose
  plugin.
- A domain name, or a free dynamic DNS name, that points to that address. Apps
  need it for a trusted HTTPS connection.
- These ports open in the firewall, and forwarded if the server is behind a home
  router. Nothing else on the machine may use them.

| Port | Used for |
| --- | --- |
| 80 and 443, TCP | Getting the certificate, and joining calls over HTTPS |
| 7882, UDP | Voice, video and screen sharing |
| 7881, TCP | The same, for networks that block UDP |
| 3478, UDP | Telling an app its own public address, so that no outside company is asked |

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

`setup.sh` creates the server's keys on your machine and looks up its public
address from the domain. If that finds the wrong address, add the right one:
`./setup.sh voice.example.org 203.0.113.7`. Do the same,
then `docker compose up -d`, if your address changes. The keys are kept, but an
address you gave by hand is not, so give it each time.

The first start gets a free certificate from Let's Encrypt, which can take a
minute. Opening `https://voice.example.org` should then show "This is a Null9
server." with no certificate warning. Joining a call needs the test client, which is
not ready yet.

## Look after it

| To | Run in `deploy/` |
| --- | --- |
| See if it is running | `docker compose ps` |
| Read the logs | `docker compose logs` |
| Update | `git pull && docker compose up -d --force-recreate` (this ends calls in progress) |
| Stop it | `docker compose down` |

The one thing to back up is `deploy/secrets/`. Anyone who has it can join any
room, so store the copy somewhere private.

To replace the keys, delete `deploy/secrets/`, then run `setup.sh` and
`docker compose up -d --force-recreate`. Everyone must join again.

## What runs

| Part | Why | Licence |
| --- | --- | --- |
| [LiveKit](https://github.com/livekit/livekit) | Relays the calls | Apache 2.0 |
| [Caddy](https://github.com/caddyserver/caddy) | HTTPS, with certificates it renews itself | Apache 2.0 |

Both use the machine's own network, because LiveKit has to know its real
addresses. LiveKit's admin API is reachable only from the machine itself. Logs
leave out access tokens, but they do contain the network addresses of callers.
Callers can see the server's private network address as well as its public one, so
that people on the same network can connect directly.

The service on port 3478 is LiveKit's TURN server with all forwarding turned off, so
nobody can send traffic to other machines through it. The exact versions of both parts
are fixed in [compose.yaml](../deploy/compose.yaml).

## Test a change to the packaging

`deploy/test.sh` starts a throwaway server, places a short call through it with
LiveKit's own test tool, and removes it again. It uses ports 18080 and 18443 in
place of 80 and 443, needs 3478, 7880, 7881 and 7882 free, and refuses to run while a
Null9 server is set up in that folder or running on the machine.
