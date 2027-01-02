# Voice settings

What the app should ask Opus for, and the measurements behind each choice. All of them
come from the [delay and quality tests](../tests/media/README.md) on 2026-12-26:
encrypted calls between two Chromium clients, 30 ms round trip to the server, 24 calls
for each figure, one speech clip, and no real microphone or speaker.

## Settings

| Setting | Value | Why |
| --- | --- | --- |
| Bitrate | 96 kbps, one channel | Within 0.04 of Opus alone on a good network. LiveKit's own default is lower |
| Constant bitrate | On (`cbr=1`) | While someone talks, packet sizes reveal nothing, at no measured cost in quality |
| Silence detection (DTX) | On | Someone who is quiet sends 9 kbps instead of 108, and words stay intact. See below |
| Opus repair (`useinbandfec`) | On | Repairs a single lost packet without waiting for it to be sent again |
| Sound in each packet | 20 ms | 10 ms is faster but doubles the packets. See below |
| Echo removal | WebRTC's own, never Windows' | Windows' one cuts off everything above 7 kHz. See below |

LiveKit has no setting for constant bitrate, in its web client or in the app's Flutter
kit. The test adds `cbr=1` to the Opus line of the server's answer before the browser
reads it, and the browser then sends packets of one size. The app makes the same edit, in
`app/lib/call/constant_bitrate.dart`. In real calls on Linux, its packets had one size too.

These are for a new voice channel. Whoever manages it can choose another bitrate, or
music.

## Choices for a channel

Opus is the only codec. Of the others, LiveKit's server can pass on only the two telephone
codecs (PCMU and PCMA), which carry sound up to 4 kHz, and the app accepts neither. So a
channel's `sound` has two parts, and `app/lib/call/voice_sound.dart` keeps both to what works, whatever the server says:

- **The bitrate**, from 32 to 256 kbps. At 256, a packet holds 640 bytes of sound, well
  below the largest that networks carry.
- **Voice or music.** For music, noise removal and silence detection are off, because both
  can take away parts of it. Echo removal stays on. A closed microphone goes down to 6 kbps,
  or it would still send as much as an open one.

Every choice has a constant bitrate. In real calls on Linux, each packet of sound had one
size at 32 and 256 kbps, for voice and for music, also after a change during the call and
on a rebuilt connection. A change asks for a new answer on the same connection, so the
microphone's track and its encryption stay as they are.

Measured on 2026-12-27 as described at the top, at a constant bitrate:

| Choice | Speech | Band | Castanets | Speech, 5% loss | Band, 5% loss |
| --- | --- | --- | --- | --- | --- |
| Voice, 32 kbps | 3.98 | | | 3.70 | |
| Voice, 256 kbps | 4.53 | | | 4.20 | |
| Music, 32 kbps | 3.91 | 4.33 | 4.46 | 3.78 | 4.11 |
| Music, 96 kbps | 4.51 | 4.65 | 4.63 | 4.24 | 4.38 |
| Music, 128 kbps | 4.50 | 4.65 | 4.63 | 4.25 | 4.39 |
| Two channels, 96 kbps | 4.37 | 3.99 | 4.49 | 4.15 | 3.80 |
| Two channels, 128 kbps | 4.52 | 4.26 | 4.62 | 4.26 | 4.05 |

- **More than 96 kbps brought nothing** that the score shows, and no protection against lost
  packets. The app says so beside the choice.
- **Music goes out with one channel.** WebRTC would tune Opus for music only with two. They
  share the bitrate, and the score was lower.
- **Load:** without pauses, 25 people with open microphones at 256 kbps need about 160 Mbps
  of upload from the server, by calculation, against 65 at 96 kbps.
- **Not measured:** real microphones and instruments, Windows, Android, and the score of music
  at 256 kbps.

## The version of Opus

WebRTC still comes with a copy of Opus from March 2025, between versions 1.5.2 and 1.6. Since
2026-12-29, [our media library](../app/native/webrtc/README.md) gives the apps for Windows and
Linux Opus 1.6.1, the newest release. It is for its fixes. **It sounds the same.** Scores of Opus
alone on 2026-12-29, one channel at a constant bitrate:

| Sound | Bitrate | Loss | March 2025 | 1.6.1 |
| --- | --- | --- | --- | --- |
| Speech | 32 kbps | None | 4.04 | 4.04 |
| Speech | 96 kbps | None | 4.51 | 4.51 |
| Speech | 96 kbps | 5% | 4.36 | 4.36 |
| Band | 96 kbps | None | 4.71 | 4.71 |
| Castanets | 96 kbps | None | 4.73 | 4.73 |

All 24 combinations tried, from 32 to 128 kbps, differed by 0.002 at most. Both versions decode what
the other encoded, from 6 to 256 kbps, so apps with either can talk to each other.

