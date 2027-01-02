# Battery use of a long call

This measures what a call costs a phone while its screen is off, for
[#1102](https://github.com/Sinoffate/null9/issues/1102). Nothing here is part of the app.

There are two halves, because neither is enough alone:

- **An emulator** has no battery worth the name. But it counts what empties one: work of the processor,
  how often a thread wakes up, packets, and pictures that nobody sees. It says where the work goes.
- **A real phone** says how much battery that is.

## Result

### Before the app did less

This is how it was before pictures rested while the screen is off. Measured on 2027-01-02 on an emulator with Android 15, on a machine of GitHub. Three rounds of one
minute for each row, and the middle one counts. The screen is off unless the row says otherwise. All
numbers are for each second.

| The phone is | Work of Null9 | Work of the rest | Wake-ups | Packets | Data | Pictures drawn |
| --- | --- | --- | --- | --- | --- | --- |
| Not in a call | 0 ms | 17 ms | 1 | 0 | 0 kB | 0 |
| Muted, and nobody talks | 139 ms | 84 ms | 663 | 14 | 2 kB | 0 |
| Muted, and someone talks | 163 ms | 95 ms | 932 | 67 | 19 kB | 0 |
| The same, watching a stream | **503 ms** | 174 ms | 1966 | 101 | 42 kB | **29** |
| Muted, someone talks, screen on | 193 ms | 128 ms | 939 | 67 | 19 kB | 1 |
| The same, watching a stream | 674 ms | 365 ms | 1440 | 102 | 41 kB | 9 |

- **A stream that nobody can see still costs its full price.** With the screen off, all of it is still
  received, decoded and drawn. That is three times the work of the same call without it.
- **A muted call keeps the microphone open.** Recording and preparing that sound is about 42 of the
  163 ms.
- **Asking who is talking** happens every 150 ms, also with the screen off. In a trial that asked every
  2 seconds instead, Null9 did 14 % less work while someone talked and 17 % less while nobody did, and
  woke up 10 to 14 % less often. (Two turns of two rounds each, on another machine.) But even voices and
  priority speakers need those answers, so this can't be slower while one of them is in use.

Another run on a faster machine had other numbers, but the same picture: 118 ms without the stream
and 367 ms with it. So compare only numbers from one run.

### Now

The app without the change and with it took turns on one emulator, on 2027-01-02: without, with, without,
with. Each had two rounds of one minute in every turn, so each number is the average of four rounds. Work is
that of Null9, for each second.

| The phone is | Work before | Work now | Change | Wake-ups | Packets received | Pictures drawn |
| --- | --- | --- | --- | --- | --- | --- |
| Muted, and nobody talks | 89 ms | 71 ms | -21 % | 657 → 602 | 5 → 5 | 0 → 0 |
| Muted, and someone talks | 111 ms | 96 ms | -14 % | 928 → 868 | 57 → 57 | 0 → 0 |
| The same, watching a stream | 376 ms | **96 ms** | **-75 %** | 1982 → 967 | 85 → 57 | **29 → 0** |
| The same, with the screen on | 633 ms | 637 ms | +1 % | 1560 → 1563 | 88 → 87 | 11 → 11 |

- **A stream that nobody can see now costs nothing that we can measure.** Without it, the call is as much work.
- **The muted call is less work** because Null9 asks every 2 seconds who is talking, and not every 150 ms.
  That is the least certain number here. With someone talking, single rounds were between 101 and 118 ms
  before, and between 91 and 102 ms now.
- **With the screen on nothing changed,** as it should be.

### What this does not say

- **How much battery it is.** Only a real phone can say that, and nobody has tried one yet.
- **Anything about talking.** The microphone of the emulator gave only silence, whichever way we fed it.
  Removing noise from an open microphone is work too, so expect more than in the table.
- **What the radio of a phone costs**, on Wi-Fi or on mobile data.
- **What decoding costs on a real phone.** There a part of the chip does it, and here the processor.
- **A busy stream.** Ours is a bar that moves over a black picture, 1280x720. A game sends far more data.
- **Cameras.** They were not tried.

The "rest" holds work of the emulator itself: its sound driver writes so many lines into Android's log
that they alone are about 25 ms. With the screen on, a question of Null9 about new versions covered a part of it.

## Goal

For [#1102](https://github.com/Sinoffate/null9/issues/1102), measured with `work.py` in one run, with the
screen off:

1. No packets of streams or cameras arrive, and no picture is decoded or drawn.
2. A call with an open stream is at most 10 % more work for Null9 than the same call without one. It was
   about 210 % more.
3. A muted call is at least 10 % less work for Null9 than before, when neither even voices nor a priority
   speaker needs to know who is talking.

The app reaches all three, as the table under "Now" shows, except that cameras were not tried there.

How much battery that saves is no goal yet. It follows from the tries on a real phone.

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
each question wakes it up. Afterwards it checks that the phone really was in that scene, and heard what it
should. The phone is muted in all of them, because the emulator's microphone hears nothing.

- `load.py` works out the differences between two readings.
- `phone.py` reads Android's own battery statistics of a real phone.

It uses the servers and the voices of [tests/networks](../networks/README.md).

## Run it

It needs Linux with `/dev/kvm`, root, `openssl`, `xvfb`, PulseAudio, and a PostgreSQL server. First set up
[tests/media](../media/README.md). Then build the programs:

```sh
(cd server && cargo build --locked)
(cd app && flutter build linux --release -t integration_test/battery.dart)
(cd app && flutter build apk --release --target-platform android-x64 -t integration_test/battery.dart)
```

Start an emulator and install the apk. Then, as root, with
`XDG_RUNTIME_DIR` naming where PulseAudio runs for root, `DATABASE_URL` naming an empty database, and no
proxy set:

```sh
cd tests/battery
../media/.venv/bin/python work.py --phone ADDRESS --save results \
  ../../app/build/linux/x64/release/bundle/null9 ../../server/target/debug/null9-server
```

`ADDRESS` is where the emulator reaches this computer, and not 127.0.0.1. All scenes take about 30 minutes.
`--scene` picks some of them, and `--help` lists the rest. Use a new database each time, and an emulator with
no other Null9 on it: the test signs in there and ends the app.

The unit tests need nothing but Python:

```sh
python3 -m unittest
```
