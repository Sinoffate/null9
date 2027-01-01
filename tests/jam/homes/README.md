# Playing together from two homes

A small program that lets two people play music together for one evening, for
[#890](https://github.com/Sinoffate/null9/issues/890). It finds out whether
[jam mode](../../../docs/plans/more-calls-and-streams.md#jam-mode) is worth building. It isn't part of the app,
and it doesn't stay on your computer: delete it afterwards.

## What each of you needs

- A computer with Windows 10 or 11, or a Linux from 2022 or later, on a **network cable**, not Wi-Fi.
- A **sound card with an input for your instrument or microphone**. A USB interface for music fits best.
- **Wired headphones.** With speakers, the other person hears themselves again.
- For the measurement, a cable from your headphone output to your input. If the plugs don't fit, leave step 9 out.
- A way to talk and to send each other a private message meanwhile, such as a call on your phones.

## What to do

1. Download the program, unpack it and start `jam-homes`. If your virus protection objects, **stop there and tell us**. Don't
   allow it and don't turn the protection off.
2. Pick your input, your output, and the first line of the block sizes. "Alone" is often faster, but other
   programs are silent meanwhile.
3. Pick the socket that your instrument is in.
4. For the server, type the address of the Null9 server that you both use. The program says what the server sees, and asks first.
   In the same home, leave it empty.
5. Send your code to the other person **in a private message, and never post it**. It holds your network addresses, and it
   works for this one try only. Paste theirs.
6. When you have both pasted, press Enter at about the same time. Then **read the 20 digits to each other**, in a call where you know each
   other's voice. If they differ, type `n`: somebody may have changed your codes on the way.
7. Type `10` for a quiet start, then a higher number until it is right. Type `p`, so that the other person hears you.
   To hear yourself, use the direct monitoring of your sound card, or your ears.
8. Play for ten minutes or more. Type `s` to see how it goes. If it crackles, start again with bigger blocks.
9. **Take your headphones off and unplug them.** Put the cable from that output into your input, then both type `c` and `cable`. It takes
   half a minute, and the test sounds are loud.
10. Type `q`, answer the two questions, and send us the text that it shows.

**The two questions:** could you stay together, and would you do it again?

## What happens to your sound and your addresses

- Sound goes straight from one computer to the other, encrypted with DTLS from OpenSSL. Each program only talks to the one whose code you pasted,
  and the digits show that nobody has changed the codes. No sound is sent before you have compared them.
- Nothing is recorded, saved or sent to anyone else. The test sounds are kept in memory until they are measured.
- No server is asked unless you type its address and agree. It sees your internet address, and never any sound.
- The text at the end has numbers and your answers. It has no addresses, no names and no devices.
- You never hear the other person louder than the level that you set, whatever they send. It is 0 at first.

## What the numbers mean

- **Whole delay** is from one person's input to the other person's headphones, with both sound cards. **Up to 40 ms is what we hope for.** A test
  sound goes through one person's cable, to the other, through their cable and back. Half of that time is the delay.
- **Way between the homes** is half the ping, without anything else.
- **Out of the own sound card and back in** is what your sound card needs, with its cable.
- **Gaps** are moments that had to be filled in, mostly 2.5 ms long, because a packet was lost or late.

## What was tried so far

One of GitHub's Windows machines and one of its Linux machines met over the internet, 11.2 ms apart one way, with made-up sound cards and a
made-up cable of 5 ms. Both measured a whole delay of 25.0 ms, with no packet lost in 86 seconds. **Nobody has tried it with a real sound card or between two homes yet.**

## If they don't find each other

Some home networks don't allow a direct connection, and the program has no way around that. Start again on both sides with new
codes and a server's address. If the server runs in one of the two homes, that person can't learn their address from it, so they
need another one. Any STUN server will do.

## For developers

The program is in two downloads of the [Jam between homes](../../../.github/workflows/jam-homes.yml) check, one for each system. To build it on Linux, with
CMake, Ninja, a C++20 compiler and `libssl-dev`:

```sh
cd tests/jam/homes
cmake -G Ninja -B build . && cmake --build build
build/jam-homes-test                  # The parts alone.
python3 try.py build/jam-homes        # Two programs with made-up sound cards, 40 seconds.
```

- `code.hpp` writes and reads the code, `link.hpp` connects, `player.hpp` plays what comes in, `jam.hpp` measures, `card.cpp` is the
  sound card, and `homes.cpp` talks to the person.
- The two sound cards never run at the same speed. The player follows the other one by playing up to 0.1% faster or slower, and it waits longer
  when many packets come late.
- `jam-homes --made-up` runs without a sound card.