Opus 1.6 can also use machine learning. Speech at 96 kbps with 5% loss, 12 patterns of loss each:

| | At random | Bursts of about 60 ms |
| --- | --- | --- |
| Opus's plain guess at lost sound, without repair data | 4.37 | 4.39 |
| Guess by machine learning (Deep PLC), without repair data | 4.33 | 4.35 |
| Repair data for one packet (`useinbandfec`), as now | 4.37 | 4.35 |
| Much more repair data (DRED), plain guess | 4.37 | 4.34 |
| Much more repair data (DRED), guess by machine learning | 4.29 | 4.29 |

- **We leave these out.** They bring no better score, and WebRTC can't use DRED without changes
  to its own code.
- Deep PLC scored lower with the band and castanets too. The score compares with the original
  sound, so it may be unfair to a guess that sounds natural but differs. Nobody has listened.
- The third extra, which adds high tones to narrow voices, only works at low bitrates. Ours
  already carry the full range.
- WebRTC normally fills gaps itself, without Opus. That was not part of this comparison.

## Constant or variable bitrate

| | Variable | Constant |
| --- | --- | --- |
| Packet sizes seen in one 11-second stream | 117 | 1 |
| Median delay, no loss | 101 to 102 ms | 101 ms |
| Speech score, no loss (Opus alone: 4.52) | 4.48 to 4.51 | 4.51 |
| Speech score, 5% loss | 4.22 to 4.24 | 4.24 |
| Data sent, with packet headers | About 82 kbps for this clip | 108 kbps, always |

## Silence detection

Without it, a person who is unmuted but quiet uses as much as one who is talking.

| Constant bitrate, no loss | Off | On |
| --- | --- | --- |
| Median delay | 104 ms | 100 to 103 ms |
| Score of speech without long pauses (Opus alone: 4.52) | 4.51 | 4.51 |
| Score of the words between 2-second pauses (Opus alone: 3.78) | 3.77 | 3.68 |
| Sent by someone quiet, with packet headers | 108 kbps | 9 kbps |
| Server upload for 25 unmuted people, 5 of them talking | 65 Mbps | 17 Mbps |

- The last row is calculated from the measured rates.
- The clip with pauses has faint room noise, which lowers its scores with Opus alone too.
- The first 100 ms after each pause arrived as clear and as loud with it as without.
- At 5% loss, the words scored 3.33 with it and 3.46 without.
- It worked with room noise at -60 and -50 dB, but not at -40 dB. A noisy room therefore
  saves nothing unless the app removes the noise first. It does that on Windows and Linux
  now, but people can turn it off, so 65 Mbps stays the worst case.
- It shows the server when someone speaks. The server can see that anyway, because each
  packet carries a loudness value ([call keys](call-keys.md)).

## Echo removal on Windows

Windows has an echo removal of its own, the Voice Capture DSP. WebRTC uses it whenever it
finds it and a call asks for echo removal. It then records at 16 kHz with one channel, so
voices sound narrow, whatever the bitrate. The strong noise removal also needs 48 kHz, so
it gave up and WebRTC's plain one took its place. The library has no option for this, so
`app/native/own_echo_removal.h` hides that part of Windows from WebRTC.

How much louder or quieter each range came out, compared with 600 to 1200 Hz:

| Range | Windows' part | WebRTC's own, in the app |
| --- | --- | --- |
| 50 to 80 Hz | -8.8 dB | -3.3 dB |
| 80 to 120 Hz | 0 dB | -0.4 dB |
| 120 Hz to 5 kHz | 0 dB | Within 0.4 dB |
| 7 to 7.8 kHz | -10.1 dB | Within 0.2 dB |
| 8 to 12 kHz | Nothing | -0.2 dB |

- This is noise that is as loud in every octave, going on and off. Speech gave the same
  for Windows' part, and stayed within 1 dB from 50 Hz to 12 kHz in the app.
- Windows' part ran by itself on a GitHub machine, with WebRTC's settings, on 2026-12-27.
- The app ran on Linux, in an encrypted call between two copies of it, with noise removal
  off. On Linux, WebRTC always removes echo itself.
- With automatic volume, the range from 12 to 16 kHz comes out 3 to 7 dB quieter.
- GitHub's machines check on every build that WebRTC picks its own echo removal on
  Windows. The sound of a call there is not measured yet, nor with a real microphone.

## Other programs during a call

Windows lowers every other program while something plays on "the speaker for communication",
unless the person turned that off in its sound settings. WebRTC asks for that speaker, so
each call made games too quiet, for the player and for those who hear them in a share. Now
`app/native/usual_speaker.h` picks the same speaker from the list instead. Windows then
leaves other programs alone.

