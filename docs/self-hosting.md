# Run your own server

Null9's server runs in Docker, so it works the same on a home machine, a rented
server or a virtual machine. It includes accounts, text chat and calls. Null9 is
still in testing, so expect faults. New to this? [Set up your first server](first-server.md) is the
short way through this page.

## What you need

- A Linux machine you control, at home or rented, with a public IPv4 address.
  It must be x86-64 or 64-bit ARM.
  Some internet providers share one address between customers. If `setup.sh` warns
  about an address between 100.64 and 100.127, ask yours for a public one.
- Docker Engine with its Compose and Buildx plugins, and Git if you
  [build Null9 yourself](#build-it-yourself). The next section installs them.
- A domain name, or a free dynamic DNS name, that points to that address. Apps
  need it for a trusted HTTPS connection.
- These ports open in the firewall, and forwarded if the server is behind a home
  router. Nothing else on the machine may use them, except that
  [another web proxy](#if-the-machine-already-has-a-web-proxy) can keep 80 and 443.

| Port | Used for |
| --- | --- |
| 80 and 443, TCP | Getting the certificate, and everything except media, over HTTPS |
| 7882, UDP | Voice, video and screen sharing |
| 7881, TCP | The same, for networks that block UDP |
| 3478, UDP | Telling an app its own public address, so that no outside company is asked |

## Install Docker

Ubuntu and Arch Linux are supported first, and every change to the server package is
tested on both. Other systems need Docker Engine 25 and Docker Compose 2.24
or newer, installed with [Docker's own steps](https://docs.docker.com/engine/install/).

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
  connections. One person can watch up to 15 at once, so the same goes for each of them. Apps
  ask only for those on their screen.
- **Cameras:** measured, about 0.1 Mbit/s for each camera in a small tile and each person who sees
  it. Ten people who all have a camera on need about 11 Mbit/s. A camera that someone makes large
  is up to 2.5 Mbit/s more for them. [More numbers](cameras.md).

## Start it

There are two ways, which end in the same server and the same folder. The first one is shorter and builds nothing. Take the
second one on ARM, or if you want to build from the source.

### Set it up with one command

It gets the finished server, asks five questions and starts everything. Go to the folder in which
Null9's own folder should be. Then run these two lines, the first to download the script and the second to run it. As
root, such as on Unraid, leave out `sudo`:

```sh
curl -fLO https://raw.githubusercontent.com/Sinoffate/null9/main/deploy/install.sh
echo "9d3c79f255049a80a56d7c3fba58f0353fed87f6ad9b4e341ddee42be89f05a1  install.sh" | sha256sum -c && sudo sh install.sh
```

Between the two, you can read what it does. The long number is the script's hash. If the second line says
`FAILED`, the script was changed a few minutes ago: reload this page, and run both lines again.

- **First it looks** for Docker, free space and ports that are taken, and says what to type for what is missing.
- **Then it asks** for your server's name, whether there is another web proxy, what people see about you, and whether you want
  [nightly backups](#back-up-every-night) and [updates from the app](#update-from-the-app). Each question says what it means.
- **At the end** it shows which ports to open and the setup code, with which you
  [make the first account](#make-the-first-account). Keep the code to yourself.

Good to know:

- **Until the first stable version is out, it takes the newest test version.** Those have faults. GitHub holds the key that signs them, so
  someone who breaks into Null9's GitHub account could put a harmful server there. Stable versions need a
  key that is kept offline.
- **It checks before it unpacks.** The script holds Null9's public key, and checks the signature and the hash of what
  it downloads. It contacts only GitHub and the places that Docker gets the other parts from, and they see your internet address.
- **If it stops, run it again.** It goes on where it was and keeps your answers and keys. On a machine that has a
  server it changes nothing.
- **It doesn't** install Docker, change your firewall or router, or touch other containers.
- **On Unraid,** install **Compose Manager Plus** from the Apps tab first. The server goes to
  `/mnt/user/appdata/null9`, and the script shows [what to enter in Nginx Proxy Manager](#unraid-with-nginx-proxy-manager).

### Build it yourself

```sh
git clone https://github.com/Sinoffate/null9.git
cd null9/deploy
./setup.sh voice.example.org && docker compose up -d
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

To see whether all is well, [check your setup](#check-your-setup).

### Make the first account

Now make the first account, which can create servers and invite people. Open the
[Null9 app](installing.md), enter your server's address with the username and password you
want, and press "Join server". The app sees that the server is new and asks for the setup
code. `setup.sh` showed it, and you can read it again:

```sh
cat secrets/setup-code
```

Do this soon, and keep the code to yourself: whoever uses it first controls the server. It
stops working once there is an account.

You can also make the account here, without the app. Type a password of at least 10
characters, which shows on the screen, press Enter, then Ctrl+D:

```sh
docker compose exec -T server /null9-server create-admin yourname
```

## Check your setup

Run this in `deploy/`, before the first start, a minute after it, or whenever something doesn't work:

```sh
./check.sh
```

It looks at Docker, the disks and memory, the parts of Null9, the ports, where the name leads and the certificate.
Each line is **fine**, **worth a look** or **broken**, and the last two say what to do and where this guide has more.

- **It changes nothing,** and asks no outside company. It only looks up your server's name and opens its address.
- **It can't see your router or a firewall.** Try a call with a phone that has Wi-Fi turned off, to be sure of the
  [ports](#what-you-need).
- **To ask for help,** run `./check.sh --for-help` and post what it says. It leaves out names and addresses. It never
  shows a key, code or token.
- **With a web proxy in front,** it also tries whether the proxy passes on live connections.
- **It needs `curl`** to look at the certificate. The rest works without.

These are common, and it names them:

| What it says | Why |
| --- | --- |
| Internet providers share such addresses between customers | You have no public address of your own, so nobody outside can reach you. Ask your provider for one, or use [Tailscale](#reach-it-over-tailscale) |
| The proxy doesn't pass on live connections | WebSockets are off in your [web proxy](#if-the-machine-already-has-a-web-proxy) |
| This machine can't reach itself by its name | Many home routers can't send you back to your own network. Then apps in your home can't connect by the name either. Look for "NAT loopback" or "hairpin NAT" in the router |

## If the machine already has a web proxy

The [one command](#set-it-up-with-one-command) asks about this. What follows is for doing it by hand, and for the proxy
itself. Null9 can share a machine with other containers. If a proxy such as Traefik, Nginx
Proxy Manager or Caddy already has ports 80 and 443, let it handle HTTPS for Null9
too. Pick a free port and give it to `setup.sh`, every time you run it:

```sh
./setup.sh --proxy-port 8480 voice.example.org && docker compose up -d
```

Then, in your proxy, send `voice.example.org` to `http://192.168.1.10:8480`, with your
machine's own address on the local network:

- Turn on WebSockets if the proxy has a setting for it. Calls and live updates need it.
- Let the proxy keep a quiet connection open for 20 minutes. Phones will use one for
  notifications. In nginx, this is `proxy_read_timeout 20m;`.
- Let the proxy get the certificate.
- Only web traffic goes through the proxy. Ports 3478, 7881 and 7882 still have to
  reach this machine directly.
- Don't forward the port you picked in the router: it has no HTTPS. If this machine has
  a firewall, allow the port from the proxy only.
- Open the address from outside your network and check that the proxy's access log shows
  the caller's real address. If it shows the same private one for everybody, anyone can
  get around the limit on password guesses.
- Then turn off that log for this name, or it will hold the tokens that let people join
  calls.

Null9 believes what the proxy says about who is calling, and any device on your local
network could claim the same. That only weakens the limit on password guesses.

### Unraid with Nginx Proxy Manager

Install **Compose Manager Plus** from the Apps tab, which adds `docker compose`. Then
open Unraid's terminal and use the [one command](#set-it-up-with-one-command), or build Null9 yourself:

```sh
mkdir -p /mnt/user/appdata/null9
cd /mnt/user/appdata/null9
curl -fL https://github.com/Sinoffate/null9/archive/main.tar.gz | tar xz --strip-components=1
docker build -t null9-server -f server/Dockerfile .
cd deploy
./setup.sh --proxy-port 8480 voice.example.org && docker compose up -d
```

`docker build` is a step of its own because the builder in some Unraid versions is too
old for `docker compose` to use. Now [check that it keeps running](#check-that-it-keeps-running).
Later, [update it on Unraid](#update-on-unraid) with the steps there.

In Nginx Proxy Manager, add a proxy host:

| Setting | Value |
| --- | --- |
| Domain name | `voice.example.org` |
| Scheme, address and port | `http`, Unraid's own address, `8480` |
| Websockets Support | On |
| Block Common Exploits and Cache Assets | Off |
| SSL | Request a new certificate, and turn on Force SSL |
| Custom Nginx configuration | `access_log off; proxy_read_timeout 20m;` |

If it answers "502 Bad Gateway", the proxy gets no answer from Null9. Ask Null9 from
Unraid itself, and then from inside the proxy, with Unraid's own address and the name of
your proxy's container:

```sh
curl http://127.0.0.1:8480
docker exec NginxProxyManager curl -m 5 http://192.168.1.10:8480
```

| What you see | What to do |
| --- | --- |
| "This is a Null9 server." twice | Correct the proxy host. The scheme is `http`, not `https`, and the address is Unraid's own, not `127.0.0.1` |
| The first one fails | Null9 isn't running. See `docker compose ps -a` and `docker compose logs caddy` |
| Only the second one fails | The proxy may have an address of its own on your network. Put it on the bridge network instead, or turn on "Host access to custom networks" in Unraid's Docker settings |

The proxy's own reason is at the end of its `/data/logs/proxy-host-<number>_error.log`.
"Wrong version number" there means that the scheme is `https`.

## Reach it over Tailscale

[Tailscale](https://tailscale.com/) is optional. It connects devices privately, with no
ports to open in the router. The company behind it runs the sign-in and helps devices
find each other, and everyone needs Tailscale on their own device. It must run on the
machine itself, not in a container. Null9's accounts and call encryption stay the same.

**Next to the public way:** run `setup.sh` and `docker compose up -d` again, exactly as
before. It finds Tailscale and then offers calls over it too. People still open the
public domain, so ports 80 and 443 stay open. Only callers without Tailscale need the
other ports. Do the same if you add Tailscale later. Everyone in a call is told the
server's Tailscale address, but only people on your Tailscale network can use it.

**Only over Tailscale:** no public address or open ports are needed. Turn on
[HTTPS certificates](https://tailscale.com/docs/how-to/set-up-https-certificates) for your
Tailscale network. That lists the machine's name in public records. Then use that name
and the machine's Tailscale address, from `tailscale ip -4`:

```sh
./setup.sh --proxy-port 8480 machine.example.ts.net 100.99.0.5 &&
  docker compose up -d && tailscale serve --bg 8480
```

Nothing else on the machine may use port 443 on the Tailscale address.

## Update

People who run the server can also [update it from the app](#update-from-the-app), once you
turned that on. By hand, pick the steps for your machine: [Unraid](#update-on-unraid), or
[any other Linux machine](#update-on-another-linux-machine). Do them in order, one block at
a time, and read what each one says before you go on.

- **Accounts, messages, files and settings stay.** Never delete `deploy/secrets/`.
- **Your server keeps running until the last command.** That one ends calls in progress and
  takes the server offline for about a minute. If an earlier step shows an error, stop
  there: the old version goes on as before.
- **Update the server before the apps** if the notes of a new version say that both changed.

### Update on Unraid

These steps are for a server that was [installed on Unraid](#unraid-with-nginx-proxy-manager)
as this page says. Nothing changes in Nginx Proxy Manager. Open Unraid's terminal.

**1. Make a backup.** This writes `null9.backup` and `null9-files.tar`, and replaces the
ones from last time:

```sh
cd /mnt/user/appdata/null9/deploy
(umask 077; docker compose exec -T database pg_dump -U null9 -Fc \
    --exclude-table-data=call_groups --exclude-table-data='direct_*' null9 > null9.backup)
(umask 077; tar -cf null9-files.tar -C files --exclude=./partial .)
ls -lh null9.backup null9-files.tar
```

The last line lists both files. `null9.backup` must not have the size 0.

**2. Download the new version** over the old one. Don't leave out the first line: in another
folder this makes a second copy, and your server stays as it is.

```sh
cd /mnt/user/appdata/null9
curl -fL https://github.com/Sinoffate/null9/archive/main.tar.gz | tar xz --strip-components=1
```

**3. Build it.** This takes a few minutes:

```sh
cd /mnt/user/appdata/null9
docker build -t null9-server -f server/Dockerfile .
```

It worked if there is no line with `ERROR` at the end. You can now
[try it on a copy of your data](#try-a-version-first) before anyone notices.

**4. Start the new version.** Put your own address in place of `voice.example.org`, and your
own port if you didn't pick 8480. It is the only line here that you have to change:

```sh
cd /mnt/user/appdata/null9/deploy
./setup.sh --proxy-port 8480 voice.example.org && docker compose up -d --force-recreate
```

If you gave `setup.sh` a second address when you installed, add it again after the first.
`grep NULL9_ .env` shows what you used last time. When `setup.sh` says "Start it with:
docker compose up -d", you don't have to: the second half of the line does it.

**5. Check it.** Wait a minute, then:

```sh
cd /mnt/user/appdata/null9/deploy
docker compose ps -a
```

All four parts should say "Up" for about a minute. If not, see
[Check that it keeps running](#check-that-it-keeps-running).

**6. Once only: keep a copy of the two-factor key.** If step 4 said "Created
secrets/two-factor-key", show the key and save it somewhere private, such as a password
manager:

```sh
cat /mnt/user/appdata/null9/deploy/secrets/two-factor-key; echo
```

[Back up and restore](#back-up-and-restore) says why. The backup from step 1 doesn't have it.

### Update on another Linux machine

Run these in the `null9` folder that you made when you [installed the server](#start-it).

**1. Make a backup** with the two commands under
[Back up and restore](#back-up-and-restore), in the `deploy` folder.

**2. Download, build and start the new version.** Give `setup.sh` everything you gave it the
first time, such as `--proxy-port 8480` or a second address:

```sh
cd deploy
git pull && ./setup.sh voice.example.org && docker compose up -d --build --force-recreate
```

If you set it up [with one command](#set-it-up-with-one-command), there is no Git in that folder. Then run this in the `null9` folder
in place of `git pull`, and the rest as above:

```sh
curl -fL https://github.com/Sinoffate/null9/archive/main.tar.gz | tar xz --strip-components=1
```

To [try it on a copy of your data](#try-a-version-first) first, run
`git pull && docker compose build && ./try-update.sh`, and then the line above.

**3. Check it,** and keep a copy of the two-factor key, as in steps 5 and 6
[for Unraid](#update-on-unraid).

### Try a version first

Once the new version is built, and before you start it, run this in the `deploy` folder:

```sh
./try-update.sh
```

It starts the new version on a copy of your database, while the real server goes on. After a
minute or so, or longer with a large database, it says one of these:

- **It starts,** and how long the change of the database took. Your server will be away for
  about that much longer than usual.
- **It does not start.** Then don't start it, and report the lines above that.
- **There is too little space.** It needs room for three times your database, and 2 GB that
  stay free. You can go on without trying.

The copy has no network and none of your server's keys, and is deleted afterwards. Shared files
are not part of it, and neither are your own settings. So it finds a version that can't use your
data, but not a mistake in `settings.env`.

### Update from the app

A small helper beside the server can install new versions when you press **Update server** in
the app. It is off until you turn it on, and needs an x86-64 machine.

**1. Update by hand once more**, with the steps above, so that the server knows about it.

**2. Turn it on** in the `deploy` folder. On Unraid, go there first with
`cd /mnt/user/appdata/null9/deploy`:

```sh
./app-updates.sh on
```

That is for stable versions, and stops with a message while there are none. To get every test
version instead:

```sh
./app-updates.sh on --test-versions
```

**Think twice about test versions.** They come out after every change and have faults. GitHub
holds the key that signs them, so someone who breaks into Null9's GitHub account could take
over your whole machine the next time you press the button. Stable versions need a key that is
kept offline.

**3. Press the button.** In the app, open the server's settings, then Updates, press **Check
for updates**, and then **Update server**. Only accounts that can create servers see it. It
asks for your password, and for a code if you use two-factor sign-in. Calls end, and the server
is away for a few minutes.

What the helper does:

- It installs only versions that Null9 signed and that are newer than yours. It checks that
  before it opens anything it downloaded.
- It [tries the new version on a copy of your database](#try-a-version-first) before it stops
  anything. If that does not start, it leaves your server as it is, and nobody is sent away. If there is
  too little space for a copy, the app says so, and pressing **Update server** again goes on without trying.
- It backs up the database to `deploy/backups/before-<version>.backup` and keeps the newest
  three. If the new version does not start, it puts everything back, and nobody has to sign in
  again. Shared files are not in there, so still make your own [backups](#back-up-and-restore).
- It contacts GitHub only after someone pressed the button. GitHub then sees your server's
  internet address.
- It replaces the files in `deploy/`, but not `settings.env`, `secrets/` or `files/`. Put your
  own changes to `compose.yaml` in a `compose.override.yaml` next to it, or they are lost.

Good to know:

- **It has full control of the machine,** because only that lets it start a new version. The
  Null9 server can't use that. It can only ask for an update.
- An update never changes the helper itself. When the notes of a version say that there is a
  new helper, update by hand and turn it on again.
- **An older helper doesn't try versions first.** Turn it on once more to get that: update by hand until
  there is a file `deploy/try-update.sh`, and then do step 2 again.
- If you installed with Git and update by hand later, run `git restore .` in `deploy` before
  `git pull`. It drops the files that the helper put there.
- A new main version of PostgreSQL has to be installed by hand. The app says so, and nothing
  changes until then.
- To see what it did, run `docker logs null9-updater-updater-1`. If a version did not start, the
  last lines of its log are in there too.
- To turn it off, run `./app-updates.sh off`.

#### If going back failed too

The app then says to look at the server on its machine. Run the command from step 2 again
first: the helper tries once more to go back, and its log says how that went. If that doesn't
help, put the old version back by hand, with the version from the file's name. Everyone has to
sign in again:

```sh
./app-updates.sh off
tar -xf update/work/before.tar
docker tag null9-server:before null9-server:latest
docker compose down && docker compose up -d --wait database server
./restore.sh backups/before-0.3.1.backup
docker compose up -d
```

Once it works, delete `update/work` and turn the helper on again.

## Look after it

The app shows people who run the server which version it is and whether a newer one is out,
under Updates in the server's settings. Only accounts that can create
servers see it. The server never looks for new versions itself, so it contacts nobody for
this. Only [updating from the app](#update-from-the-app) does, after someone pressed the button.

| To | Run in `deploy/` |
| --- | --- |
| Find out what is wrong | `./check.sh`. See [Check your setup](#check-your-setup) |
| See if it is running | `docker compose ps` |
| Read the logs | `docker compose logs` |
| Update | See [Update](#update) |
| Set a forgotten password | `docker compose exec -T server /null9-server reset-password theirname` |
| Let in someone who lost their authenticator app, security key or smart card, and their recovery codes | `docker compose exec -T server /null9-server turn-off-two-factor theirname`. Make sure that it is really them. They sign in with their password and can turn it on again |
| Give a server to another member, if its owner is gone and picked no [stand-in](stepping-in.md), or an account was stolen | `docker compose exec server /null9-server give-server "Name of the server" theirname`. It shows what it will do and asks for the name of the server once more. If something changed while you typed, it does nothing and says so |
| Delete someone's account | `docker compose exec -T server /null9-server delete-account theirname`. See [below](#delete-an-account) |
| See how the nightly backups do | `./backups.sh status`. See [Back up every night](#back-up-every-night) |
| Stop it | `docker compose down` (adding `--volumes` deletes every account and message) |

To find out why something failed, search the logs for the number that belongs to the request,
such as with `docker compose logs server | grep <number>`. [Debug logs](debug-logs.md) says what the
server writes down, and what it never does.

### Check that it keeps running

About a minute after installing or updating, run `docker compose ps -a`. All four, `server`,
`database`, `livekit` and `caddy`, should be "Up" for about a minute.

If `livekit` says "Restarting" or only a few seconds, people can sign in and chat, but not
join calls. `docker compose logs --tail 5 livekit` says why. "Address already in use" means
that another program has the port in that line. In versions from before 27 December 2026, it
can also mean that "Host access to custom networks" is on in Unraid. Update, or turn it off.

### Before the machine runs full

The server looks once a minute at how full its disks and memory are, how busy the processor and the
network are, and how many people are in calls. It warns accounts that can create servers when a disk has 15%
left, and again at 5%, and when memory stays short. The app shows each warning once as a notification, and all the
numbers in the server's settings, under "Health". Until version 0.5.0 is out, that needs a test version of the app with
"Try what comes after 0.5.0" turned on. `docker compose logs server | grep "running short"` shows the warnings too.

To be warned before the upload is full too, say in `deploy/settings.env` how much your line can send, in Mbit/s,
then run `docker compose up -d`:

```sh
NULL9_UPLOAD_MBPS=40
```

- It counts everything that the machine sends, also to other devices at home and from other programs.
- The numbers stay in the database for 7 days. They say how many people were in calls, never who, and nothing leaves the machine.
- If the whole machine is off, it can't warn you.
- On a disk with ZFS, Linux counts its cache as used memory, so a warning about memory can come too early.
- The disk of the database is measured where Docker keeps its volumes. If you moved the `database` volume alone to
  another disk, put this in `deploy/compose.override.yaml`, with any folder on that disk:

  ```yaml
  services:
    server:
      environment:
        NULL9_DATABASE_DISK: /database-disk
      volumes:
        - /mnt/other-disk/empty-folder:/database-disk:ro
  ```

### Say who runs it

Before people make an account, the app shows who runs the server, how to reach them and the
youngest age allowed. `setup.sh` asks for the first two. Keep `&&` between it and the next
command, or a pasted command could become the answer. To change them, edit
`deploy/settings.env`, then run `docker compose up -d`:

```sh
NULL9_HOST_NAME="Example group"
NULL9_HOST_CONTACT="null9@example.org"
NULL9_YOUNGEST_AGE=16
NULL9_PRIVACY_URL="https://example.org/privacy"
```

- **Anyone on the internet can read these,** and programs collect such addresses. Use an
  address made for this, not your private one.
- The app states the age and never asks anyone for theirs. Laws about children differ by
  country, and allowing people under 16, or under 13 in the United States, can bring duties
  for you. Ask a lawyer before you lower it.
- The last one is optional.
- Put a backslash before any `"`, `\` or `$` in the text.

### Let people ask for films and series

If you run [Seerr](https://docs.seerr.dev/) with a Plex server, a Null9 server can tell its members
where it is, so that they can [ask for films and series](media-requests.md) in the app. Until 0.5.0,
only test versions of the app have this, behind the switch "Try what is coming in 0.5.0". Enter the
address in the server's settings, under "Server". What it needs:

- **An HTTPS address for Seerr that members can reach,** without a path, such as
  `https://requests.example.com`.
- **Only enter the address of a Seerr that you, or someone you trust, controls.** Everyone who signs in
  there gives it a token that opens their entire Plex account. If the name ever ends up with
  someone else, they could collect those tokens, so take the address out before you give up the name.
- Seerr's setting "Enable New Plex Sign-In" lets in people who have access to your Plex server and are
  new to Seerr. Without it, add them there first.

**If you are a member:** a separate, free Plex account that has only the group's library shared with
it is safer than your main one. Whoever misuses its token then gets little.

### Let people ask your own AI

If a program such as [Ollama](https://ollama.com/) runs a model on a machine of yours, people can write
`@ai` and a question in a channel, and the answer comes in a thread. It is off until you connect a
model here, and then until someone who may manage the server allows it in a channel.
[Asking your own AI](own-ai.md) says what the model gets, and what it never gets. The app only shows
it to people who chose "Try what comes after 0.5.0".

1. Install Ollama on the machine that runs Null9, and load a model that fits its memory, such as with
   `ollama pull <model>`.
2. **Keep the text on your machine.** Ollama can also use models that run at a company. Turn that off
   with `sudo systemctl edit ollama.service`. This also closes the network to it, so that a trick in a
   message can't make it reach anything else:

   ```ini
   [Service]
   Environment="OLLAMA_NO_CLOUD=1"
   IPAddressDeny=any
   IPAddressAllow=localhost
   ```

   Then run `sudo systemctl restart ollama`. Its log then says `Ollama cloud disabled: true`. To load another model later,
   take out the last two lines for that time. With another program, check in its own guide that it
   passes nothing on. **Null9 can't check any of this,** and tells members so.
3. Add this to `deploy/settings.env`, then run `docker compose up -d`:

   ```sh
   NULL9_AI_URL=http://127.0.0.1:11434
   NULL9_AI_MODEL="the name from ollama list"
   NULL9_AI_NAME="A small model on the server at my home"
   ```

- **Members read the last line** before they ask, marked as your words. Say what it is and where it runs.
- `NULL9_AI=off` turns it off everywhere. After any change here, each channel that allows the AI
  counts anew if it was off in between: it never gets what people wrote before.
- **Any program works that speaks the same way as OpenAI's chats,** as Ollama, llama.cpp and vLLM do. If
  it wants a key, put that alone in `deploy/secrets/ai-key`, then run
  `docker compose up -d --force-recreate server`.
- **Only private addresses work:** the same machine, your home network and Tailscale. Null9 refuses all others.
- On another machine in your home network, others in that network could read along, unless the
  address starts with `https://` and has a certificate that browsers accept. Tailscale is the easier way: it encrypts
  everything. Never open the port of the model to the internet, because Ollama asks nobody for a password.
- Ollama uses much memory and processor time while it answers. If calls suffer, use another machine.

### Post news of games

The server can post in a channel when a game on Steam gets an update. For this, **your server contacts
Steam,** at `api.steampowered.com`. It is off until you turn it on. Add this to `deploy/settings.env`, then run
`docker compose up -d`:

```sh
NULL9_GAME_NEWS=on
```

- Someone who may manage the server then chooses the games and a channel for each, under "Game news" in the
  server's settings. **In the app this is still behind a switch,** "Try what comes after 0.5.0", which only test versions have.
- **Steam sees** the internet address of your server and which games it asks about, at most every 30
  minutes for each. It sees nothing about people. Without a chosen game, it is never asked.
- It needs no account and no key. The log says at each start that it is on.
- `NULL9_GAME_NEWS=off` stops it. What was posted stays.

### Show your game servers

If your group plays on game servers of its own, Null9 can tell whether each one runs, how many people
play and which map it is on. People you trust can also restart them from the app.
It is off until you turn it on. So far, only test versions of the app show it.

1. In `deploy/`, run `./game-servers.sh on`. The first time, it only makes `game-servers.conf` with an
   example.
2. Write your game servers into that file, as below.
3. Run `./game-servers.sh on` again. It asks each one and shows what it answers. Members can't see
   anything yet.
4. In the app, open "Server settings" and then "Game servers", and choose which of them that server shows. That takes an account
   that can create servers and may manage that server. People then see "Game servers" above the channels.

```ini
[friends-world]
name = Friends' world
game = Minecraft
ask = minecraft this-machine:25565
join = play.example.org:25565
container = minecraft

[island]
name = The island
ask = valve this-machine:28017
show-names = yes

[factory]
name = Factory
game = Factorio
container = factorio
```

| Line | Meaning |
| --- | --- |
| `[friends-world]` | A short name of your choice: small letters, digits and hyphens. Keep it, because Null9 remembers what you chose by this name |
| `name` | What people see |
| `game` | Which game it is, for people to see. Can be left out |
| `ask` | `minecraft` for Minecraft Java, or `valve` for most games on Steam. Then the address and port to ask. `this-machine` stands for the machine that Null9 runs on. `127.0.0.1` does not work. Can be left out if there is a `container` |
| `container` | The name of its Docker container, as `docker ps` shows it. It lets people [restart it from the app](#restart-them-from-the-app). Leave it out if they should not |
| `join` | Where people join. Every member of that Null9 server sees it, so leave it out if they should not |
| `show-names` | `yes` shows the names of who plays. `no` unless you change it, because some of them may not use Null9 |
| `show-count` | `no` hides how many play, for a game that always says 0 |

| Game | `ask` | Good to know |
| --- | --- | --- |
| Minecraft Java | `minecraft`, port 25565 | Needs `enable-status=true` in `server.properties`, which is normal |
| Rust | `valve`, the port of `server.queryport` | |
| Killing Floor 2 | `valve`, the query port, normally 27015 | |
| Valheim | `valve`, the game's port and 1 more, normally 2457 | Only with `-public 1`, which also puts it in the public list. With crossplay it always says 0 |
| Factorio, Terraria | | Can't be asked this way. With a `container`, Null9 shows whether it runs |

- **Tried so far,** on 30 December 2026: a real Minecraft Java server, version 1.7.9, with nobody, with two
  people and stopped. Null9 said the same as the server each time. The games with `valve` were only
  tried against a stand-in that follows Valve's description.
- **If one does not answer,** check that its container publishes that port. For `valve` that is UDP.
- `./game-servers.sh check` asks them once and changes nothing.
- Run `on` again after a change to the file, and after an update of Null9. `off` stops it.
- A program of its own asks them twice a minute. It has no control over Docker, and nothing about
  who played is kept. The [security model](security-model.md#game-servers) has more.

#### Restart them from the app

Each game server with a `container` line can be restarted from the app. Without such a line, this part
does not run at all.

- **Who can:** the owner and administrators of a Null9 server that shows it. They can give others the
  permission to restart game servers. The server's log says who did it.
- **The game gets two minutes to save** when Docker tells it to stop. If yours needs longer, set
  `stop_grace_period` in its compose file, or `--stop-timeout` with `docker run`. Up to ten minutes count.
  Try once whether your game really saves then: some don't.
- Each one can be restarted once in 10 minutes, and only while it runs. One that you stopped stays stopped.
- **Only the containers in your list.** The name has to be exactly the same. A new container with that name counts
  too, so that it still works after you update the game. The list changes only when you run
  `./game-servers.sh on`; nobody can change it from the app.
- **The program that does this has full control of the machine,** because Docker gives nothing less. It has no
  network, and the Null9 server can only ask it to restart something in your list. To see what it did, run
  `docker logs null9-game-servers-restart-1`.

### Set the clock

Two things on a server follow a clock. It [celebrates days](server-api.md#celebrations) that its members picked, at 9 in the
morning, and the points of a [prediction](server-api.md#predictions) are gone at 6 in the morning. That is in UTC, which can be in the
middle of your evening, until you say in `deploy/settings.env` whose clock counts. Then run `docker compose up -d`:

```sh
NULL9_TIME_ZONE=Europe/Berlin
```

- The name is one from the [list of time zones](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones). With
  one that doesn't exist, the server uses UTC and says so in its log.
- Celebrations and predictions are not in a release yet. In a test version, turn on "Try what comes after 0.5.0" on
  the page "Updates".

### Delete an account

People can delete their own account. You can do it for them, for example when a parent asks:

```sh
docker compose exec -T server /null9-server delete-account theirname
```

It shows how much will go, and waits until you type the username again. This erases their
name, messages, files, reactions and votes for everyone, and can't be undone.

- If they own servers here, it lists them and stops. Add `--give-servers-to anothername` to
  hand them to someone who is a member of all of them.
- The last account that can create servers can't be deleted. Make another one first, with
  `create-admin`.
- Backups you made before still hold everything. Delete old ones when you no longer need
  them. If you restore one, the account is back, so delete it again.

### Reports that only you can read

People can report messages, files and other people. Moderators of the server handle most
reports in the app. These come only to you, and no moderator, administrator or owner learns of
them:

- sexual abuse or other harm to a child
- intimate images shared without consent
- anything about the owner of a server

When one comes in, and at each start while one is open, the server writes "there is a report
that only you can read" to its output. **Nothing notifies you**, so run this at least once a week,
and every day on a server with strangers. The app tells people that it can take days until someone reads such a report:

```sh
docker compose exec -T server /null9-server reports
```

Each report has a code such as `K7QM`. To read it, and then to act on it:

```sh
docker compose exec -T server /null9-server report K7QM
docker compose exec -T server /null9-server report K7QM hide
docker compose exec -T server /null9-server report K7QM close
```

- `hide` takes the message away from everyone at once, and `show-again` brings it back. The text
  and files stay with the report.
- Reports can keep files up to half of `NULL9_MAX_FILES_GB`. If the report says that there was no
  room for a file, it goes when its message is deleted. `hide` keeps it all the same.
- If a moderator passed the report on to you, it says who.
- `report K7QM file 1 > copy` writes a copy of a file. **Don't open or copy anything that may show
  abuse of a child** unless the authority you report to asks for it. In many places that is a
  crime even for you. The report says who, when, where and which file, without showing it.
- The server notes each time that a report is read or a file is copied, and shows that in the report.
- To remove the person, ban them in the app or [delete their account](#delete-an-account). The
  report stays whole, with its files and their username, also if they delete the account
  themselves or the owner deletes the server.

**What the law may ask of you.** Learning of sexual abuse of a child can bring duties, and
deleting everything can break them.

1. Hide the message. Don't pass the material on to anyone else, also not to moderators.
2. Report it. In the United States that is the [CyberTipline](https://report.cybertip.org/), and
   providers have to. Elsewhere, contact the police or your national hotline.
3. Keep the report for as long as the law or the authority asks. Null9 keeps it for a year from when it
   came to you, which is our choice and no legal advice. Set the time that your law asks for. Change the end date with `keep` and a number of days from now,
   up to 730. You can repeat that. With `keep 0` it is erased within the hour, for good:

   ```sh
   docker compose exec -T server /null9-server report K7QM keep 400
   ```

4. Ask a lawyer where you live, before you need the answer.

[Backups](#back-up-and-restore) hold the reports and their files too, for as long as you keep
them. Keep them as private as the server itself. That goes for the
[nightly backups](#back-up-every-night) and a [spare machine](spare-server.md) too. They also hold the files
that only a report still keeps, for example once their message is hidden.

### Guests

Members with the right to do so can let someone without an account into [one call](guests.md) for up to a day.
To turn that off for the whole machine, and to end every open pass, put this line in `deploy/settings.env`,
then run `docker compose up -d`:

```sh
NULL9_GUESTS=off
```

### Sign in with your own login service

If your group has one login for everything, with [Authentik](https://goauthentik.io/), [Authelia](https://www.authelia.com/) or
[Keycloak](https://www.keycloak.org/), people can use it for Null9 too. **In the app this is still behind a switch,** "Try what comes after 0.5.0", which only test versions have.
Everyone else doesn't see it yet. [The design](own-login.md) says how it works.

**Before you start:**

- **To remove someone, remove them in Null9 too.** With Authentik and Keycloak, disabling them there is enough within an hour. **With Authelia alone,
  they can stay in for up to a day.**
- **Whoever controls your login service can sign in to Null9 as anyone who uses it.** Protect it at least as well as Null9.
- An account that uses it has no Null9 password any more. One account that can create servers always keeps its password, for the day
  your login service is broken. Give it a long one.
- Other services such as these may work too. The test in step 4 tells.

**1. Add Null9 at your login service,** as a client with a secret ("confidential"), with the code flow and PKCE (S256). In these addresses, put your own
domain, and add the port if yours isn't 443:

| What | Value |
| --- | --- |
| Where it sends people back to (redirect URI) | `https://voice.example.org/api/v1/own-login/back` |
| Back-channel logout | `https://voice.example.org/api/v1/own-login/logout` |
| Scopes | `openid` and `offline_access`, and no others |

And, depending on the service:

- **Authentik:** choose a signing key. Allow the grant types `authorization_code` and `refresh_token`. Set the logout method to "Back-channel". Taking away someone's access to
  the application is not enough to put them out. Disable or delete them.
- **Keycloak:** turn on "Backchannel logout session required" and "Backchannel logout revoke offline sessions". Take `profile` and `email` off the client's default scopes.
- **Authelia:** it has no logout messages. Null9 stays off without the third line below, because Authelia would let people in for good who were removed. If your people are in a file, also set `watch: true` for it.

  ```yaml
  identity_providers:
    oidc:
      lifespans:
        custom:
          null9: {refresh_token: 30d}
      clients:
        - client_id: null9
          client_name: Null9
          client_secret: "the hash of the secret, as Authelia's guide says"
          access_token_signed_response_alg: RS256
          lifespan: null9
          require_pkce: true
          pkce_challenge_method: S256
          redirect_uris: ["https://voice.example.org/api/v1/own-login/back"]
          scopes: [openid, offline_access]
          grant_types: [authorization_code, refresh_token]
          response_types: [code]
  ```

**2. Put the client secret into `deploy/secrets/login-client-secret`,** alone in that file. Run `setup.sh` first if the file isn't there.

**3. Add this to `deploy/settings.env`,** then run `docker compose up -d --force-recreate server`:

```sh
NULL9_LOGIN_SERVICE=https://login.example.org
NULL9_LOGIN_CLIENT_ID=null9
```

- The first is the **issuer**, exactly as your service writes it, also with a `/` at the end if there is one. Authentik calls it "OpenID Configuration Issuer", and Keycloak's looks
  like `https://login.example.org/realms/home`.
- `NULL9_LOGIN_NEW_PEOPLE=everyone` lets anyone who can sign in there make a Null9 account without an invite.
- If your login service has a certificate from an authority of your own, put the certificate **of that authority** into `deploy/secrets/login-ca.pem`. One that the service
  signed for itself often can't be used.

**4. Test it.** Make a person at your login service who is only for this test. Then run this, and do what it says. It takes about 3 minutes:

```sh
docker compose exec server /null9-server test-own-login
```

It goes through a sign-in, a renewal and two fresh sign-ins. Then you disable the test person, and it checks that they really are out. **Null9 uses your login service only after
all of that worked.** If something is missing, it says what.

**If your login service is broken,** people who are signed in stay in for a day. After that their devices wait until it works again. If someone has to get in without it, give them a password. That also ends the tie to the
login service:

```sh
docker compose exec -T server /null9-server reset-password theirname
```

**If you change to another login service,** or its address changes, do steps 1 to 4 for the new one. Then run this, which signs out everyone who used the old one and shows a code for each of them.
Give each person their own code. It works once, for 7 days:

```sh
docker compose exec server /null9-server untie-all
```

### Shared files

Files that people share are kept in `deploy/files/`. Each one can be up to 100 MB, with
2 GB for each person and 10 GB in all. To change that, put any of these lines in
`deploy/settings.env`, then run `docker compose up -d`:

```sh
NULL9_MAX_FILE_MB=100
NULL9_MAX_PERSON_FILES_GB=2
NULL9_MAX_FILES_GB=10
```

The locked backup of someone's private messages can take up to 500 MB more, or 1 GB for a moment
while an app replaces it. It counts in the space for all, not in that for each person.

If another web proxy is in front, it may have an upload limit of its own.

The emoji that people add to a server are in the database, with 50 MB for each server. The
line `NULL9_MAX_EMOJI_MB=50` changes that.

The GIFs that a server keeps for everyone are in `deploy/files/` too, on top of the space above:
500 MB for each server, which `NULL9_MAX_GIFS_MB=500` changes. Backups of the files hold them.

### Back up every night

A small program next to the server can back it up every night, and once a week try whether the
newest backup works. It is off until you turn it on. Update the server first, if it is from
before 31 December 2026. Then, in the `deploy` folder:

```sh
./backups.sh on
```

**A backup on the same disk is lost with that disk.** So name a second folder too, on another
disk or a network drive:

| Machine | For example |
| --- | --- |
| Ubuntu or another Linux | `./backups.sh on --copy-to /mnt/backupdisk` |
| Unraid, a disk or share of its own | `cd /mnt/user/appdata/null9/deploy`, then `./backups.sh on --copy-to /mnt/disks/backupdisk` |
| Unraid, another machine's share | The same with `/mnt/remotes/NAS_backups` |

On Unraid, a disk or share that Null9 is not on has to be connected first, with the Unassigned
Devices plugin. A share under `/mnt/user` also works, if its files are on another disk than
`appdata`. The warning about the same disk can be wrong there, because Unraid shows all of them as one.

The backups go into a folder `null9-backups` in there, which only the server's own user and root can read. If
a drive can't keep others out, the command stops and says with which options to connect it.

To see how it went, or to do it now:

```sh
./backups.sh status
./backups.sh now
./backups.sh test
```

What it does:

- **Every night at 3** by the machine's clock, it backs up the database and the shared files to
  `deploy/nightly`. If that fails, it tries again every hour. Files that didn't change take no more space.
- **It keeps 7 days and 4 weeks:** the newest backup of each of the last 7 days, and of each of
  the last 4 weeks.
- **Once a week it tests the newest backup.** It restores it into an empty database of its own, compares the number of
  rows in every table, checks each shared file, and starts the Null9 server on it. Then it deletes
  that database. The real one is never touched.
- **It never fills a disk.** When less than 2 GB would stay free, it makes no backup and says so. A test
  needs about three times the size of the database for a few minutes, on the disk where Docker keeps its data.
- **It has no network and no control over Docker.** It leaves out the same things as
  [a backup by hand](#back-up-and-restore), and the keys in `deploy/secrets/`. **Keep a copy of
  `secrets/two-factor-key` yourself.**

Good to know:

- **What people delete stays in the backups** until those are deleted, up to 4 weeks later. That includes deleted
  accounts. While no new backup can be made, the old ones stay longer. Once you turn the backups
  off, nobody deletes the old ones but you.
- **The app tells you when a backup or a test fails,** and when there was no good backup for 3 days. The page "Health"
  shows the last good ones. Both need [the same as the other warnings](#before-the-machine-runs-full).
  `./backups.sh status` says it too.
- If the second disk was not connected, the backups go on without it. Once it is back, the newest one is
  copied within the hour.
- If you [update from the app](#update-from-the-app) with a helper from before 31 December 2026,
  turn that on again after updating by hand. Otherwise the weekly test uses the old version of the server until
  you run `./backups.sh on` again.
- To change the numbers, put any of these lines in `deploy/settings.env`, then run `./backups.sh on`. With
  0 weeks, nothing is kept longer than the days.

```sh
NULL9_BACKUP_DAYS=7
NULL9_BACKUP_WEEKS=4
NULL9_BACKUP_HOUR=3
NULL9_BACKUP_SPARE_MB=2048
```

**To restore one,** give `restore.sh` its folder, from `deploy/nightly/backups` or from
`null9-backups/backups` in the second folder. The name is the time, in UTC. What
[restoring](#back-up-and-restore) means is below:

```sh
ls nightly/backups
./restore.sh nightly/backups/2027-01-31T020000Z
```

On a new machine, first [build the server](#build-it-yourself) with your copy of `two-factor-key`.

`./backups.sh on --no-copy` stops using the second folder, and `./backups.sh off` turns it all off.
Neither deletes a backup.

### Back up and restore

[Backups every night](#back-up-every-night) are easier. This is how to make one by hand.
Back up before every update. This works while the server is running:

```sh
(umask 077; docker compose exec -T database pg_dump -U null9 -Fc \
    --exclude-table-data=call_groups --exclude-table-data='direct_*' null9 > null9.backup)
(umask 077; tar -cf null9-files.tar -C files --exclude=./partial .)
```

The first command leaves out calls that are going on, because an old copy could bring back
someone who was removed since. Do them in that order, so that every file a message
mentions is there. Copy both to another machine, and keep them private: they hold every
message and shared file, and a hash of every password. To put them back:

```sh
./restore.sh null9.backup null9-files.tar
```

This replaces all accounts and messages with the ones in the backup, and everyone has to
sign in again. If an owner has a [stand-in](stepping-in.md), all counts of days start anew. Only restore a backup that you made and kept yourself: whoever can change
the file controls the restored server.

Files shared since the backup stay on the disk, but nobody can open or delete them. If you
won't restore a newer backup, `./clear-files.sh` deletes them. It asks first.

Private messages that were waiting for someone's device, and files in them that it hadn't fetched, are
lost for that person.

Password changes, bans and removals made after the backup are undone, so repeat the ones
that matter. Accounts that were deleted since are back as well: delete them again. If a backup can't be read, nothing changes.

The keys in `deploy/secrets/` are not in the backup. Keep a copy of `secrets/two-factor-key`,
apart from the backup: without it, people with two-factor sign-in need a recovery code to get
in. To move to another machine, put it in `deploy/secrets/` there before you start the server.
Losing the others is harmless, because `setup.sh` makes new ones. Only the secret of your [login service](#sign-in-with-your-own-login-service),
if you use one, and the key of your [own AI](#let-people-ask-your-own-ai), if it has one, have to be put in again. Anyone who has them can join any call as anyone,
though call encryption is designed to keep the sound from them.

To replace the other keys, delete everything in `deploy/secrets/` but `two-factor-key`, `login-client-secret`, `login-ca.pem` and `ai-key`, then run `setup.sh` and
`docker compose up -d --force-recreate`. Everyone must join again.

### Keep a copy on a second machine

A second machine, the **spare**, can follow your server all the time: accounts, messages, shared
files and the keys that sign-ins need. If your server breaks, nothing but the last seconds is gone, and
the spare [takes its place](#let-the-spare-take-over) when you say so. It never does that by itself.

**First, know what you hand over:**

- **Whoever has the spare can read everything that your server can:** messages in channels, shared
  files, password hashes and the keys of authenticator apps. They can't hear calls or read private
  messages. So use a machine that only you, or someone you trust as much, controls. Encrypt its disk
  if it stands in someone else's home. Tell your members that there is a copy.
- **It is no backup.** A mistake is on the spare within seconds, and what people delete is gone there
  within a minute. Keep [making backups](#back-up-every-night), on your server. On a spare, `backups.sh`
  refuses.

What you need:

- A second Linux machine with the same kind of processor and at least as much disk space, with no
  Null9 server on it.
- Docker 28 or newer on both. `docker version` shows it. Unraid has it since 7.2.5.
- A private network between the two, such as [Tailscale](https://tailscale.com/) or WireGuard, on the
  machines themselves and not in containers. Two machines in the same home can use their local
  addresses. `spare.sh` refuses public addresses.
- **A public name of its own for the second machine,** such as `spare.example.org`, and the same open ports
  as for [your server](#what-you-need). Otherwise nobody can reach it when it takes over.
- If a machine has a firewall, let the other one reach its private address on TCP ports 7885 to 7888, on
  both. Never forward these in the router.

#### Add a spare

Run everything as root, or with `sudo`. On Unraid, the folder is `/mnt/user/appdata/null9/deploy`.

**1. Update your server,** with the [steps for updating](#update).

**2. Get Null9 on the second machine,** in the same version, but don't start it. Give `setup.sh` the name
of **your server**, and the public address of **the second machine**. If your server has `--proxy-port`, use
it here too.

On Ubuntu or Arch, [install Docker](#install-docker), then:

```sh
git clone https://github.com/Sinoffate/null9.git
cd null9/deploy
./setup.sh voice.example.org 203.0.113.9
docker compose build server
```

On Unraid, with **Compose Manager Plus** installed:

```sh
mkdir -p /mnt/user/appdata/null9
cd /mnt/user/appdata/null9
curl -fL https://github.com/Sinoffate/null9/archive/main.tar.gz | tar xz --strip-components=1
docker build -t null9-server -f server/Dockerfile .
cd deploy
./setup.sh --proxy-port 8480 voice.example.org 203.0.113.9
```

Leave out the `docker compose up -d` that `setup.sh` speaks of, and ignore its setup code. The next steps start
what is needed. With `--proxy-port`, point the web proxy for `spare.example.org` at this machine.

**3. On your server,** go to its `deploy` folder and ask for a code. It finds Tailscale by itself. For any
other private network, add the address that your server has in it, such as `./spare.sh add 10.8.0.1`:

```sh
./spare.sh add
```

The first time, the server is away for a few seconds. Leave the window open.

**4. On the second machine,** in its `deploy` folder, run this with its own public name, and paste the code.
Add its private address too if that is not from Tailscale:

```sh
./spare.sh join spare.example.org
```

Both machines now show a fingerprint. **Compare them, and type `yes` on your server only if they are the
same.** Then the second machine copies everything and says when it is done. The code works once, for 15
minutes. Don't send it to anyone.

**5. Look now and then** whether the copy is fresh, on either machine:

```sh
./spare.sh status
```

#### Look after a spare

- **If the spare is away,** your server goes on without waiting for it. `status` says so, and so does
  `docker compose logs spare-beat` after an hour and again after a day. The app doesn't yet.
- **After 7 days, or 5 GB of changes,** your server stops keeping what the spare missed, so that its own
  disk can't fill up. Then run `./spare.sh copy` on the spare, which copies everything again.
- **Update the spare first,** then your server. On Unraid, do steps 2 to 4 of
  [Update on Unraid](#update-on-unraid) on the spare, with the addresses from above. On other machines, run
  `git pull`, `setup.sh` with those addresses, `docker compose build server` and then
  `docker compose up -d --force-recreate`. The server there goes on waiting. The button in the app updates only your server. If you use it, run `./app-updates.sh on` once
  more after you update by hand to this version, so that it also restarts the tunnel.
- **After a new main version of PostgreSQL,** run `./spare.sh copy` on the spare.
- **If you use your own [login service](#sign-in-with-your-own-login-service),** the spare gets its secret when it joins. Copy the lines with `NULL9_LOGIN` from
  `deploy/settings.env` to the same file on the spare yourself, and `deploy/secrets/login-ca.pem` if you filled it. At the login service, also allow
  the address to send people back to with the public name of the spare, such as `https://spare.example.org/api/v1/own-login/back`. Without that,
  nobody can sign in with it after a takeover. If the service takes only one address for back-channel logout, change that one after a takeover.
  Until then, someone who is removed there is out within an hour and not at once.
- **[Game servers](#show-your-game-servers) are off after a takeover.** To show them again, copy `deploy/game-servers.conf` to the same place on the
  spare, correct the addresses if they differ from there, and run `./game-servers.sh on`. Containers on the old machine can't be restarted from there.
- **If you turned on [news of games](#post-news-of-games),** copy the line `NULL9_GAME_NEWS=on` to `deploy/settings.env` on
  the spare yourself too. Until a takeover, the spare asks Steam nothing. The same goes for the line `NULL9_TIME_ZONE` if you
  [set the clock](#set-the-clock).
- **If you add a `compose.override.yaml` later,** run `setup.sh` again on that machine, or it doesn't count.
- **If the private address of your server changes,** remove the spare and add it again. If only that of the
  spare or its public name does, run `./spare.sh renew 2` on your server and `./spare.sh join` with the new ones
  on the spare.
- **If you added a spare before it could take over,** it has to join once more. On the spare, run
  `docker compose down --volumes` and delete what is in `files`. Update both machines and start again with step 3.

#### Let the spare take over

On the spare, in its `deploy` folder:

```sh
./spare.sh take-over
```

- **If your server still runs,** it stops first, and the spare waits until it has everything. Nothing is lost,
  and people stay signed in. Calls end, and people can join them again a few seconds later. Do this before you
  repair or replace the machine.
- **If your server can't be reached,** the command stops and says so. Make sure that it is switched off or has no
  network, and add `--main-is-off`. The command says how old the copy is, because what was written after that is missing.
  If that is more than an hour, everyone has to sign in again.

**Is your server only cut off?** Then two run side by side until they can reach each other, and what people wrote on
the old one is left out. It stops by itself as soon as it hears of the takeover. So pull its plug if you are not sure.

Then:

1. **Let the name of your server lead to this machine,** where you bought the name. The app doesn't look for the
   spare by itself yet. Run `./spare.sh take-name` after that, so that the machine also gets a certificate for that name.
   With `--proxy-port`, point your web proxy at it instead.
2. **When the old machine is back, start it and run `./spare.sh copy` on it.** It serves nobody until then. It shows how
   much was written there that the other one doesn't have, and asks. Then it copies everything anew and is the spare. Its old
   database stays in `spare/aside` for 30 days, readable only by root. Private messages are not in it, as in every backup.
3. **Turn on what you had:** `./backups.sh on` and `./app-updates.sh on`.
4. **If the old machine won't come back,** shut it out with `./spare.sh remove 1`, which also replaces the keys that it has.
   `./spare.sh status` shows its number.

To go back to the first machine, run `./spare.sh take-over` there once it follows, and change the name again.

#### Remove a spare

On your server, with the number that `./spare.sh status` shows:

```sh
./spare.sh remove 2
```

It shuts the spare out and replaces the keys that it had. The server is away for a few seconds, and nobody has
to sign in again.

- **Save the new `secrets/two-factor-key`** as you did with the first one. Keep the old one with the backups you
  made before, because they need it.
- **Other spares need the new keys.** The command says what to run.
- **If you use your own [login service](#sign-in-with-your-own-login-service),** the old machine can still ask it as Null9. There, make a new client secret for Null9, end all its sign-ins,
  and take out the spare's address. Put the new secret into `deploy/secrets/login-client-secret` on your server and run `docker compose up -d --force-recreate server`. Then run `./spare.sh renew` for each spare that stays.
  Everyone who uses the login service signs in again.
- **The copy is still on the old machine.** Erase it there, in its `deploy` folder:

  ```sh
  docker compose down --volumes
  cd ../.. && rm -r null9
  ```

  That deletes the files, but they can stay readable on the disk for a while. Before you sell the machine or
  give it away, erase the whole disk.
- **If someone else has the machine now,** ask everyone to change their password and to set up their authenticator
  app again.

### Move to another machine

`move.sh` takes the whole server to a new machine, in one file that only that machine can open. Nobody has to sign in
again, and private messages go on. The old server turns itself off, and stays off.

Good to know first:

- **People can't use the server** from the moment the file is packed until it is open on the new machine.
- **With [a spare](#keep-a-copy-on-a-second-machine), you don't need this.** Add the new machine as a spare, let it take over,
  and remove the old one.
- **What moves:** accounts, messages, shared files, `settings.env` and the keys that sign-ins need, also those for your own [login service](#sign-in-with-your-own-login-service). **What doesn't:** nightly
  backups, a `compose.override.yaml` or `game-servers.conf` of your own, the web proxy, and the [update helper](#update-from-the-app).
- The new machine can have another kind of processor.
- Both machines need an internet connection once, to get [age](https://github.com/FiloSottile/age), which locks the file.
- Run everything as root, or with `sudo`. On Unraid, the folder is `/mnt/user/appdata/null9/deploy`.

**1. Update the old server,** with the [steps for updating](#update).

**2. Get Null9 on the new machine,** but don't make an account there. Give `setup.sh` the name that your server has already,
and the public address of **the new machine**. The name can still lead to the old one. Open
[the same ports](#what-you-need) for the new machine.

On Ubuntu or Arch, [install Docker](#install-docker), then:

```sh
git clone https://github.com/Sinoffate/null9.git
cd null9/deploy
sudo ./setup.sh voice.example.org 203.0.113.9
sudo docker compose build server
```

On Unraid, with **Compose Manager Plus** installed:

```sh
mkdir -p /mnt/user/appdata/null9
cd /mnt/user/appdata/null9
curl -fL https://github.com/Sinoffate/null9/archive/main.tar.gz | tar xz --strip-components=1
docker build -t null9-server -f server/Dockerfile .
cd deploy
./setup.sh --proxy-port 8480 voice.example.org 203.0.113.9
```

Then add the proxy host there, as for [a first server on Unraid](#unraid-with-nginx-proxy-manager).

**3. On the new machine,** in its `deploy` folder, make the key for this move:

```sh
sudo ./move.sh receive
```

It writes the file `move-request`, and shows a check of eight groups. Carry the file to the old machine, with `scp` or a disk. Nothing
in it is secret. Leave the window with the check open.

**4. On the old machine,** in its `deploy` folder, name that file, and a folder with room for everything, such as a disk that
you plugged in:

```sh
sudo ./move.sh pack /home/ann/move-request /mnt/disk
```

It asks for the check from the new machine. If it doesn't fit, someone may have changed the file, so start again with step 3. Then it says
how much there is to pack, and asks for your server's name. **From then on the server is off.** At the end it shows
where the locked file is, and a second check.

If anything goes wrong before the file is done, the server goes on as before. After a power cut, run `move.sh pack` again, or
`docker compose up -d` to let the server go on.

**5. Carry the file to the new machine, and open it there.** It counts for a day, or longer if you add `--days 7` in step 4:

```sh
sudo ./move.sh open /mnt/disk/null9-move-20270131T200000Z.age
```

It asks for the second check, puts everything in place, and asks once more before it opens the door. If it can't reach the
old machine, it also asks for the word that `sudo ./move.sh status` shows there. If it was cut short, run it again.

**6. Let the name lead to the new machine:** change its address at your domain's provider, or the ports that your router
forwards. Then look at the server in the app. Turn on [nightly backups](#back-up-every-night) and the
[update helper](#update-from-the-app) again if you had them. Keep a copy of `secrets/two-factor-key` from the new
machine, and delete the locked file.

**7. After a week, erase the old machine.** It still has everything, also all keys. In its `deploy` folder:

```sh
sudo ./move.sh erase
```

It only does that if the new server answers at your server's name. It says what it can't reach, such as backups on a second disk. Before
you sell the machine or give it away, erase the whole disk.

#### If you change your mind

- **Before you opened the file,** run `sudo ./move.sh undo` on the old machine. It goes on where it stopped, and the file is
  worthless. Run `sudo ./move.sh cancel` on the new machine.
- **Afterwards, better not.** `undo` refuses while the new server answers. If it doesn't, `undo` can still turn the
  old one on, but everything since the move is lost, everyone has to sign in again, and private messages start anew.
- **Never start a snapshot of the old machine** from before the move. It doesn't know that the server moved, so there would be
  two. Delete such snapshots.
- **Before you remove a spare from a server that moved here,** erase the old machine. Removing it changes the key that signs who
  is in charge, and then the new server wouldn't notice an `undo` on the old one any more.

#### If the server gets a new name

Move first, with the old name. Then run `setup.sh` on the new machine with the new name, and `docker compose up -d`. People have
to type the new address, and add their [security keys and certificates](security-model.md#security-keys) again.

## What runs

| Part | Why | Licence |
| --- | --- | --- |
| Null9 server | Accounts, channels, messages and access to calls | See the [README](../README.md) |
| [PostgreSQL](https://www.postgresql.org/) | Stores accounts and messages | PostgreSQL Licence |
| [LiveKit](https://github.com/livekit/livekit) | Relays the calls | Apache 2.0 |
| [Caddy](https://github.com/caddyserver/caddy) | HTTPS, with certificates it renews itself | Apache 2.0 |

LiveKit has to know the machine's real addresses, so the servers use the machine's
own network. The database has no network at all: only the Null9 server can reach it,
through a shared folder. With [a spare](#keep-a-copy-on-a-second-machine), it also has an inner network with
only the two ends of a tunnel in it. That tunnel, [Ghostunnel](https://github.com/ghostunnel/ghostunnel) under the Apache 2.0
licence, lets in only your other machines, and the database lets them do nothing but copy. They also reach the Null9 server
through it, to ask who is in charge.
[Moving](#move-to-another-machine) uses [age](https://github.com/FiloSottile/age) under the BSD 3-Clause licence, which `move.sh`
gets in a fixed version. It only runs while a file is locked or opened.
The [update helper](#update-from-the-app) and
the program for [game servers](#show-your-game-servers) run only if you turn them on.
So do the two parts for [nightly backups](#back-up-every-night): PostgreSQL's own tools, and a second
Null9 server that sees only the database of a test. Neither has a network.
LiveKit's admin API is reachable only from the machine
itself. Logs leave out access tokens, but they do contain the network addresses of
callers. Callers can see the server's private network address as well as its public
one, so that people on the same network can connect directly.

The service on port 3478 is LiveKit's TURN server with all forwarding turned off, so
nobody can send traffic to other machines through it. The exact versions of all parts
are fixed in [compose.yaml](../deploy/compose.yaml).

## Test a change to the packaging

`deploy/test_invite.py` opens the page behind an invite's link in Chrome or Chromium.

`deploy/test_check.py` tries `check.sh` on made-up machines, each with something else wrong. It needs no Docker.

`deploy/test.sh` starts a throwaway server, signs in, restores a backup, damages some, places a
short call with LiveKit's own test tool, and removes it all again. It uses ports
18080, 18443 and 18480 in place of 80 and 443, needs 3478 and 7879 to 7882 free, and
refuses to run while a Null9 server is set up in that folder or running on the machine.
The test also needs Python 3, which a server does not.

`deploy/test_spare.py` does the same for [a spare](#keep-a-copy-on-a-second-machine), with three servers on one machine.
Run it as root: `python3 -I deploy/test_spare.py`. `deploy/test_move.py` [moves a server](#move-to-another-machine) again and again, also
as root, and uses ports 80 and 443 at addresses that it makes for itself.

`deploy/test_install.py` runs a copy of `install.sh` with throwaway keys, offers it changed downloads, and stops it on the way. Run it as
root too. After a change in `install.sh`, `python3 -I scripts/check_docs.py` says the new hash for
[the guide](#set-it-up-with-one-command).

`deploy/test_updates.py` updates a throwaway server the way the app asks for it. Most of the time of these
last four goes into building the server. To build it once for all of them, run
`python3 -I deploy/test_updates.py --pack package.tar.gz` and name that file in `NULL9_TEST_PACKAGE`. Build it
again after every change, as the tests refuse a package only if its files from `deploy` are not the same.
