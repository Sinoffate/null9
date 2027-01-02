# Screens for sound

**Status:** Proposals for release 0.5.5
([#575](https://github.com/Sinoffate/null9/issues/575)). Nothing here is built, and the project owner
has not seen it yet. What each part does comes from the plan in
[pull request 549](https://github.com/Sinoffate/null9/pull/549), and where it is found from the
[map of places](https://github.com/Sinoffate/null9/pull/675). What the screens added is listed under
[beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here too.

## Rules for these screens

- **No microphone opens by itself.** Whatever mutes a person here leaves them muted until they unmute.
- **What others hear is never a surprise.** An effect is chosen first and used with a second press.
- **What only this person hears says so.** The volumes and the places of people are never sent to anyone.
- **Deafened means silent.** Neither the mood nor the music plays then.
- **On an older server,** the mood and the music are not there. Effects and places need nothing from the
  server, except for the sign that others see.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Voice effect | "Microphone" on the page of the call | "More", "Microphone" |
| Trying effects without a call, the hotkey | Settings, "Voice and sound" | The same, without a hotkey |
| Place people around you | "Speaker" on the page of the call | "More", "Speaker" |
| How loud the mood and the music are | "Speaker" | "More", "Speaker" |
| Choosing the mood | The settings of the voice channel | The same |
| Music | "Activities", "Music" | "More", "Activities", "Music" |

There is no new button in the main window.

## Voice effects

For [#592](https://github.com/Sinoffate/null9/issues/592).

![Choosing a voice effect behind the button Microphone](desktop-effect-menu.png)

- **Choosing is not using.** After a press on "Robot", the others still hear the normal voice, and the
  menu says so. "Use it" turns the effect on.
- **"Hear it first"** records 5 seconds and plays them back. During a call it mutes the person, because
  the test would be heard otherwise. "Use it" leaves them muted, and the call panel shows it. The settings
  page says so too. The recording is never written to a file, and is gone with the menu.
- **An effect lasts until the person leaves the call.** So nobody starts the next one as a robot
  without knowing.
- **"None"** turns it off at once, without a second press.

![Trying effects in the settings](desktop-effect-settings.png)

- **"How much"** is there for "Higher" and "Lower", in the menu too: "A little", "More" and "An octave", which
  are 4, 7 and 12 half steps. Any amount works, but three are quicker to choose than a slider.
- **"Kind of robot"** has the two that the project owner chose to keep on 2026-12-30. "With melody" follows
  the voice up and down, and is chosen at first. "One tone" always talks at the same height.
- **The hotkey** turns the last effect on and off. None is set at first. It never unmutes.
- **The last line stays.** The [trial](https://github.com/Sinoffate/null9/pull/701) says that a changed
  voice can be changed back, so the app must not promise that it hides anyone.

![Testing, using, the sign for others, comparing codes, a failure, and without the permission](desktop-effect-states.png)

- **The call panel** says "Others hear you as a robot", "with a higher voice", "with a lower voice" or "as
  on a radio", in the place of "Others hear you". A phone has less room and says "Heard as robot".
- **Others see a sign** beside the name, on the page of the call and in the channel list. It is the same for
  every effect. A screen reader says "Ann, uses a voice effect".
- **Comparing codes** turns the own effect off when the window opens, and the hotkey does nothing until it
  closes. The other person's app can't know that the window is open. So if they use an effect, the window
  asks for it to be turned off.
- **That sign comes from the other app through the server.** It is a help and no proof: someone who
  wants to deceive can leave it out. So it never turns "Codes match" on or off. Only the code counts, and
  the comparison can always be finished.
- **If an effect fails,** the person is muted, as when a microphone is unplugged.

![Voice effects on Android](android-effect.png)

| From | What |
| --- | --- |
| The voice path | The effects there are, and whether one runs, started or failed |
| | A recording of 5 seconds with an effect, while nothing is sent |
| The server | For each person in the call, whether they use an effect, but not which one |

## Placing people around you

For [#594](https://github.com/Sinoffate/null9/issues/594). It is built only if its trial works.

![Placing people around you](desktop-places.png)

- **A half circle in front.** People stand from far left to far right. Behind is left out, because
  most people can't tell it from in front through headphones.
- **Dragging moves someone along the circle,** and what they say comes from there at once. There is no
  nearer or farther, because the volume is in the menu of the person.
- **The list does the same without dragging.** Each press on an arrow is 15 degrees. In the picture, the
  arrow keys do it too. The words are "Far left", "Left", "A little left" and "In the middle".
- **It is off at first.** Turning it on for the first time spreads everyone evenly.
- **The places are kept on this device,** for each person and server. They don't go to the person's other
  devices, so the server never learns them.
- Only voices have a place. Music, the mood, the soundboard and shared sound stay in the middle.

![Off, someone new, many people, a speaker with one channel, alone, and a failure](desktop-places-states.png)

- **Someone who comes back** gets their old place. Two people can stand close together, and the one that
  is moved lies on top.
- **With more than 8 people** the pictures get smaller, and the names are only in the list.
- **A speaker with one channel** turns the switch off for as long as it lasts, with the reason. Placing
  people starts again by itself with a speaker that has sides.
- **On Android** it works the same. Someone who turns on "Try what comes after 0.5.0" after a call has to
  start the app again first. Until then, "Place people around you" is not in the menu.

| From | What |
| --- | --- |
| The voice path | Whether it can place voices, and whether this speaker has two channels |
| This device | The angle for each person, from 85 degrees left to 85 degrees right |

## The mood of a channel

For [#596](https://github.com/Sinoffate/null9/issues/596).

![The mood in the settings of a voice channel](desktop-mood-settings.png)

- **It stands below the codec and the bitrate,** for those who may change the channel's sound.
- **The call panel stays bright** beside the window, so muting and leaving always work.
- **The arrow plays a mood only for this person,** and one at a time. Closing the window stops it.
- **"Save"** changes it for everyone in the call. The old one fades out and the new one in.

![The speaker, with how loud the mood and the music are](desktop-speaker-menu.png)

- **"Only for you"** has a slider for what plays now. Without a mood there is no "Mood", and without music
  no "Music". All the way down turns it off. While music plays, "Mood" says "Waits for the music".
- **One volume counts for every mood** and every server on this device. It is 50% at first.
- **While someone talks** both get quieter, and the slider doesn't move.

![The first time, turned off, beside music, a lost speaker, deafened, and without the permission](desktop-mood-states.png)

- **The first mood on a device explains itself once,** above the people. Otherwise someone hears rain and
  looks for the reason. It goes away with an answer, or when the person leaves the call.
  It doesn't promise that others can't hear it through a microphone, because nobody measured that yet.
- **Music comes before the mood.** The mood fades out when a song starts for this person, and comes back
  when the queue ends. Someone who doesn't listen to the music keeps the mood.

![The speaker, placing people, a first mood, and the channel settings on Android](android-places-mood.png)

| From | What |
| --- | --- |
| The server | The mood of a channel, as a name. An app that doesn't know the name plays nothing |
| | Whether this person may change the channel's sound |
| This device | How loud moods are, and whether the first one was explained |

## Music

It has no issue yet. It waits for the server's record and the Plex part of
[#529](https://github.com/Sinoffate/null9/issues/529).

![Music in a call, with its queue](desktop-music.png)

- **The song stands in the row of signs** above the people. A press opens the queue at the side, and on
  Android a page. While a vote runs, the sign has the count.
- **Everyone who listens** can add songs, move them, pause, and vote. The menu of a song has "Take it out"
  for whoever added it.
- **A skip takes more than half** of those who listen. Whoever added a song can skip it alone, and so
  can those who may take people out of the channel.
- **Moving a song** works by dragging, and with "Move up" and "Move down" in its menu for the keyboard and
  for screen readers.
- **The volume** is the same one as behind "Speaker".
- **Nothing here says "Encrypted",** because the queue is not. The sign of the call stays, because the voices are.

![Adding songs from Plex](desktop-music-add.png)

- **One field for everything:** words search the person's Plex servers, and a pasted link is recognized.
- **The app can't tell who else may open a Plex server,** so it promises nothing. Each person finds
  out for themselves, as below.
- The queue holds up to 100 songs, and ends when the call is empty.

![Being asked, empty, signing in, no access, votes, trouble, YouTube, Spotify, and without the permission](desktop-music-states.png)

- **Listening is a choice.** The question stands in the call panel. "Listen" counts from then on for
  that Plex server. Until then the queue has a note in the place of each cover, because covers come
  straight from Plex. After "Not now" nobody asks again during this queue, and the sign leads there.
  Without an answer, the app contacts nobody.
- **Starting the music** takes the same permission as starting a video to watch together. Afterwards it
  takes none.
- **A song from YouTube** is a video, with the
  [question before the first one](https://github.com/Sinoffate/null9/pull/530). Someone who hides it
  hears nothing until the next song from Plex, and "Show the video" brings it back.
- **A song from Spotify** can't be added. Null9 explains the Jam, and does not open or read the link.

![The sign, the queue, adding songs and being asked on Android](android-music.png)

| From | What |
| --- | --- |
| The server | The queue in order, with title, artist, length and who added each song, and a number that grows with each change |
| | What plays, since when, or who paused it, as for watching together |
| | The votes, and how many are needed |
| | Whether this person may start music, and take out songs of others |
| Plex | Covers and search, straight to the app |

By the rules of `security-engineer`, the app sends a Plex server only the token that Plex gives for that one
server, never the one for the whole account. It does so only over HTTPS, and follows no redirects.

## For whoever builds it

- **The mood and the music must not go into the call,** also not through a shared sound of the computer
  or a recording of the call. For the microphone, this has to be measured on loudspeakers.
- **Colors and movement carry nothing alone.** Every state above has its words.

## In the other interfaces

They get no part of their own. "Microphone", "Speaker" and "Activities" open in the normal view, and the
question about music comes as a shared notice. The sign for an effect joins the shared list of signs
beside a name. The command line gets `/effect robot`, `/effect none` and `/music`.

## Beyond the plan

These points came up while drawing. `planner` agreed to 1 to 7 on 2026-12-30, and the plan says the
same, except for 3, which changed afterwards. `ux-engineer` agreed to 8 for the map of places.

1. **The test mutes the person,** and they stay muted afterwards.
2. **An effect ends with the call.**
3. **A warning, and no lock,** while the other person shows the sign of an effect. The first drawing made
   "Codes match" wait. `security-engineer` asked that nothing from the server can hold up a comparison.
4. **A failed effect mutes,** instead of letting the normal voice through.
5. **Music comes before the mood.**
6. **The question before listening,** because Plex and the owner of the Plex server learn who listens.
7. **Starting music takes the permission to start streams.**
8. **On Android, "Microphone" and "Speaker" are in "More".** The map of places does not name them there
   yet, and will. With them, "More" has the 10 entries that the map allows.
