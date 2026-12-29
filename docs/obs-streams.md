# Streaming from OBS

How someone can stream from OBS into a voice channel, with nobody but the people who watch
able to see or hear it. This is the design. It builds on
[call keys](call-keys.md#sharing-from-a-separate-part) and [watch keys](watch-keys.md), so read
those first. It is for [#310](https://github.com/Sinoffate/null9/issues/310). It works in the app for Linux
and Windows.

## What people get

- In a voice channel, the share window offers **Stream from OBS**, next to screens and windows.
- It shows an address and a password to put into OBS once: service **WHIP**, the address as
  the server, and the password as the bearer token.
- It then waits, and says so if OBS has another service, another password or a setting that
  does not work.
- When they press Start Streaming in OBS, the stream appears in the channel like any other
  share, with picture and sound. When OBS stops, the share ends.
- The picture goes out as OBS made it. The app does not encode it again, so it loses no
  quality and takes little of the processor.

## The idea

**OBS sends to the app on the same computer, and the app encrypts.** The share part, the
separate program that already shares windows on Linux, gets a second source: instead of the
screen, it receives what OBS sends. Everything after that is the same as for any share: the
key, the token, the checks, and what viewers do. So the servers learn nothing new.

We looked at five other ways:

- **OBS sends to the server,** through LiveKit's ingress or its own WHIP address. The server
  would see and hear the stream. That breaks the project's first rule.
- **RTMP instead of WHIP, still to the app.** Every OBS has it. But its sound is AAC, which we
  would have to decode and encode again with one more library.
- **OBS's virtual camera,** or sharing OBS's preview window. Nothing new to build, but
  the picture is encoded again and has no sound of its own.
- **A plugin for OBS.** It would hold keys and tokens inside OBS, and need an update for each
  new version of OBS.
- **Decode in the app and encode again.** That adapts to slow connections, but costs quality
  and processor time, which is why people use OBS in the first place.

## A trial with a real OBS

OBS 32.2.0 on Linux, its own encoder x264, 1080p at 30 frames and 8,000 kbps, all on one machine.
WHIP came from OBS's own source, because its Ubuntu package leaves it out.

| What | Result |
| --- | --- |
| Frames that OBS sent and that went out encrypted, in 30 seconds | All after the first key frame |
| A viewer with the key | Saw the picture |
| A viewer with another key | Decoded nothing |
| Processor time of receiver, sender and three viewers together | About a quarter of one core |
| First picture for someone who joins later, key frame every second | 0.7 seconds |
| The same with OBS's default, a key frame about every 8 seconds | 4.6 seconds, and it can be longer |

- **OBS ignores requests for a key frame.** So the time between them, which the person sets in
  OBS, decides how fast new viewers see something and how long a freeze lasts.
- That run had no freeze. In another with the same settings, the picture froze once for about a
  second while WebRTC was still finding out how much it could send.

## The receiver

It is part of the share part, and runs only while the person has chosen Stream from OBS.

- **It listens on 127.0.0.1 only,** for the web request and for the media. It never opens a
  port to the network, so it needs no rule in a firewall.
- **The port is always the same,** so that OBS keeps working. If another program has it, the
  app says so, and does not move to another one by itself.
- **The password is 32 random bytes** that the app makes on this device and keeps in the system's
  key store. The app can make a new one. The share part gets it through its pipe. Without
  a key store, the app makes a new password each time.
- **Web pages can't use it.** A page can send requests to 127.0.0.1. So a request is refused if
  the password is missing or wrong, if it has an `Origin` header, or if its `Host` is not our
  own address. No answer ever allows another origin.
- It compares the password in constant time, and accepts only a few wrong ones in a minute.
  A request without any does not count, or a page could keep OBS out by showing a picture from here.
- It knows `POST` to one path, and `DELETE` of the stream that this made. The size of a request
  and the time for it are limited, and only one stream runs at a time. A second is refused, and
  doesn't replace the first.
- Media counts only if it comes from 127.0.0.1 and passes DTLS with the fingerprint from the
  request that had the password.
- With another service than WHIP, OBS speaks RTMP to the same address. We know that by its first
  byte, which no web request begins with, and say so in the app.
- Nothing about a request is logged or passed on, apart from which of a few known problems it had.

- On Windows, the program takes the port for itself alone, as another could otherwise listen on it
  too. No other program of the same person may read its memory.

**What this does not stop:** another program running as the same person can often read the key
store and OBS's settings, so it could stream as them while the receiver is open. It can already
record their screen. On Windows, a program that runs as an administrator can also read the memory
of the share part, as it can of any other. While Null9 is closed, a program could listen on our port, and OBS would send
it the password and the stream. The person has to press Start Streaming for that.

## Picture

- Only H.264 is accepted, which the share part already allows and every app can decode. If OBS is
  set to HEVC or AV1, the app says to choose H.264.
- The kit's own way for ready-made frames is used. Its encryption is attached as for
  other shares, on the slot without a key first. Until every check has passed, nothing is given to it.
- **Frames are checked, not trusted.** Each has a size limit, and must be whole. After a lost
  one, nothing goes out until the next key frame.
- **Each frame is rebuilt from the few parts it needs.** The kit's encryption leaves everything
  before the first slice of an H.264 frame readable, and two bytes of that slice. In the trial, that
  held a text with all settings of the encoder. Other parts could hold a time, captions
  or even picture data. So only parameter sets (types 7 and 8) and slices (types 1 and 5) go
  on, in that order, with a size limit for the parameter sets. Anything else is left out, and a
  frame without a slice is dropped. What stays readable is the size and the general format of the
  picture, which the server learns anyway.

### Limits

The app can't make a ready-made picture smaller, so it says what to change in OBS instead.

- If the stream has more lines, frames or data than the host allows, the share does not start, or
  ends, and the app names the setting and the highest value.
- The app shows the time between key frames when it is longer than 2 seconds, and says to set
  **Keyframe Interval** to 1 second.
- [Leaving room for the voice](call-keys.md#leaving-room-for-the-voice) can't lower the
  bitrate here. When our voice takes longer than usual or gets lost, the share part holds the
  picture for 15 seconds, and longer each time that it happens again. It goes on with a later
  key frame. The app says so once, and to lower the bitrate in OBS if it happens often.
- The server's limits are all that ends a stream. The app also names a bitrate that suits the
  upload, if it could measure that, but does not insist on it.

## Sound

- OBS sends Opus. The share part decodes it with the Opus that is inside WebRTC already, and gives
  the samples to the kit, which encodes them for the call. So the packets have the constant
  size that [voice settings](voice-settings.md) ask for, whatever OBS does. When nothing comes
  from OBS for a moment, silence goes out, and the packets look the same.
- It goes out as `screen_share_audio`, **from the same connection as the picture,** because WebRTC
  only keeps picture and sound together within one connection.
- It has the key for the sound of shares, never the key of the picture or of a voice. The
  share part gets it together with the key of the picture, into the same slot of a second set,
  and refuses two equal ones. So both change keys, stop and go on together. Other apps never try
  another key on it.
- The app names the track when it connects. Without a name, or if the token does not allow
  sound, only the picture goes out.
- When a moderator mutes the person, the server ends the connection. The share part comes back
  with the picture alone, and with the sound once they may speak again.
- This changes two rules of the share part. Its token would also allow `screen_share_audio`, if the
  person has `speak` too, as for the sound of any share. And other apps would accept that one
  kind of sound from its connection, and open it only with that key.

- OBS sends what the person put into their scene. The app warns them not to add Null9's own
  sound there, because everyone would hear themselves.

- With a real OBS and a clip with flashes and beeps, a viewer heard the sound 26 to 55 ms after
  the picture, 42 ms in the middle. OBS, the media server and the viewer ran on one Linux computer.

## What has to change

| Part | Change |
| --- | --- |
| Share part | The receiver as a second source, ready-made frames, a sound track, and a build for Windows |
| Null9 server | `screen_share_audio` in the token of a share part, with `speak` |
| App | Stream from OBS in the share window, the password, and sound from a share connection |
| App builds | The share part for Windows, with checked copies of WebRTC as on Linux |

Windows comes first, then Linux. Under Linux, OBS needs a version with WHIP, such as the one from
Flathub. Android has no OBS.

**A new library:** `str0m` (MIT or Apache-2.0) receives WebRTC. The kit can't give us frames
without decoding them. It is written in Rust, does no input or output by itself, and is used with
its `rust-crypto` part, with [a small change](dependencies.md#must-be-fixed-before-a-release) so
that it adds no other crypto library in C.

## How it is tested

Next to the tests of the share part, with real media:

1. Every refused request above: no password, a wrong one, an `Origin`, another `Host`, too long, too
   slow, a second stream.
2. Media from another socket, or with another DTLS certificate, is dropped.
3. Without a key, no packet leaves. Someone without it decodes neither picture nor sound.
4. The packets that leave hold nothing readable but parameter sets and the start of slices, also
   when OBS sends other parts, or a made-up client hides picture data in one.
5. Damaged and cut frames, and other codecs, never crash it or get past the encryption.
6. The slices that arrive are bit for bit what was sent, and picture and sound stay together.
7. A whole call with a real OBS on Windows.
