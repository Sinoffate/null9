# 0020: Restart the group's game servers from the app

**Status:** Accepted, 2026-12-30. The project owner picked the feature, and `security-engineer` agreed to
this design. The program that restarts gets a review of its own.

## Context

The [plan](https://github.com/Sinoffate/null9/pull/549) for 0.5.2 has a panel with the group's own
game servers: whether each one runs, how many people play, and a button to restart it. They run in
Docker, on the same machine as Null9.

Two things about that are dangerous:

- **Asking a game server** means sending packets into the host's home network and reading what
  comes back. If the Null9 server did that, whoever broke into it, or into an admin's account,
  could look around in that network.
- **Restarting one** takes Docker, and whoever can give orders to Docker controls the machine.

## Decision

Two small programs run beside the Null9 server, if the host turns them on. One asks, the other
restarts. Neither listens on anything, and the Null9 server does neither job itself.

### The host's list

The host writes `deploy/game-servers.conf` on the machine:

```ini
[friends-world]
name = Friends' world
game = Minecraft
ask = minecraft this-machine:25565
join = play.example.org:25565
container = minecraft
show-names = yes
```

- The word in brackets is the game server's **id**: up to 32 lower-case letters, digits and hyphens.
- `ask` is a protocol, `minecraft` or `valve`, and one address. `join` is the address that members see.
  `container` lets the app restart that container. Each of these is optional, but one of `ask` and
  `container` has to be there.
- `deploy/game-servers.sh on` checks the list, says which containers people will be able to
  restart, and starts the programs. `on` starts the one that restarts only if a `container` is listed.
  A change counts after running `on` again. `off` removes both.
- The Null9 server can't read or write this file. The app can't add a game server or change one.

### What each program can reach

| | Asks | Restarts | Null9 server |
| --- | --- | --- | --- |
| Network | Its own, outgoing | None | As before |
| Docker's socket | No | Yes | No |
| The host's list | Reads | Reads only ids and containers | No |
| `games/players` | Writes | No | Reads |
| `games/request` | No | Looks and deletes | Writes |
| `games/running` | No | Writes | Reads |

- They are containers of a project of their own, with a read-only system. Neither gets a secret,
  `deploy/secrets/` or the database.
- The one that asks runs without any rights. It reads at most 160 KB from a game server, takes only
  the fields it knows, cuts long texts, and drops control characters. The
  Null9 server checks its file in the same way, because this program is the one that reads what strangers send.
- It asks every 30 seconds and keeps no history.
- Because it has a network of its own, `127.0.0.1` is not the machine for it. `this-machine` is a
  name for that. So it can't reach programs that listen only on the machine itself, such as the
  Null9 server and the media server.

### The request says nothing

To ask for a restart, the Null9 server leaves an empty file `games/request/<id>`.

- The program goes through **its own list** and looks whether something has the name of each id. It never
  lists the folder, opens a file in it, or follows a link, so nothing that the Null9 server
  writes ends up in a command. It removes what it finds, also when it starts, so an old request counts for nothing.
- It runs one command, `docker restart`, with the container's name from the list.
- **Only a container that runs is restarted,** and only one with exactly the listed name. One that the host
  stopped stays stopped. One of Null9's own counts as missing, also if it got that name later.
- **The game gets time to save:** two minutes, or up to ten if the container asks for more, before Docker
  ends it.
- At most four restart at the same time. The others wait.
- **Each game server at most once in 10 minutes.** The program keeps those times where the
  Null9 server can't write, so they also hold after it restarts itself.
- It reports for each id only `running`, `stopped`, `missing` or `restarting`, and when it was last
  restarted. Errors of Docker stay in its own log.

**Someone who took over the Null9 server can therefore restart the listed game servers, each once in
10 minutes, and nothing else.**

### Who may do it

- One installation can hold servers of different groups. So an account that can create servers, which
  is what the host has, first chooses which listed game servers a Null9 server shows. That
  person must also have `manage_server` there. Nothing shows by itself.
- **Members of that Null9 server** see its game servers.
- **`restart_game_servers`** is a new permission. Nobody but the owner and administrators has it
  at first, and no broader permission includes it.
- Every restart is in the server's log, with who asked for it.
- **Members see who restarted a game server last, and when,** so that they know whom to ask. They
  see it for the game servers that they can see, and nobody sees earlier ones outside the log.
- **It does not ask for the password again.** The worst that a stolen session with this permission can do is end
  games, once in 10 minutes, and the log shows it. The app says how many people are playing and asks
  before it sends the request.
- One function in the Null9 server decides who may see a game server, for the list and for a restart
  alike. A [closed section of the game shelf](https://github.com/Sinoffate/null9/issues/580) will add its rule there.

### Names of players

They stay out unless the host writes `show-names = yes` for that game server, because people who
don't use Null9 may play there too. Without it, the program that asks never writes them down.
Nothing about players is stored in the database or logged.

## What this does not stop

- **With Docker's socket, the program that restarts is as powerful as root.** The limits are what its
  script does, not walls around it. So the script stays short, is part of its image, and any
  change to it needs a security review.
- **The host can list any container,** also one of Null9's own. `on` refuses those of Null9.
- **A game server can lie** about its players, map and name.
- **A restart can lose progress** if the game does not save when it is told to stop.

## What follows

- `docs/self-hosting.md`, the security model and `docs/server-api.md` describe it in the pull requests that
  build it.
- Updating the Null9 server never changes the two programs. The host runs `on` again for that.
- Game servers that don't run in Docker can be shown but not restarted.

## Other ways we looked at

- **A ready-made [filter for Docker's socket](https://github.com/Tecnativa/docker-socket-proxy)**
  allows stopping and killing together with restarting, for all containers.
- **One program for both jobs** would put Docker's socket next to code that reads what strangers send.
- **Numbers instead of ids** would point at another game server after the host changes the order of
  the list.
- **Addresses entered in the app** are easier for the host, but let a stolen admin account search
  the home network.
