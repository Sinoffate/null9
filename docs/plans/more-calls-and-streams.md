# More for calls and streams

Six features that the project owner picked from a list on 30 December 2026, after the ones in
[better calls and streams](calls-and-streams.md). **The owner agreed to this plan on
30 December 2026. Nothing of it is built yet.** The sizes and the rules for all of them are the same as there.

| Joins the group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Everyday calls** | [What we are doing right now](#what-we-are-doing-right-now) | Small | |
| | [Sleep timer](#sleep-timer) | Small | |
| **More ways to talk** | [Voices here, other sounds there](#voices-here-other-sounds-there) | Large | A new build of the media library |
| | [Jam mode](#jam-mode) | Large | A trial that decides whether it can work, [direct connections](https://github.com/Sinoffate/null9/pull/516) |
| **Livelier streams** | [Zoom in for everyone](#zoom-in-for-everyone) | Medium | The [pause card](calls-and-streams.md#pause-card) |
| **Phone and couch** | [Null9 on your home screen](#null9-on-your-home-screen) | Medium | |

One size is larger than on the list: "Voices here, other sounds there" was medium.

## What we are doing right now

- **What it does:** one line on a voice channel, such as "last round" or "just talking". It stands under
  the channel's name, so that others know before they join.
- **Anyone in the call who may `speak` can write it.** The newest line counts, and shows who wrote it.
  Someone with `manage_channels` can remove it.
- **It ends with the call.** The topic of a channel stays as it is, for what holds every day.
- **The server can read it,** like a topic. It keeps it in memory only, up to 60 characters, and never logs the
  words. Everyone who can see the channel sees it.
- **Done when:** the line shows for people outside the call within a second, and is gone when the last person has left.
- **Left out:** filling it in from the game that people play. That is shown next to their names already.

## Sleep timer

- **What it does:** "Leave the call at a set time" or "when I have been quiet for a while", chosen in the
  call, on the computer and on the phone.
- **Being muted counts as being quiet,** because the app must not listen to a closed microphone.
- **A minute before,** the app shows a sign, without a sound. A press or a spoken word keeps the
  person in the call. Someone who is muted can only press.
- **It leaves like any other person,** and stops the streams that the person watches. If they
  share something themselves, that ends too, and the app says so when the timer is set.
- **Nothing is sent about it.** Being quiet is decided on the device. Someone who snores into an open microphone isn't
  quiet, so the app offers to mute when the timer is set.
- **The [away channel](../server-api.md#away-channel)** works as before. Whichever comes first counts.
- **It holds for one call,** and has to be set again for the next.
- **Done when:** a phone with its screen off leaves on time, and a computer that slept leaves right after it wakes.
- **Left out:** putting the computer to sleep.

## Voices here, other sounds there

- **What it does:** three choices in the sound settings, each with its own device: voices, streams and the
  soundboard, and the app's own sounds. All three start on the same device, as today.
- **What makes it large:** our media library mixes everything that it plays, and gives it to one device. The second device
  needs a player of our own that keeps up with its clock.
- **The echo is the hard part.** The app removes from the microphone what it plays itself. It knows only what the first
  device plays. A stream on the speakers would go back into the call, unless the echo removal hears of it too. That takes a small patch in our
  [own build](../decisions/0011-own-build-of-the-media-library.md).
- **The [trial](https://github.com/Sinoffate/null9/issues/649#issuecomment-8242779116) says that it works,** on Windows and Linux in simulated rooms. The stream comes back about as quietly as
  today with one speaker, except in the first 3 to 5 seconds. A speaker that plays 200 ms late still worked, and one that plays 400 ms late didn't, so
  some Bluetooth speakers are too slow. No real speakers or headsets were tried yet.
- **Volumes, deafening and mutes** work the same on both devices. When one is unplugged, its sounds go to the other.
- **The app's own sounds can come first,** as a small step. They are files that the app plays, with no echo that matters.
- **Done when:** with a stream on the speakers and voices on a headset, the others in the call hear no echo of
  the stream, and picture and sound stay together.
- **Left out:** Android, and a device for each person.

## Jam mode

- **What it does:** a channel for playing music together: as little delay as possible, stereo, and nothing
  cleaned out of the sound.
- **We don't know yet whether it can work.** A [study with musicians](https://www.mdpi.com/1999-5903/17/8/337) found that
  they stay together with up to about 40 ms from one to the other. Our voices take
  [about 100 ms](../voice-settings.md#where-the-delay-goes) in the test, with 30 ms of that for the network, and a real
  microphone and speaker come on top. So more than half has to go.
- **What the trial changes:** packets of 10 ms, a direct connection without the server between, no waiting for late packets,
  the smallest sound buffers that the system allows, and no echo or noise removal. It also measures what is left
  when each part is as fast as it can be.
- **The trial decides:**
  - **At most 40 ms** from instrument to ear, between two homes in the same region: we build jam mode for two people first, and try more after that.
  - **More than that:** we build only the good sound, in stereo and without cleaning, for lessons and for playing to
    others. It gets another name, because "jam" would promise something it can't do.
- **What the [trial](../../tests/jam/README.md) found** on 2026-12-31: today's sound engine takes at least 81 ms between two homes, before
  the sound card. A sound path of our own takes 26 ms. A real sound card adds about 9 to 16 ms, so two people can stay
  under 40 ms, narrowly, with a ping of at most 30 ms, a cable and a sound card with short buffers. If a
  try between two real homes confirms this, we build it for two people first, on a sound path of our own.
- **What it asks from people:** headphones, because there is no echo removal, and a cable instead of Wi-Fi. The app says so
  before the first time, and shows the delay to each person.
- **Encryption and the constant bitrate stay.** A direct connection shows the players' network addresses to each
  other, so the rules of [direct connections](https://github.com/Sinoffate/null9/pull/516) hold, and both have to agree.
- **Done when:** two musicians play a song together over the internet and say that they would do it again.
- **Left out:** a metronome, recording each instrument, and Android, whose sound takes longer.

## Zoom in for everyone

- **What it does:** while the person who shares holds a key, all viewers see the part around the mouse twice as large. It
  follows the mouse smoothly. Letting go shows everything again.
- **It is made before sending,** in the [share part](../../app/share_part/README.md), in the same step as the pause card
  and the camera. So every viewer sees it, older apps too, and there is nothing new to encrypt.
- **It can be sharper, not only larger.** If the screen has more dots than the stream, the enlarged part shows
  dots that the stream leaves out otherwise.
- **It never shows more than what is shared.** At the edge of a shared window, it stops.
- **The camera and a card aren't enlarged.** They stay in their place on top.
- **Where the mouse is:** Windows tells the share part. Under Wayland, GNOME and KDE send the mouse beside the picture,
  and desktops built on wlroots don't, as [our trial](../../tests/wayland_mouse/README.md) shows. There the key
  does nothing, and the settings say so. With the mouse beside the picture, the share part has to draw it itself.
- **Shares that the app captures itself,** on Linux under X11 and on Windows without a graphics card encoder, don't have it.
- **Done when:** a viewer sees the enlarged part within a quarter of a second, and a game keeps its frame rate.
- **Left out:** drawing on the screen, streams from OBS, and zooming by each viewer for themselves, which needs nothing from the host
  and can come on its own.

## Null9 on your home screen

- **What it does:** a small Android widget with the voice channels that the person chose, and who is in them. Pressing one opens Null9
  and joins.
- **Joining goes by the usual rules:** the microphone does what the person set for joining a call. Android
  [allows a microphone after a press on a widget](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start).
- **It has to stay fresh without draining the phone.** Android itself
  [refreshes a widget every 30 minutes at best](https://developer.android.com/develop/ui/views/appwidgets/advanced). But Null9 already holds
  the [quiet connection](../server-api.md#the-quiet-connection-for-phones). The phone asks over it who is in the chosen channels, at
  most once a minute and only while it is in use, and the server answers each time. The server never sends it by
  itself. Without a widget, nothing is added.
- **Without that connection,** because the person turned it off or the network is gone, the widget says how old it is. After 30 minutes the
  names go away, so that it never shows old ones as if they were new.
- **Others can read a home screen,** so the widget can show numbers instead of names. In the app's settings, that is one switch. Streamer mode
  always shows numbers.
- **The server** checks for each message what the person may see. It learns which channels are on the widget. The connection still doesn't make
  someone online.
- **Done when:** the widget is right within a minute after someone joins, and a night with it costs at most one percent of battery more than
  without.
- **Left out:** buttons for mute and leave, and iPhones.

## In which order

- **At once:** what we are doing right now, and the sleep timer. The server part of the first belongs next to raised hands, so it
  comes after [#624](https://github.com/Sinoffate/null9/issues/624).
- **After their trials,** which are done: a second sound device now, and jam mode only if two people can play together between
  [two real homes](https://github.com/Sinoffate/null9/issues/890).
- **After the pause card:** zoom in for everyone.
- **The widget** at any time. `security-engineer` said yes, with the conditions in [#653](https://github.com/Sinoffate/null9/issues/653).
- The patch for the echo removal goes into the same build of the media library as the one for
  [rewind](calls-and-streams.md#rewind-a-stream), if both are ready at about the same time.

**Open issues:** the line on a channel ([#647](https://github.com/Sinoffate/null9/issues/647)), the sleep timer ([#648](https://github.com/Sinoffate/null9/issues/648)), a second sound device ([#887](https://github.com/Sinoffate/null9/issues/887)), jam
mode between two homes ([#890](https://github.com/Sinoffate/null9/issues/890)), zoom ([#652](https://github.com/Sinoffate/null9/issues/652)) and the widget ([#653](https://github.com/Sinoffate/null9/issues/653)).

## What needs an answer first

From `security-engineer`, once jam mode is to be built: do the rules for direct connections between two people hold for a channel too, and what has to change for
more than two?

**What was tried:** only the three trials, for [little delay](../../tests/jam/README.md), a [second sound device](https://github.com/Sinoffate/null9/issues/649#issuecomment-8242779116) and the
[mouse under Wayland](https://github.com/Sinoffate/null9/pull/908). The other facts come from reading our code on 30 December 2026, and from other projects' own pages.
