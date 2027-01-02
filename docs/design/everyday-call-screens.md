# Screens for everyday calls and live alerts

**Status:** Proposals for [#622](https://github.com/Sinoffate/null9/issues/622). The project owner
has not seen the drawings yet. What each part does comes from the plan in
[pull request 561](https://github.com/Sinoffate/null9/pull/561), which the project owner agreed to.
The same pull request has the second plan, "More for calls and streams", for the line on a channel, the
sleep timer and the widget. What the screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [gaming voice](gaming-voice-screens.md) hold here
too. The app parts are [#631](https://github.com/Sinoffate/null9/issues/631) (hands, breaks, knocks),
[#630](https://github.com/Sinoffate/null9/issues/630) (voices and the microphone) and
[#625](https://github.com/Sinoffate/null9/issues/625) (live alerts). The line on a channel is
[#647](https://github.com/Sinoffate/null9/issues/647), the sleep timer
[#648](https://github.com/Sinoffate/null9/issues/648) and the widget
[#653](https://github.com/Sinoffate/null9/issues/653).

## Rules for these screens

- **Nothing covers the call buttons, "Encrypted" or a warning.** Questions stand in the call panel,
  between the signs and the buttons, and push the panel upwards. So mute, deafen and leave never move.
- **One question at a time** in the panel, in this order: anything about encryption or being moved, the
  last minute of the sleep timer, a knock, someone who asks you to step aside, a ready check, "Lower your hand?", the camera during a break, the microphone. The next one waits.
- **Nothing takes the keyboard focus,** so that no Enter meant for something else lets a person in.
- **The microphone never opens by itself.** Every way back from a break leaves it closed until the
  person opens it.
- **Every sign has words,** in the tooltip, for screen readers and below the name in the call.
- **On an older server,** what needs the server isn't there: hands, breaks, knocking, live alerts, the line on a channel
  and the widget. The sleep timer, even voices and microphone alerts work with any server.
- **On a locked phone,** a notification has no names and no text, as the [security model](../security-model.md#notifications)
  says. It has only "Open", which asks to unlock the phone. The last minute of the sleep timer has "Stay" and "Leave now". Someone who turned
  on "Show names on the lock screen" reads the name of the person and the channel, but never what someone wrote, such as the words of
  a knock or the title of a stream.
- **On a phone, too,** mute, deafen and leave stay in view on every page opened from the call, and above the keyboard.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Raise hand, be right back | At the bottom of the call's page, under "More" in the call panel, and as hotkeys | On the page of the call, beside "Share" |
| Knock | On the page of a channel that the person can't join, and in its menu | The same |
| Let someone in | Above the people in the call, and in the call panel on other pages | The same, and in the notification |
| Even voices, microphone alerts, sounds | Settings, "Voice and sound" | The same |
| Tell me when they go live | The menu of a person, under "Only for you" | The same, by a long press |
| What is going on in a channel | Below the title of the call's page | The same |
| Sleep timer | "More" in the call panel | "More" on the page of the call |
| Channels on the home screen | Not there | Android's own list of widgets |

Neither hotkey is set at first, because either could already mean something in a game. Pressing
one again undoes it.

The call's page has five buttons, and no more get added: "Microphone", "Speaker", "Raise hand", "Be right
back" and "Activities". The last one is what the [game night screens](game-night-screens.md) call "Game night". In "More"
in the call panel, raise hand, be right back and the sleep timer come first. Type to talk and step aside join below them.

**Step aside** has one entry, "Step aside…". For someone with whispers it is called "Talk to a few…", and its
window also leads to "Who hears your whispers", so that the menu gets no longer. While someone is aside, the
call panel says with whom, with "Come back" as the only button. If it ends without them, the same place says why, with
"Stay muted" and "Unmute". There is no hotkey for it. It is on computers only, until the Android app can show who whispers.

## Signs beside a name

![The signs in the channel list, in the call, on a tile and on a camera](desktop-name-signs.png)

- **The order never changes:** hand, break, stepped aside, microphone, sound.
- **When it gets narrow,** the minutes of a break go first, and then the name is cut off. A sign is never
  dropped. In the narrowest channel list with every sign at once, about four letters of a name are left. The
  tooltip and the screen reader have all of it.
- **The hand** has a number, also when it is the only one. So nothing changes its width when a second
  goes up.
- **The break** is a cup with the minutes, blue and not yellow, because it asks nobody for anything. It is
  another sign than the moon of [the status "Away"](social-screens.md#a-status).
- **Stepped aside** is an arrow that splits in two. It doesn't say with whom.
- **The muted sign stays** during a break. It stays coral if a moderator did it.
- **People outside the call** see the same signs in the channel list.

## Raised hands

![Three raised hands in a call](desktop-hands.png)

- **"3 hands up"** is one sign in the row of signs above the people, beside the timer, counters and music. It is there
  as long as there is a hand, and shows who is next. The list of people keeps its own order, so that nobody jumps.
- **"Raise hand"** works at once and becomes "Lower my hand". The call panel says which place the
  person has, on every page.
- **Beside a shared screen** the same row is one line above the screen.

![The opened list, with crosses for someone who may mute people, many hands, and a full row](desktop-hands-list.png)

- **A press on the sign** opens the list, in the order the hands went up. The sign shows at most four people, and the list
  has all of them.
- **When the row is full,** the pictures go first, and then the last signs are behind "2 more". The numbers beside the names stay.
- **With the permission to mute people,** there is a cross at each hand in the list. The menu of a person has "Lower
  their hand" too, under "Moderate". The person reads who lowered it.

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
- **The cup shows only while the person is muted on all of their devices** in the call. If one of them opens its
  microphone, the break is over.
- **"I'm back"** takes the sign away and leaves the person muted. The panel says "You are still muted". Someone who
  was muted by a moderator could not end their break without it.
- **A camera or a shared screen goes on,** because stopping one can't be undone for viewers. The panel
  asks once, "Your camera is still on", with "Turn it off". For a screen it is "You are still sharing", with
  "Stop sharing".
- **The [away channel](gaming-voice-screens.md#away-channel)** works as before. Being moved there ends the break,
  like any move.
- A screen reader says "You are muted. Others see that you are back soon".

![Hands, the question after talking, a break, and the channel list on Android](android-hands.png)

On Android the five buttons share one row. With large text they take two. Mute, deafen and leave at
the bottom of the screen are not touched.

| From | What |
| --- | --- |
| The server | Who has a hand up, in order, live, for everyone who sees the channel |
| | Who is on a break and for how long, as a length of time |
| | Who lowered a hand, for its owner |
| | Whether this person may lower the hands of others |
| | A hand and a break that outlive a lost connection of up to 30 seconds |

## Knocking

![Knocking on a channel that the person can't join](desktop-knock.png)

- **The page of the channel** says why the person can't join and offers "Knock". A press on the channel
  opens it, as today. The words are optional, up to 100 characters. Below them it says that
  whoever runs the server can read them too.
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
- **On a locked phone** it says "Someone knocks on your call". Nobody can be let in without unlocking it, also if names are shown.
  Otherwise anyone who holds the phone could do it.
- **In [streamer mode](main-screens.md#streamer-mode)** a knock is held back at first, also the card in the call panel. The others
  in the call can still let the person in. The page about streamer mode has a switch, "Still tell me about knocks and
  people going live". With it, "Someone knocks" comes, always without a name, a channel or "Let in", also for someone who
  shows names on the lock screen. Only the page of the call says who it is, once the person opens it.
- **"Here for this visit, let in by Mako"** stands below the person for everyone in the call. "Take out
  of the call" works as for anyone.
- A screen reader says "Dax knocks", and the words when the card has the focus.

### Allowing it for a private channel

![The switch in the settings of a channel](desktop-knock-setting.png)

- **"People inside can let others in"** is in the settings of a voice channel, for whoever may manage it.
  It starts off. For a temporary channel that is full, it isn't needed.
- **A visit ends** when the person leaves or is taken out, when the switch goes off, and 30 seconds after the last person has left who
  may be there by their own roles. A lost connection of at most 30 seconds doesn't end it, unless one of these happens meanwhile.
  `security-engineer` has agreed to this, and reviews the server part and the call keys when it is built.

![Knocking, waiting, inside the call, and the locked screen on Android](android-knock.png)

| From | What |
| --- | --- |
| The server | Whether this person can knock here, and if not, a reason that gives nothing away |
| | Knocks for the people inside, without those of people they blocked, with an end |
| | The first "Let in" wins, and the others hear who it was |
| | The end of being let in, also if it comes during a lost connection |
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

![The menu of a person, with "Only for you" opened](desktop-live-follow.png)

- **It stands under "Only for you",** with favorites and one's own name and note for a person. Nobody else learns about
  any of these.
- **One press** there turns it on. A tick in the same place shows that it is on, and another press turns it off. A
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
- **When several go live at once,** the newest cards show, as many as fit in the upper half of the window. The next
  one follows once a card closes. Beside a game, where only the edge bar shows, the system says it.
- **On a locked phone** it says "Someone you follow is live". With names turned on, it has the name and the channel, without
  the title.
- **In streamer mode** nothing comes, also not at the top right. With the switch on the page about streamer mode it says "Someone you
  follow is live", always without the name, the channel and the title.
- **It has no sound of its own,** and uses the one for notifications.
- **If the stream has ended,** "Watch" opens the page that a stream has then.
- A screen reader says "Mako is live. The last boss, third try".

![The menu, sharing, the locked screen and the list on Android](android-live.png)

| From | What |
| --- | --- |
| The server | The people someone follows, the same on all their devices |
| | "Someone went live" with the name, title and channel, only to followers who can see that channel then |
| | Whether to tell followers, sent with the start of the stream |

## What is going on in a channel

![A line on two voice channels](desktop-channel-line.png)

- **The line stands below the channel's name,** also if a group of channels or its people are folded in. A
  channel without one takes no more room than today.
- **In the call** it stands below the title, with who wrote it. "Say what is going on" is there until
  someone does.
- **Anyone in the call who may speak** can change what someone else wrote. The newest counts, and if two people
  write at once, neither is asked.

![Nothing written, writing, not saved, for a manager, for others, and a long one](desktop-channel-line-states.png)

- **An empty line** takes it away. Someone who may manage channels has a cross for that, also from
  outside the call.
- **It is plain text,** without links or formatting, on one line. Streamer mode hides an invite in it.
- **It is not a message.** Nothing becomes unread, and no notification or sound comes.
- A screen reader reads it with the channel, "Workshop, 3 people, last round, then food", and doesn't
  announce changes.

![The channel list, and writing the line on Android](android-channel-line.png)

| From | What |
| --- | --- |
| The server | The line and who wrote it, live, for everyone who sees the channel |
| | Whether this person may write or remove it |

## Sleep timer

![The sleep timer in the menu of the call panel](desktop-sleep-menu.png)

![Setting it](desktop-sleep-set.png)

- **One of two:** a set time, or being quiet for a while. It starts at one hour, then at what was
  used last.
- **"Mute me now"** is offered while the microphone is open, and starts off.

![Waiting for quiet while sharing, and changing a timer](desktop-sleep-windows.png)

- **While someone is muted, that counts as quiet,** because the app must not listen to a closed microphone.
  The window says so. Holding the talk key and talking counts as a word.
- **A share or stream of one's own** ends with the call. The window says so, and so does the call panel if the
  person starts one later. A stream that needs no call ends too, because its host is asleep.

![Set, waiting for quiet, the last minute, staying, afterwards, and after the computer slept](desktop-sleep-states.png)

- **The last minute** makes no sound, doesn't light up a dark screen, and shows a silent notification if
  Null9 is not in front. "Stay" is a press. With an open microphone, a word is enough.
  Someone who is muted can only press, and so the notification has "Stay" too, also on a locked phone.
- **"Stay"** turns a set time off. When waiting for quiet, the count starts again.
- **Afterwards** the call panel says when and why the person left, with "Join again". Null9 joins nothing by
  itself.
- **Others see an ordinary leaving.** Nothing about the timer is sent.
- **It holds for one call.** Leaving ends it, and so does moving to another call or being moved. The call panel then says
  "The sleep timer is off", with "Set it again", for a minute.
- A screen reader says "Leaving in one minute. Press Stay to stay in the call", once. That is the only
  sound it can make.

![Setting it, in the call, a minute before, and the next morning on Android](android-sleep.png)

It needs nothing from the server.

## Channels on the Android home screen

![The widget in two sizes, with numbers, out of date, and choosing the channels](android-widget.png)

- **Up to 4 voice channels** of one server, in the order of the channel list. More servers take more widgets. It
  shows as many as fit its size.
- **A press on a channel** opens Null9 and joins, by the same rules as [a press in the
  app](main-screens.md#joining-a-voice-channel). So it asks first if the person shares something. A press
  beside the channels only opens Null9.
- **Names or numbers:** the switch is right where the widget is added, because others can see a home screen. It is
  also in the settings, under "Notifications". In streamer mode, there are always numbers.
- **It shows no more than names.** Not who talks, is muted or shares, because that is old by the time it arrives.
- **When it can't be right,** it says so. After 2 minutes without a connection there is "As of 14:02", and everything is dimmed. After 30 minutes
  the names are gone. A channel where nothing happens is not out of date. If notifications are turned off, there is no quiet connection, so it says "Turn on notifications on this phone to see who is there" with "Open".
- **A channel that the person can't see any more** goes away without a word. If none is left, it says "Choose
  channels".
- **Large text** makes the rows higher and shows fewer channels. A row is at least 48 high, and a screen reader
  reads it as "Join Workshop, 5 people, Mako, Tess, Orrin and 2 more".

| From | What |
| --- | --- |
| The server | Who is in the chosen channels, each time that the phone asks, at most once a minute, checked each time |

## In the other interfaces

They need a way in, and nothing new to look at. "Raise hand" and "Be right back" join the menu "More" of a
call. An interface shows the hand and the cup where it shows that someone is muted. Questions from the call panel stand
where an interface shows the state of the call, and "Let in" is one press away in each. The page for knocking
opens in the normal view, and so does the window of the sleep timer. Interfaces that have room show the line of a
channel. The command line gets `/hand`, `/brb`, `/knock`, `/doing last round` and `/sleep 60`. `/hand` and
`/brb` work at once, and again to undo.

## Beyond the plan

These points came up while drawing. `planner` has agreed to 1 to 9, and `security-engineer` to the visit in 7 and to 10.

1. **"I'm back"** ends a break without opening the microphone. Someone muted by a moderator needs it.
2. **A whisper key ends a break too,** because the person can then be heard.
3. **"Not now" is never passed on,** and the wait always takes the full two minutes.
4. **The person who was let in is marked** in the call, with who let them in.
5. **Null9 asks about a camera or a share** that is still on during a break.
6. **Whoever streams never learns whether anyone follows them.**
7. **A lost connection of up to 30 seconds** keeps the hand and the break. It keeps a visit to a private channel too, but
   no longer than that.
8. **While someone is muted, the sleep timer takes that as quiet.** The other way would be to listen to a closed
   microphone.
9. **The names on the widget go away** after 30 minutes without a connection, and streamer mode shows numbers.
10. **Streamer mode holds back knocks and live alerts,** unless the person turned them on. They never name anyone there. The
    [security model](../security-model.md#streamer-mode) says so once it is built.
