# Battery use of a long call

This measures what a call costs a phone while its screen is off, for
[#1102](https://github.com/Sinoffate/null9/issues/1102). Nothing here is part of the app.

There are two halves, because neither is enough alone:

- **An emulator** has no battery worth the name. But it counts what empties one: work of the processor,
  how often a thread wakes up, packets, and pictures that nobody sees. It says where the work goes.
- **A real phone** says how much battery that is.

## Result

**Not measured yet.**

## Trying it with a real phone

This needs a phone with a test version of Null9, a second person or device to talk to, and a computer
with Python and [adb](https://developer.android.com/tools/adb), which comes with Google's
"platform-tools". On the phone, turn on "USB debugging" in the developer options.

Each of these takes an hour. The first two matter most.

| | In Null9 |
| --- | --- |
| 1 | Signed in, not in a call |
| 2 | In a call, muted, while the other person or a radio beside them talks |
| 3 | In a call and not muted, with a radio beside the phone |
| 4 | As 2, and watching a stream |
| 5 | As 3, and watching a stream |

For each of them:

1. Charge the phone to between 50 and 85 %. Close other apps. Keep the same network, volume and place
   for all of them, and don't use headphones in one and not in another.
2. Put the phone on the cable, set up Null9, and run `python3 phone.py begin` in this folder.
3. Pull out the cable, turn off the screen, and leave the phone alone for an hour.
4. Put it on the cable and run `python3 phone.py end` at once.

It prints lines for [#1102](https://github.com/Sinoffate/null9/issues/1102). They hold the kind of phone,
but no names of other apps, no address and no account. Write the number from the table beside them, and
whether the phone was on Wi-Fi or mobile data.

Without a computer, write down the percentage before and after **two** hours. One hour is too short for
that, because a phone only shows whole percents.

## How it works

`app/integration_test/battery.dart` is the whole app, screens and all. Only its orders, such as "join"
and "mute", come from the computer. A second copy without screens runs on the computer, talks, and streams
a picture that moves.

`work.py` puts the phone into one scene after the other, turns the screen off, waits, and reads the
counters of Android's kernel before and after a minute. In between it asks the phone nothing, because
each question wakes it up. Afterwards it checks that the phone really was in that scene.

- `load.py` works out the differences between two readings.
- `microphone.py` talks into the microphone of the emulator, or gives it the noise of a quiet room.
- `phone.py` reads Android's own battery statistics of a real phone.

It uses the servers and the voices of [tests/networks](../networks/README.md).

## Run it

It needs Linux with `/dev/kvm`, root, `openssl`, `xvfb`, PulseAudio, and a PostgreSQL server. First set up
[tests/media](../media/README.md), and add what the microphone needs:

```sh
tests/media/.venv/bin/pip install --require-hashes -r tests/battery/requirements.txt
```

Then build the programs:

```sh
(cd server && cargo build --locked)
(cd app && flutter build linux --release -t integration_test/battery.dart)
(cd app && flutter build apk --release --target-platform android-x64 -t integration_test/battery.dart)
```

Start an emulator with `-grpc 8554` and without `-allow-host-audio`, and install the apk. Then, as root, with
`XDG_RUNTIME_DIR` naming where PulseAudio runs for root, `DATABASE_URL` naming an empty database, and no
proxy set:

```sh
cd tests/battery
../media/.venv/bin/python work.py --phone ADDRESS --save results \
  ../../app/build/linux/x64/release/bundle/null9 ../../server/target/debug/null9-server
```

`ADDRESS` is where the emulator reaches this computer, and not 127.0.0.1. All scenes take about 35 minutes.
`--scene` picks some of them, and `--help` lists the rest. Use a new database each time, and an emulator with
no other Null9 on it: the test signs in there and ends the app.

The unit tests need nothing but Python:

```sh
python3 -m unittest
```