Two programs played a tone at a level of 6001 on a GitHub Windows machine with a virtual
sound cable, on 2026-12-27:

| | Before the call | During it | After it |
| --- | --- | --- | --- |
| WebRTC's choice | 6001 | 757 | 6001 |
| Picked from the list | 6001 | 6001 | 6001 |

- Telling Windows that Null9's sounds are no reason for it (`SetDuckingPreference`) changed
  nothing.
- Not tried with a real sound card or headset.

## Opening by voice

The device records during the whole call, also while the microphone is closed or muted, so
the system shows it as in use. The app needs that to notice when someone talks. Nothing of
it leaves the device until the microphone is open and not muted.

The app opens the microphone when it is louder than 2% of the loudest sound possible. The
person can move that. It was 5% at first, which cut words of people with a quiet
microphone. The table shows how much of 9 seconds of speech or noise was above each level,
in calls on Linux on 2026-12-27, with noise at -70 dB behind the speech:

| Into the microphone | Filter | Above 5% | Above 2% | Above 1% |
| --- | --- | --- | --- | --- |
| Speech at -26 dB | None | 71% | 77% | 81% |
| Speech at -26 dB | WebRTC | 48% | 54% | 56% |
| Speech at -26 dB | Strong | 58% | 66% | 69% |
| Speech at -46 dB | None | 35% | 59% | 71% |
| Speech at -46 dB | WebRTC | 34% | 53% | 62% |
| Speech at -46 dB | Strong | 31% | 55% | 67% |
| Speech at -56 dB | None | 2% | 32% | 52% |
| Speech at -56 dB | WebRTC | 1% | 27% | 42% |
| Speech at -56 dB | Strong | 0% | 29% | 48% |
| Only noise at -50 dB | None | 0% | 0% | 0% |
| Only noise at -50 dB | WebRTC | 0% | 0% | 0% |
| Only noise at -50 dB | Strong | 0% | 0% | 0% |

Only even noise was tried, no typing or fans, and no real microphone. The level is measured
after the filters.

## Resting while the microphone is closed

The strong noise removal takes about a fifth of a processor core on Windows and Linux. So it
rests while every microphone track is closed and nothing needs to know how loud the
microphone is: while someone is muted, or uses a talk key and does not hold it. Until someone
unmutes, opening by voice does not need the level either.

- While it rests, one of the three networks of the model goes on. It hears how the room
  sounds, so that the first word is clean. In a quiet room, 10 ms of sound take about 0.55 ms
  instead of 2.1 ms.
- Everything that comes out of the microphone is silence meanwhile, never the sound that went
  in. So a mistake can cost a word, but can't let anyone hear a closed microphone.
- `MicrophoneUse` wakes it before a track opens. It rests one second after the last one closed,
  because the media library closes a track a moment after it was told to.
- `GatedMicrophone` tells `MicrophoneUse` itself, whoever opens the track. A test looks through
  the code for other ways to get or open a microphone.
- In a real call on Linux on 2026-12-30, a word said at the moment of unmuting, or of pressing
  the talk key, arrived as early and as loud as without resting.
- The networks can leave the processor in a state that slows some other sums on the same
  thread, so we tidy up after each piece of sound. On one Intel server processor, 480 sines,
  powers and logarithms after a resting piece took 228 µs before that and 9 µs after.
- Right after waking, the noise that is left sounds a little different, most of all next to a
  vacuum cleaner. One person compared five pairs of recordings without knowing which was
  which: two sounded the same, two better with resting, and one worse.

## Who is talking

The app measures this itself, in `app/lib/call/talking.dart`. The media server's word does
not count. Every 150 ms the app asks the media library about each voice. Someone is talking
when both of these are true:

- At least a third of the sound since the last look was really decoded. Sound that can't be
  decrypted, and the pauses that silence detection leaves out, are not.
- The loudest part is above about -34 dB, with the person's volume divided out. For someone
  played without any volume, or while deafened, only the first point counts.

The first 0.4 seconds of a new track do not count, because the media library starts a closed
microphone with a click of up to 14 ms. The sign goes out after three looks without sound. Measured on Linux on 2026-12-26, in a
debug build:

- It appeared 7 to 137 ms after the sound in 24 of 25 tries, and after 288 ms in one.
- With 24 other people sending, it took 9 to 10% of one processor core more.

### Seen from outside the call

