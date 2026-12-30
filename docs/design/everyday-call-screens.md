# Screens for everyday calls and live alerts

**Status:** Proposals for [#622](https://github.com/Sinoffate/null9/issues/622). The project owner
has not seen the drawings yet. What each part does comes from the plan in
[pull request 561](https://github.com/Sinoffate/null9/pull/561), which the project owner agreed to.
What the screens added to it is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [gaming voice](gaming-voice-screens.md) hold here
too. The app parts are [#631](https://github.com/Sinoffate/null9/issues/631) (hands, breaks, knocks),
[#630](https://github.com/Sinoffate/null9/issues/630) (voices and the microphone) and
[#625](https://github.com/Sinoffate/null9/issues/625) (live alerts).

## Rules for these screens

- **Nothing covers the call buttons, "Encrypted" or a warning.** Questions stand in the call panel,
  between the signs and the buttons, and push the panel upwards. So mute, deafen and leave never move.
- **One question at a time** in the panel, in this order: anything about encryption or being moved, a
  knock, a ready check, "Lower your hand?", the camera during a break, the microphone. The next one waits.
- **Nothing takes the keyboard focus,** so that no Enter meant for something else lets a person in.
- **The microphone never opens by itself.** Every way back from a break leaves it closed until the
  person opens it.
- **Every sign has words,** in the tooltip, for screen readers and below the name in the call.
- **On an older server,** none of these buttons are there.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Raise hand, be right back | At the bottom of the call's page, under "More" in the call panel, and as hotkeys | On the page of the call, beside "Share" |
| Knock | On the page of a channel that the person can't join, and in its menu | The same |
| Let someone in | Above the people in the call, and in the call panel on other pages | The same, and in the notification |
| Even voices, microphone alerts, sounds | Settings, "Voice and sound" | The same |
| Tell me when they go live | The menu of a person | The same, by a long press |

Neither hotkey is set at first, because either could already mean something in a game. Pressing
one again undoes it.

## Signs beside a name

![The signs in the channel list, in the call, on a tile and on a camera](desktop-name-signs.png)

- **The order never changes:** hand, break, microphone, sound.
- **When it gets narrow,** the minutes of a break go first, and then the name is cut off. A sign is never
  dropped. In the narrowest channel list with every sign at once, about four letters of a name are left. The
  tooltip and the screen reader have all of it.
- **The hand** has a number, also when it is the only one. So nothing changes its width when a second
  goes up.
- **The break** is a cup with the minutes, blue and not yellow, because it asks nobody for anything. It is
  another sign than the moon of [the status "Away"](social-screens.md#a-status).
- **The muted sign stays** during a break. It stays coral if a moderator did it.
- **People outside the call** see the same signs in the channel list.

## Raised hands

![Three raised hands in a call](desktop-hands.png)

- **"Hands up"** stands above the people as long as there is a hand, in the order they went up. The list of
  people keeps its own order, so that nobody jumps.
- **"Raise hand"** works at once and becomes "Lower my hand". The call panel says which place the
  person has, on every page.
- **Beside a shared screen** the row is one line above the screen. If it doesn't fit, it shows the first hand
  and "and 2 more".

![The row for someone who may mute people, and with many hands](desktop-hands-moderator.png)

- **With the permission to mute people,** there is a cross at each hand. The menu of a person has "Lower
  their hand" too. The person reads who lowered it.

![After talking, muted by a moderator, lowered by someone else, and when it fails](desktop-hand-states.png)

- **"Lower your hand?"** comes when the person has talked for 3 seconds and then was quiet for 3. It goes
  away after 30 seconds, and comes back after the next time they talk. "Keep it up" ends the question
  for this hand.
- **The sound** plays for others when a hand goes up, and not when it goes down. Several within 2 seconds
  are one sound.
- **No notification** comes, because a hand in a call can wait until someone looks.
- A screen reader says "Tess raised a hand" and "Your hand is up, third", and nothing when others lower
  theirs.

## Be right back

![A person who is right back, as they see it](desktop-back-soon.png)

- **One press** mutes the microphone and shows the cup. There is no window and no question. The
  microphone closes first, also for people who [only watch](../streams.md), and does so even if the server can't be reached.
- **The minutes** count up from "gone 1 min", and from an hour on as "gone 1 h 5 min". In the first
  minute it says "Back soon" only.
- **It ends** with "Unmute", with the talk key or a whisper key, which work as always, and with leaving or
  moving to another call.
- **"I'm back"** takes the sign away and leaves the person muted. The panel says "You are still muted". Someone who
  was muted by a moderator could not end their break without it.
- **A camera or a shared screen goes on,** because stopping one can't be undone for viewers. The panel
  asks once, "Your camera is still on", with "Turn it off". For a screen it is "You are still sharing", with
  "Stop sharing".
- **The [away channel](gaming-voice-screens.md#away-channel)** works as before. Being moved there ends the break,
  like any move.
- A screen reader says "You are muted. Others see that you are back soon".

![Hands, the question after talking, a break, and the channel list on Android](android-hands.png)

On Android the five buttons share one row. With large text they take two. The four at the bottom
of the screen are not touched.

| From | What |
| --- | --- |
| The server | Who has a hand up, in order, live, for everyone who sees the channel |
| | Who is on a break and for how long, as a length of time |
| | Who lowered a hand, for its owner |
| | Whether this person may lower the hands of others |
| | A hand and a break that outlive a lost connection of up to 15 seconds, as the join sounds do |

## Knocking

![Knocking on a channel that the person can't join](desktop-knock.png)

- **The page of the channel** says why the person can't join and offers "Knock". A press on the channel
  opens it, as today. The words are optional, up to 100 characters.
- **Who is in there** is what the channel list shows already. The page says nothing more.

![Full, waiting, let in, no answer, empty, not allowed, reconnecting, after leaving, and too late](desktop-knock-states.png)

| State | What the page says | What can be done |
| --- | --- | --- |
| Full | "Match 2 is full", and how many are in there | Knock |
| Waiting | "You knocked on Staff room" | Take it back, or go on with something else |
| Let in | "Mako let you in" | Join within 2 minutes |
| Not let in | "Nobody could let you in just now" | Knock again, after a while |
| Nobody inside | "Nobody is in there" | Nothing. "Knock" comes back when someone is |
| Letting in is off | What it says today | Nothing |

- **Nobody is put into a call.** Being let in gives a button, and a notification if the person looks at
  something else. Someone in another call reads which one they would leave.
- **"Not now" is never passed on.** The person outside reads the same after two minutes whether
  someone pressed it, nobody looked, or someone inside blocked them. The app and the server must not
  end the wait early, because that would tell.
- **A channel that the person can't see** has no page, so there is nothing to knock on.

### Inside the call

![Someone knocks, seen from the call's page](desktop-knock-heard.png)

![The same while reading a channel](desktop-knock-elsewhere.png)

- **"Not now"** puts the knock away for the one who pressed it. Others can still let the person in.
- **The card says what letting in means:** how long the person could stay in a private channel, or that it
  makes room in a full one. In a private channel it says so each time, because that person's roles don't open it.

![Two knocks, a full channel, during a game, someone was faster, a failure, and the guest in the call](desktop-knock-inside.png)

- **In a game** a notification has both buttons. It leaves out the words, because others may see
  the screen. With "Do not disturb" no notification comes. The sound does, because it belongs to the call.
- **On a locked phone,** "Let in" asks to unlock it first. Otherwise anyone who holds the phone could let
  someone in.
- **In [streamer mode](main-screens.md#streamer-mode)** the notification says "Someone knocks" without a
  name.
- **"Here for this visit, let in by Mako"** stands below the person for everyone in the call. "Take out
  of the call" works as for anyone.
- A screen reader says "Dax knocks", and the words when the card has the focus.

### Allowing it for a private channel

![The switch in the settings of a channel](desktop-knock-setting.png)

- **"People inside can let others in"** is in the settings of a voice channel, for whoever may manage it.
  It starts off. For a temporary channel that is full, it isn't needed.
- **It is not built before `security-engineer` has answered** the plan's first question. Without it, the rest of
  knocking still works for full channels.

![Knocking, waiting, inside the call, and the locked screen on Android](android-knock.png)

| From | What |
| --- | --- |
| The server | Whether this person can knock here, and if not, a reason that gives nothing away |
| | Knocks for the people inside, without those of people they blocked, with an end |
| | The first "Let in" wins, and the others hear who it was |
| | The end of being let in, and a lost connection of up to 15 seconds that doesn't count as leaving |
| | Who is there only for this visit, and who let them in |

## Trouble with the microphone

![Too quiet, distorted, an echo, and a problem with encryption that comes first](desktop-microphone-trouble.png)

- **Only the person sees it,** once in a call, without a sound or a notification. It stays until they
  close it or leave, so someone in a game finds it later.
- **"Look at it"** opens "Voice and sound", with the choice of microphone and its level in view.
- **It never says that something is certain.** Nothing is wrong with "hard to hear" for someone who whispers on
  purpose, and "Close" is enough.
- **Echo** is drawn, and waits for the trial in the plan.

![The switches and the sounds in the settings](desktop-voice-switches.png)

- **"Even out voices"** starts off, and says that nobody is told. It works at once, in the middle of a call.
- **Microphone alerts** start on.
- **The two sounds** have a volume each, as those for joining do, and are off at the bottom.

![An alert in a call, and the switches on Android](android-microphone.png)

## Tell me when they go live

![The menu of a person](desktop-live-follow.png)

- **One press** turns it on. A tick in the same menu shows that it is on, and another press turns it off. A
  short message says that the other person is not told, with "Undo".
- It is in every menu about a person: in the channel list, the list of people, a message and a stream. It is not
  there for oneself, or for someone the person blocked.

![After the choice, the settings, sharing in a call, streamer mode, too late, and a failure](desktop-live-states.png)

- **The list** stands under "Notifications" in the settings, and says who can read it. That is also where
  someone finds a person who no longer streams.

### Starting a stream

![The window for starting a stream](desktop-live-start.png)

- **"Tell people who follow me"** is on for a stream, and off for a share in a call. It is set fresh each time
  and not kept with the other choices of the window. So nobody is told by habit.
- **The window never says how many people follow,** not even that nobody does. That would tell the
  person what the menu promises to keep.
- The window for [streaming from OBS](../obs-streams.md) has the same switch.

### When it happens

![Someone went live while the person is in another call](desktop-live-notice.png)

- **"Watch"** opens the stream. It joins no call, and leaves none.
- **While Null9 is in front,** it stands at the top right for 15 seconds. Otherwise the system shows it. If the
  person watches this stream already, nothing comes.
- **On a locked phone** it has the name and the channel, without the title.
- **In streamer mode** it says "Someone you follow is live".
- **It has no sound of its own,** and uses the one for notifications.
- **If the stream has ended,** "Watch" opens the page that a stream has then.
- A screen reader says "Mako is live. The last boss, third try".

![The menu, sharing, the locked screen and the list on Android](android-live.png)

| From | What |
| --- | --- |
| The server | The people someone follows, the same on all their devices |
| | "Someone went live" with the name, title and channel, only to followers who can see that channel then |
| | Whether to tell followers, sent with the start of the stream |

## In the other interfaces

They need a way in, and nothing new to look at. "Raise hand" and "Be right back" join the menu "More" of a
call. An interface shows the hand and the cup where it shows that someone is muted. Questions from the call panel stand
where an interface shows the state of the call, and "Let in" is one press away in each. The page for knocking
opens in the normal view. The command line gets `/hand`, `/brb` and `/knock`. `/hand` and
`/brb` work at once, and again to undo.

## Beyond the plan

These points came up while drawing. `planner` and `security-engineer` have not agreed to them yet.

1. **"I'm back"** ends a break without opening the microphone. Someone muted by a moderator needs it.
2. **A whisper key ends a break too,** because the person can then be heard.
3. **"Not now" is never passed on,** and the wait always takes the full two minutes.
4. **The person who was let in is marked** in the call, with who let them in.
5. **Null9 asks about a camera or a share** that is still on during a break.
6. **Whoever streams never learns whether anyone follows them.**
7. **A lost connection of up to 15 seconds** keeps the hand, the break and the visit.
