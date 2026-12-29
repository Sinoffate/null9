# Speed and size tests

These measure how heavy and how fast a published version of the app and the server is, so that
two versions can be compared. They use the files that people download, not a build of your own.

They only measure. Nothing fails when a number gets worse.

## Set up

You need x86-64 Linux with at least four processor cores, Docker, Python 3.12 or newer and `psql`.
For the app you also need these, by their names on Ubuntu:

```sh
sudo apt-get install dbus ffmpeg gnome-keyring imagemagick libsecret-tools pulseaudio \
  pulseaudio-utils xdotool xfwm4 xvfb
```

Start a PostgreSQL that is only for these tests. **They delete its database `null9_speed`**, and
anyone on this machine can use it.

```sh
docker run -d --name null9-speed --cpuset-cpus 0,1 --network host \
  -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine postgres -p 5499 \
  -c listen_addresses=127.0.0.1 -c shared_preload_libraries=pg_stat_statements
DATABASE=postgres://postgres@127.0.0.1:5499/postgres
```

Download the files of a version from its page on GitHub and unpack both archives. The server's
program is inside the image:

```sh
docker load -i null9-server/image.tar
docker create --name null9-taken null9-server:0.4.0-test.63
docker cp null9-taken:/null9-server ./null9-server-63
docker rm null9-taken
```

## Run

Close other heavy programs first. A run of `server.py` takes about a minute, and one of `app.py` about
three.

```sh
cd tests/speed
python3 -I sizes.py null9-linux-x64.tar.gz null9-android.apk null9-windows-x64.exe
taskset -c 2,3 python3 -I server.py ./null9-server-63 --database "$DATABASE" --out server-1.json
taskset -c 2,3 python3 app.py ./null9/null9 --server ./null9-server-63 --database "$DATABASE" \
  --out app-1.json
```

Processor numbers move by a quarter or more between runs, because other machines share the same
hardware. So measure each version three times, in turns on one machine, and look at the medians:

```sh
python3 -I compare.py before=a1.json,a2.json,a3.json after=b1.json,b2.json,b3.json
```

A difference counts only if the two ranges do not overlap. The unit tests need nothing but Python:

```sh
python3 -m unittest
```

## What they do

`server.py` fills a server with 101 people, 30 channels and 200,000 messages, starts it again, and
watches it with nobody, 25 and 100 apps connected, during chat and with 25 people in a call.
Processor use is a share of one core. It counts database statements, because PostgreSQL counts
transactions up to ten seconds late.

`app.py` starts the app on a screen without a monitor, already signed in to such a server. A second
copy of the app is the other person in the call, and later shares a screen that always moves.
How many pictures arrive depends on that copy too, which encodes them on the two cores that the
server and the tests also use. So divide the processor use by the pictures before you compare.
The microphone hears a quiet room, noise at about -60 dB, because noise removal has less to do when
it hears exact silence. At the end the app starts again with the Northern lights theme, which draws
a picture behind the messages. `--noise off` turns noise removal off, and `--pictures` keeps pictures of
the screen, to see that the app did what it should.

To compare memory, use `own_memory_mb`. `memory_mb` also counts the files of the program that are in
memory, and that changed by 5 MB between runs of the very same server.

## What the numbers leave out

- **Windows, Android and graphics cards.** The app draws with the processor here, which costs far
  more than with a graphics card. The numbers for a minimized window have no drawing in them.
- **The media server, in `server.py`.** A stand-in says who is in the call. The
  [load test](../media/README.md#load-test) measures LiveKit.
- **Agreeing on call keys, in `server.py`.** `app.py` does that for its call of two.
- **Speech.** Nobody talks in the calls.
- **Dropped frames, and the app in the tray.**
- **A computer's first start.** The files of the app are in memory already.