People who can see the channel also see who is talking in its call, without hearing it. Each
app tells the Null9 server when its own microphone starts and stops being heard in the call,
as [talking](server-api.md#talking) describes. It says nothing while the person is muted or
their microphone is closed, and nothing about [whispers](whisper-keys.md).

- Outside a call, the sign is therefore the word of the talker's app and of the server.
  Inside it, the app goes on trusting only its own measurement.
- It shows about a quarter of a second later than in the call, at most, plus the network.
- An app from before this says nothing about itself, so its person never shows as talking to
  people outside.

## Even voices

"Even out voices" under Voice and sound brings loud and quiet people closer to the same volume,
in `app/lib/call/even_voices.dart`. It starts switched off. It works only on the listener's own
device: it uses the measurements of [who is talking](#who-is-talking) and changes the volume of
each voice, so nobody else hears a difference or is told.

- Someone counts after they talked for a second. What they said more than about 8 seconds of
  talking ago fades.
- Nobody becomes more than twice as loud, or less than half as loud: 6 dB each way.
- It moves by 2 dB for each second that the person talks, and never while they are silent, so
  background noise doesn't come up in a pause.
- It compares people with each other. With only one other person in the call, it does nothing.
- The volume that the listener set for a person counts on top. So does the lower volume while a
  priority speaker talks. The volume is divided out of what is measured, so
  turning someone down does not turn them up again.
- Whispers, soundboards, the sound of shares and channels for music stay as they are. A recording
  of the call has the voices as its maker heard them.

Measured in a call on Linux on 2026-12-30, with three copies of the app and voices made by a
program:

| Moment | Loud person | Quiet person |
| --- | --- | --- |
| Switched off | -3.2 dB | -15.1 dB |
| 10 seconds after switching on | -9.0 dB | -9.0 dB |
| The loud person's slider at half | -14.7 dB | -9.0 dB |
| Switched off again | -3.2 dB | -15.0 dB |
| Switched on in a channel for music | -3.2 dB | -15.0 dB |

A whisper of the quiet person stayed at -15.1 dB meanwhile, and their soundboard was the same
with and without it. No real group has listened yet.

## Trouble with the microphone

The app tells someone once in a call when others hear them badly, in
`app/lib/call/microphone_trouble.dart`. It is on until they switch off "Tell me about trouble
with my microphone". The hint names the trouble and leads to the settings. It never changes the
microphone by itself.

- **A closed or muted microphone is never listened to for this.** The track of the microphone
  itself says when it opens and before it closes, whoever closes it, and the part that listens
  forgets its last sounds then. A measurement counts only if the microphone was open all the time
  since the one before.
- Nothing about it is sent, saved or logged. Only three counts leave the part that listens, in
  `app/packages/voice_cleaner/rust/src/listener.rs`: loud pieces, pieces with cut off tops, and
  pieces that sound like a voice.
- **Too quiet:** at least 20 seconds of sound with an average below -23 dB, after the media
  library made it louder. A third of it has to sound like a voice, so that typing doesn't count.
- **Distorted:** at least 10 seconds of loud sound, with cut off tops in 2% of it. Such a sound is
  near its peak at least half of the time, and has more than one tone, unlike a whistle.
- In a channel for music it says nothing.

The numbers come from recordings of 30 people, the ones of the
[noise tests](../tests/noise/README.md), on 2026-12-30. They went through the sound processing
of WebRTC on its own, and then through our part. Half of the distorted ones, and all of the
normal ones, had someone else talking in the call every other 5 seconds:

| Recording | Noticed |
| --- | --- |
| 6.8 hours of normal, loud, angry, laughing and singing voices, for "distorted" | 0 of 30 people. The most cut off tops were 0.27% |
| Turned up until it is cut off, by 6 dB | 0 of 40 |
| By 12 dB | 27 of 40 |
| By 18 dB | 40 of 40, after 18 seconds in the middle |
| By 24 and 36 dB | 80 of 80, after 15 seconds |
| Speech at -26, -32 and -38 dB, for "too quiet", 1.5 hours | 0 of 180 |
| At -44 dB | 17 of 60 |
| At -50 dB | 60 of 60 |

The first way to notice cut off tops looked for their sharp edges. It worked until someone else
in the call had talked. From then on, echo removal rounds the edges off.

In calls on Linux, after others had talked, two of two people turned up by 21 dB were noticed as
distorted within 16 seconds. At -50 dB, one of two people was noticed as too quiet within 32
seconds. The other was still just above the limit then, because the media library makes quiet
voices louder over time. A voice made by a program was noticed in both cases, and never in 40
seconds while muted. No real microphone was tried.

- **Echo is left out.** WebRTC's own removal already takes the echo of a loudspeaker down by
  about 50 dB. What is left could only be found by comparing the microphone with what the call
  plays. When the removal missed an echo, the two were alike by 0.39 to 0.86, where 1 is the
  same. But when people watched the same film in two rooms, they were alike by up to 0.63. So an
  alert would blame people who watch something together.
- Android can't listen closer, so it only tells who is too quiet, by the level alone.
- When someone is so quiet that the strong noise removal takes them for noise, nothing is left
  to measure, and there is no hint.

## Night voice

Night voice makes people louder who talk softly because others sleep. The switch is behind "Microphone" in
a call, for who tries what comes after 0.5.0. It runs on Windows and Linux, in
`app/packages/voice_cleaner/rust/src/night.rs`. Android has no place for it yet.

- **It brings a voice up to the loudness of a normal one,** by up to 26 dB. It starts with 12 dB and
  follows how loud the person talks, by at most 8 dB a second upwards and at once downwards. It
  never makes anyone quieter.
- **A loud moment is held back at once.** Nothing is lifted above -4 dB, and what is louder already stays
  as it is. So a shout is as loud as without night voice.
- **Noise removal is gentle meanwhile,** because the strong one takes a very soft voice for noise. Who
  keeps the noise goes on keeping it, and the saved choice never changes.
- **A sound 12 dB quieter opens the microphone** for who opens it by talking. The lift itself is left out
  of that measurement, or the lifted room alone would keep it open.
- **It can't tell a fan from a voice for certain.** It lifts only for sounds that stand 12 dB out of the
  quietest moment of the last 3 seconds. But in a pause, the room is lifted as much as the voice. When
  it is above -48 dB then, the switch says that others hear more of the room.
- It lasts until the person leaves the call. A lost connection and a move to another channel don't end it.
- If it fails, the voice passes as it is, with the noise removal from before, and the call panel says so.

Measured on 2027-01-01 with recordings of 30 people, the ones of the
[noise tests](../tests/noise/README.md), through WebRTC's own sound processing with its noise removal and
then through our part. A normal voice is at -26 dB in the microphone. The numbers say how much louder or
quieter than that voice others get it, and for a shout, how much louder than without night voice:

| Recording | Without, middle | With, middle | With, furthest away |
| --- | --- | --- | --- |
| 15 dB softer than normal | -14.2 dB | -1.6 dB | -3.8 dB |
| 20 dB softer | -19.2 dB | -1.7 dB | -3.9 dB |
| 25 dB softer | -24.6 dB | -2.3 dB | -3.9 dB |
| 30 dB softer | -29.7 dB | -4.4 dB | -8.3 dB |
| Real whispering | -16.6 dB | -2.7 dB | -9.2 dB |
| 20 dB softer, beside a fan as loud as -60 dB | -20.1 dB | -2.6 dB | -4.1 dB |
| Beside a fan as loud as -50 dB | -27.6 dB | -6.7 dB | -9.3 dB |
| Loudest 0.1 s of a laugh, scream, angry or loud voice after soft words | | +0.0 dB | +0.2 dB |

The first 5 seconds of a voice 20 dB softer were at most 3.9 dB quieter than those of a normal one. "Your
room is not quiet" came up for no one in a quiet room, for a third of the time beside the fan at -60 dB, and
nearly always from -55 dB on. With the setting as it comes, a voice 25 dB softer opened the microphone for
81% of its talking, and for 99% with night voice.

In an encrypted call on Linux with voices made by a program, the soft one arrived 20.6 dB quieter than the
normal one, and 3.3 dB quieter with night voice. The normal one was no louder with it. With a steady noise
in the room, the microphone closed after the last word and stayed closed. Nobody has tried it with a real
microphone, neither in a quiet room nor beside a fan.

Night voice and [placing people](positional-voice.md) work together. In one call on Linux, a soft voice came
17.5 dB louder with night voice, was 4.4 dB louder on the side where the listener put it, and stayed there
when night voice ended.

**With speakers, night voice also lifts what echo removal misses at first.** In one run each, with a
microphone that heard the speaker 12 dB quieter, the others got the echo of their own first words at -12 to
-18 dB for about a second. Without night voice it was at -40 dB or less then. From the fourth second on, it stayed
below -60 dB with night voice. The echo that [placing brings back](positional-voice.md#what-the-app-has-to-take-care-of)
later came only in the run without night voice, at -35 dB, so nobody knows yet how loud night voice would
make that one. So headphones are better for it.

## When a check calls a voice too quiet

The check for bad sound asks for one sentence and looks at how loud it gets, in
`app/lib/call_check/findings.dart`. The two loudest pieces don't count, because they can be a
click. The window behind the ping of a call and in the settings uses it.

- **Below 0.07 of the loudest possible, -23 dB, the voice is very quiet.**
- **Below 0.005, -46 dB, only silence arrives.** That is a mute button or a dead microphone, because
  even a voice at -56 dB came out louder.

Measured on 2026-12-31 with recordings of 30 people from the [noise tests](../tests/noise/README.md),
through WebRTC's sound processing on its own, 5 seconds each. "Without a call" is the first sentence
after the microphone opens. In a call WebRTC has had 20 seconds to make a quiet voice louder.

| Voice in the microphone | Called very quiet, without a call | In a call |
| --- | --- | --- |
| -26 and -32 dB, normal | 0 of 192 | 0 of 60 |
| -38 dB | 1 of 96 | 0 of 30 |
| -44 dB | 8% | 7% |
| -50 dB | 78% | 50% |
| -56 dB | 100% | 97% |

**When it calls a voice distorted.** The check counts pieces with cut off tops in the same way as the
[hint in a call](#trouble-with-the-microphone), but only while the sentence is recorded. One sentence
has little to count, so it needs at least a second of loud sound with cut off tops in 4% of it, not 2%.
Measured on 2027-01-01 with the same recordings as for the hint, cut into pieces of 6 seconds:

| Recording | Called distorted |
| --- | --- |
| Normal, loud, angry, laughing and singing voices | 0 of 4037. The most cut off tops were 3.0% |
| Turned up until it is cut off, by 6 dB | 0 of 260 |
| By 12 dB | 16% |
| By 18 dB | 65% |
| By 24 dB | 80% |
| By 36 dB | 86% |

So the check misses a voice that is only a little distorted, and now and then a bad one. Checking again
helps, because another sentence is counted anew. With a voice made by a program, it was right for a
microphone that is set too loud and for a loud voice, both through a server and without one. It can't
tell on Android.

**An upload is too slow** below twice what a voice sends, so 216 kbps for a normal channel. Lost voice is sent
again, and other programs need some too. That is a choice, not a measurement. No real
microphone and no real slow line was tried.

## Where the delay goes

| Part | 20 ms packets | 10 ms packets |
| --- | --- | --- |
| Network, both halves | 30 ms | 30 ms |
| Filling a packet | 20 ms | 10 ms |
| Jitter buffer | 32 ms | 33 ms |
| The test's own recording path | About 18 ms | About 18 ms |
| **Sum of the parts** | **100 ms** | **91 ms** |
| **Measured median** | **101 ms** | **93 ms** |

A real call replaces the test's 18 ms with a microphone and a speaker. To stay under the
120 ms target, those two together may add about 37 ms with 20 ms packets, or about 45 ms
with 10 ms packets. The jitter buffer already aims for about 23 ms, close to one packet,
so asking it for less is unlikely to help. That has not been tried.

10 ms packets send about 11% more data and twice as many packets. They are the first
thing to try if real devices push the delay over the target.

## Sounds from a soundboard

A sound goes on a track of its own, so it never passes the microphone, its silence
detection or its noise removal.

- The track has the same settings as a voice, but with silence detection off. All packets
  of a sound have one size.
- After a sound the track sends silence for up to 5 seconds, and then nothing. The server
  can see when someone plays a sound and about how long it is, but not which one.
- WebRTC applies the sound options of the newest track to all of them, the microphone too.
  So this track asks for the same options as the microphone, and starts again when those
  change. With other options, the microphone's noise came through.
- In real encrypted calls on Linux, between two copies of the app on one computer, the
  voice arrived after 27 to 30 ms before a sound and 29 to 30 ms during one. The first
  sound of a call was heard after about 0.75 seconds, because its track has to start. Later
  ones took about 0.16 seconds.

### Typed lines

A line that someone typed goes out on the same track, in a computer's voice.

- The track starts again when a line comes after a sound, or a sound after a line, because the mark
  that tells them apart belongs to the track. They never play over each other: a line waits for a
  sound, and a sound that is pressed during a line comes right after it.
- In real encrypted calls on Linux, with no network but the call's own, a line of 10 words was heard
  0.84 to 0.98 seconds after Enter when it was the first, and after 0.44 to 0.51 seconds when it
  followed another line. The goal is 2 seconds. Windows' voices were
  [not measured in a call](https://github.com/Sinoffate/null9/issues/777).

## Voice effects

A trial for [#592](https://github.com/Sinoffate/null9/issues/592), in
`app/packages/voice_effects/`. The app does not use it yet. Four people read for 8 to 10
seconds each, on Linux on one core of a 2.6 GHz Intel Xeon virtual machine, on 2026-12-30:

| Effect | Delay heard | Longest wait | Work for each 10 ms, median | The same, slowest 1% | Voice score |
| --- | --- | --- | --- | --- | --- |
| None | 0 ms | 0 ms | 0 ms | 0 ms | 3.71 |
| Higher by 4 half steps | 4 to 6 ms | 15 ms | 0.02 ms | 0.08 ms | 3.66 |
| Higher by 7 | 5 to 7 ms | 16 ms | 0.02 ms | 0.07 ms | 3.70 |
| Higher by 12, an octave | 6 to 7 ms | 19 ms | 0.02 ms | 0.05 ms | 3.60 |
| Lower by 4 | 5 to 7 ms | 14 ms | 0.04 ms | 0.17 ms | 3.48 |
| Lower by 7 | 7 to 8 ms | 14 ms | 0.06 ms | 0.20 ms | 3.52 |
| Lower by 12 | 7 to 8 ms | 14 ms | 0.07 ms | 0.20 ms | 2.99 |
| Radio | About 1 ms | | 0.02 ms | 0.06 ms | 3.56 |
| Robot that keeps the melody | 0 ms | | 0.01 ms | 0.02 ms | 3.21 |
| Robot at one pitch | 8 to 10 ms | | 0.14 ms | 0.22 ms | 3.46 |

- **The 120 ms target still holds, by calculation.** After the strong noise removal, a real
  microphone and speaker may add about 27 ms together. A higher or lower voice leaves about
  19 ms of that, and the robot at one pitch about 17 ms. No call has been measured with an
  effect in it, nor real devices.
- **The work is small** next to the 2.1 ms of the strong noise removal.
- **A changed pitch waits for about one wave of the voice**, not for a fixed window, as most
  ways of doing it do. It plays the sound faster or slower, and jumps by a whole wave when it
  gets too far off. So noise without a pitch waits longest.
- **Silence stays silence.** That is why the radio has no hiss: a hiss would keep silence
  detection from ever pausing.
- **A changed voice hides nobody.** It can be changed back, so the app must not promise that.
- **"Lower by 12" scored worst**, so an octave lower may sound rough.
- **Turning an effect on or off** takes 50 ms, and fades over the last 10 of them. The
  effect has to hear the voice first.
- **If an effect fails, only silence comes out** until the person chooses again, and never
  their own voice. The same goes for a microphone with a rate that it doesn't know. It knows
  16, 32 and 48 kHz.
- **"Hear it first"** keeps up to 5 seconds in memory. The microphone gives out only silence
  until the test ends, so a mistake elsewhere in the app can't send it.
- **How it was measured:** the delay heard compares how the loudness goes up and down before
  and after. The longest wait is what the effect holds back on purpose. The work is the
  slowest of several runs. The voice score is DNSMOS from 1 to 5, as in the
  [noise comparison](../tests/noise/README.md). It was made for noise, not for effects.
- **Not measured:** Windows, Android, and words understood.

To repeat it with 48 kHz mono WAV files of 16 bits, run
`cargo run --release --example trial -- FOLDER voice.wav` in `app/packages/voice_effects/rust/`.
It also saves each result to listen to.

## Lost packets

All rows use constant bitrate and lose 5% of packets in total.

| How packets are lost | Packet | Median delay | Speech score | Longest gap in 24 calls |
| --- | --- | --- | --- | --- |
| At random | 20 ms | 99 ms | 4.24 | 80 ms |
| At random | 10 ms | 101 ms | 4.22 | None |
| Bursts of about 60 ms | 20 ms | 100 ms | 4.23 | **230 ms** |
| Bursts of about 60 ms | 10 ms | 89 ms | 4.23 | **160 ms** |

Step 2 is judged on random loss, which meets the 100 ms gap target. Bursts leave longer
gaps, and real networks often lose packets in bursts. Opus's repair data for one packet
travels in the next one, so it cannot cover two losses in a row.

### Sending lost voice again

Since 2026-12-27, the app on Windows and Linux does two more things against bursts (#72).
Neither is enough alone:

- **It offers to send lost voice again.** The media server already did so for listeners.
  The way from the app to the server had no such agreement, because LiveKit's kit adds it
  only to calls with one connection, and ours have two. See `app/lib/call/resending.dart`.
- **It waits longer for what is sent again, but only while packets are lost.** WebRTC
  weighs delay against loss by itself, and the app asks it to put more weight on loss. The
  one number for this is `MS_PER_LOST_PERCENT` in `app/native/fix_flutter_webrtc.cmake`.

Measured on Linux on 2026-12-27, in encrypted calls between two copies of the app's call
code, with a 30 ms round trip and steady speech for 4 minutes in each call. All rows lose
5% of packets, in bursts of about 60 ms:

| Setting | Minutes | Wait for late packets | Sound that was missing | Gaps over 100 ms | Longest gap |
| --- | --- | --- | --- | --- | --- |
| Before | 8 | 36 ms | 3.2% | 7 | 240 ms |
| Weight 30, sends again | 4 | 79 ms | 3.2% | 4 | 180 ms |
| Weight 40, sends again | 12 | 127 ms | 1.8% | 3 | 160 ms |
| **Weight 60, sends again** | **12** | **189 ms** | **0.6%** | **2** | **185 ms** |

With other losses, in calls of 1 to 2 minutes:

| Loss | Wait before | Wait now | Gaps over 100 ms, before and now |
| --- | --- | --- | --- |
| None | 21 ms | 19 ms | None, none |
| 1%, in bursts | 34 ms | 22 ms | None, one of 110 ms |
| 5%, at random | 34 ms | 180 ms | None, none |

- **Delay:** on a good network, voice is as fast as before. While 5% of packets are lost, it
  arrives about 150 ms later than before, or about 260 ms after it was spoken. That is over the
  120 ms target, which is for a network without loss. It also happens with 5% random loss,
  where it brings no fewer gaps.
- **The limit for gaps in bursts is 200 ms.** No setting kept every gap under 100 ms, since
  "about 60 ms" is an average: some bursts lasted over 250 ms. The project owner chose the
  smoothest setting and this limit on 2026-12-27.
- **Extra upload:** 2.6% at 5% loss, and nothing without loss. The size of a packet does not
  change. A packet sent again is the same encrypted packet: all 166 in a one-minute call
  from the app had the same contents as the first copy.
- **Not on Android.** Its build can't change the weight yet, so the app doesn't offer to send
  again there either.
- **Not measured:** speech scores in the app, Windows, and real networks.

What did not help, in Chromium:

- LiveKit's duplicate packets (RED), which its kits switch off in encrypted calls. They do
  work with encryption, but the upload grew from 105 to 194 kbps, and the server then no longer
  sends lost packets again. The longest gap was still 230 ms.
- 10 ms packets. The longest gap was still 180 ms.

Both people in these app calls ran in one program. There, turn off echo removal to measure
gaps: it hears one person's voice from the other's speaker, and cuts out real speech.

## After a network cut

Nobody has to click anything. The app keeps the call, and sound returns by itself. The
[step 2 plan](plans/step-2-voice-proof.md) asks for voice within 5 seconds after a cut of
10 seconds. Measured on Linux on 2026-12-26, with both people cut off from both servers,
from the moment the network returned until both heard each other without another break:

| Cut | Before | Now | Runs now |
| --- | --- | --- | --- |
| 10 seconds | 4.1 to 6.2 s | 0.4 to 1.2 s | 15 |
| 30 seconds | Out of the call after 5 s | 1.4 to 1.9 s | 4 |

Five of these runs used the settings in `deploy/livekit.yaml` and an address that is
forwarded to the server, as a home router does.

The app must be able to reach the address that the media server announces (`--node-ip`).
If it can't, a call can still start, because the server reaches the app from its side, but
a cut of 10 seconds then takes 11 to 13 seconds to recover. A test server started with
`--node-ip 127.0.0.1` is such a case: it announces that address but doesn't listen on it.

Three things decide this:

- `allow_tcp_fallback: false` in `deploy/livekit.yaml`. If a connection breaks within 90
  seconds of its start, LiveKit's server assumes that UDP does not work and moves the call
  to TCP, which took 3.5 to 6 seconds and stopped sound that had already returned. When UDP
  really is blocked, apps still find TCP by themselves: after about 18 seconds if it is
  blocked in the middle of a call.
- `call_socket.dart` in the app ends an attempt to connect once it has taken too long. The
  kit only stops waiting for it. The attempt then went through after the network was back,
  and the server took it for a second copy of the same person and removed the first.
- `call_room.dart` in the app corrects a fault in the kit's version 2.16.0 that sometimes
  left people without incoming sound for 10 seconds.

A call also goes on while the Null9 server is away, because the media server carries the
sound. Not measured yet: a cut like this on Windows and Android. Where UDP is blocked from the
start, sound took 13 seconds to return after a 10-second cut.

## When the network changes

Moving from Wi-Fi to mobile data, or back, keeps the call and its security code. Calls, streams, whispers
and messages go over as soon as the system names the new network. If that takes longer than half a second,
"Changing networks" shows. Measured on 2027-01-01 on an Android emulator and a Linux computer, with both
networks there, as the middle of 20 moves for the phone and 6 for the computer:

| Move | Others hear them | They hear others |
| --- | --- | --- |
| Phone, to mobile data | After 0.8 s | After 0.4 s |
| Phone, to Wi-Fi | After 0.7 s | After 0.7 s |
| Computer, to mobile data | After 3.4 s | After 0.9 s |
| Computer, to Wi-Fi | After 1.2 s | After 1.7 s |

After 5 seconds without any network, voice on the phone was back 0.2 to 0.7 seconds after the new one worked,
and 2.6 seconds at most.

If the keys of the call changed in the meantime, nothing is sent until the new ones are there. If the server
has an address that only works at home, Null9 says so when the call is lost on the way out.

[The test](../tests/networks/README.md) has all numbers, what still holds a computer up, and steps for trying
it with a real phone. That part is [#953](https://github.com/Sinoffate/null9/issues/953).
