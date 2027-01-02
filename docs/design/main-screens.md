# Main screens and call controls

**Status:** The project owner approved the look on 2026-12-26, with dark as the
default and room for people to make it their own. The theme maker is
still a proposal.

This says what each screen shows and what it needs from the
[Null9 server and media server](../architecture.md). It names needs, not an
interface: the service's own documentation decides the shape.

## Rules for every screen

- Mute, deafen and leave are one action away for as long as someone is in a call,
  whatever else is open, settings included. The Android call bar holds all three.
- A sign that someone is talking uses a shape as well as a colour.
- Desktop and Android have their own layouts, with the same names for things.
- Everything works by keyboard and screen reader, and with larger text.
- Dark is the default. Light is one of the themes people can pick.
- No colour, size or spacing is fixed in a screen's code. All of them come from the
  theme.

A new feature gets its place from [where things go](where-things-go.md).

## The first tour

![A note of the tour beside the first voice channel](desktop-tour.png)

Someone who just made an account gets up to four short notes: the first voice channel, the message box,
the line "Streams", and the settings. People who had an account before the tour existed, or who sign in
on another device, don't get it. `app/lib/tour/` has it.

- **A small card** with an arrow stands beside its place, and a line goes around that place. The card never covers
  it. The rest of the window isn't darkened and works as always. Nothing slides.
- **It presses nothing,** joins no call and sends nothing.
- **Only what is there:** a note is left out without the permission, on an older server, or where this device
  can't share.
- **"Skip"** is on every note but the last, which has "Done". Escape does the same while the
  card has the keyboard. The card takes the keyboard only if nobody is typing, and gives it back.
- **Opening something or joining a call is not "Skip".** The card goes away, and the next note comes once the
  channels are on screen again without a call.
- **It counts as seen** from the first note on, also if the app closes. This is kept on the device, and the server
  doesn't learn of it. "Show the tour" under "Updates" starts it again.
- **The first note** has "Test your microphone", which opens "Voice and sound".
- **On a phone** the second note points at the first text channel, because the message box is on its own page.
- **In another interface** the same sentences stand in one window without arrows.

![The tour on a phone](android-tour.png)

## Using the room

![A channel in the tighter layout](desktop-tight-chat.png)

**Chosen by the project owner, 2026-12-27,** who found that the app wasted a lot of space:
less empty space, with the same colors, font and text size. "Roomy" in the look settings
brings back the wider spacing and two lines for each person. The rest is the same in both.

- **Messages from one person** within five minutes stand under one picture and name. Someone
  else's message, a new day, a message with replies and a message that someone asked to see
  end that. Messages from deleted accounts are never put together, because nobody can tell
  which account wrote them.
- **The time of a message without its own name** shows when the mouse is over it or the
  keyboard is on its menu. On a phone it is in that menu. Screen readers get the name and the
  time with every message.
- **Lines of text** end after about 90 characters, however wide the window is.
- **Rows for a mouse** are at least 30 high, and higher with large text. For a finger they
  stay at least 48.
- **People in a call** stand in tiles of at most 360 wide, in rows of the same length. A tile
  does not move or change its size when someone talks.
- **With a shared screen,** people stand below it or beside it, wherever the screen gets
  larger. A screen of the usual shape gets them beside it only in a very wide window.

![A call in the tighter layout](desktop-tight-call.png)

A theme saved as "roomy" stays so. The ready-made themes became compact, also for people who
already used one.

### Two channels side by side

![A channel beside another](desktop-two-channels.png)

In a window of at least 1,800 wide, a second channel can stand beside the open one. It can
be a text channel, or a voice channel with its call and shared screens.

- **Only the person opens it,** with the button at the top of the channel or a right click in
  the channel list. Opening a voice channel there does not join its call.
- **It stays** until the person closes it. The device remembers one for each server. In a
  narrower window it waits, and comes back when there is room.
- **The channel list, Threads, Search, Streams and a watched screen** open on the left, so a
  stream can stand beside a chat. Choosing the channel on the right swaps the two, so that
  no channel is there twice.
- **Both count as seen** when their newest message is on screen. The list of people is about
  the channel on the left.
- Settings take the room of both.

## Joining a server

![Desktop form for joining a server](desktop-join.png)

![Android form for joining a server](android-join.png)

| Shows | Needs |
| --- | --- |
| Server address, username, password | Sign-in, and a clear reason when it is refused |
| "I have an invite" | Invites that carry the server's address |
| "Set up this server", when a new server has no accounts yet | A sign that nobody has an account, asked before the password is sent, and the setup code that its owner has |
| What the person running the server can see | Text that stays in step with the [security model](../security-model.md) |

Someone who turned on the second step is asked for a code after a right password. The same
field takes a recovery code. Someone with a [security key](#security-keys) or a
[smart card](#smart-cards) can use that instead.

![Android sign-in asking for a code from an authenticator app](android-two-factor-sign-in.png)

### Message of the day

It is only in the app for people who try what comes after 0.5.0.

- **It stands above the messages** until "Got it", and covers nothing. On a phone it stands above the
  channels. It shows three lines of its text. "Read all of it" opens the rest in its place.
- **Once for each message.** "Got it" counts on all devices, also when the server hears of it later.
- **In a call** it waits until the call is over.
- **To read it again,** open the menu of the server: a right click on its name at the top, or the arrow
  beside it on a phone. "New" stands there while the person has not seen it.
- **Writing one** is under "Welcome" in the server's settings, for people with that permission. It can have a
  last day. Another heading or text shows it to everyone again.
- **On an older server** none of this is there.

## Channel list

![Android channel list with the people inside each channel](android-channels.png)

On desktop it is always visible, with servers as tabs above it. On Android it is
the first screen.

**Decided by the project owner, 2026-12-26:** voice and text channels are separate.

- A **voice channel** holds people, a call and shared screens. A **text channel** holds
  messages, files and threads. A channel is one or the other.
- They are listed apart, voice first, each kind with its own icon.
- Someone can read any text channel while in a call. The call controls stay, with a
  button to watch a screen being shared in that call.

| Shows | Needs |
| --- | --- |
| Servers someone belongs to | Name and number of people online, for each server |
| Voice channels and text channels | Kind, name and order of each, and only those this person may see |
| People inside each voice channel | Live joins and leaves, sent to anyone allowed to see that channel |
| Who is sharing a screen | Live start and stop |
| Who is talking | In your own call, measured by the app. In other calls, live news from the talker's own app, sent to anyone allowed to see that channel |
| Who is muted or deafened | The word of their own app, sent to anyone allowed to see that channel. In your own call, the app sees by itself who is muted |
| Unread text channels and mentions | Unread state and mention count, the same on every device |

**Decided by the project owner, 2026-12-27:** people outside a call also see who is
talking in it, but hear nothing until they join. A ring around the person's picture shows
it, the same as inside the call. A screen reader says it when it reads that person's row,
and doesn't announce it by itself. This replaces the choice of `security-engineer` from
2026-12-26. The server passes on only who is talking, to people who can see the channel, and
keeps none of it. [Who is talking](../voice-settings.md#who-is-talking) has the rest.

**Asked for by the project owner, 2026-12-29:** icons beside someone in a voice channel show
that they are muted or deafened. Nobody else has any. A crossed-out microphone means muted,
and a crossed-out headset beside it means deafened. The microphone is red if a moderator muted
them. The icons are the same in the open call, a tooltip names each, and a screen reader says
it with the name. An app from before this says nothing, so its person never shows as deafened,
nor as muted to people outside the call.

### Arranging channels

![A text channel dragged into a group, with a line where it would land](desktop-arrange.png)

Whoever may manage a channel or group can move, rename and delete it in the list.

| With | Move | Rename | Everything else |
| --- | --- | --- | --- |
| A mouse | Drag a channel, or a group by its heading | Right click | Right click |
| The keyboard | Ctrl+Shift+Up or Down | F2 | Menu key |
| A finger | Long press, then "Move up", "Move down" or "Move to a group" | Long press | Long press |

Screen readers have the same actions on each channel and heading.

- **Dragging** starts after 6 pixels, so a hand that slips during a click still clicks. A
  line shows where it would land, and the group it would enter is tinted. There is no line
  where it cannot go or would change nothing. Escape ends it. The list scrolls at its edges.
- **Voice stays before text** in a group. A channel dropped among the other kind goes to the
  nearest place it can have.
- **Another group, other permissions:** the app asks. "Keep its own permissions" is chosen,
  and beside "Follow the permissions of Staff" it says who gains and loses access. If both
  have the same rules, nothing is asked.
- **After a move** a message says the new place and offers "Undo" for 10 seconds. It is
  missing when a channel gave up its own permissions, because they cannot be brought back.
- **Each menu** has the name of what it is about at the top, an icon for every entry and a
  line between groups of entries. The entries leave the name out. Screen readers, which offer
  them without the menu, still say it, as in "Rename netcode".
- **Deleting** is last in each menu, behind a line and in the warning color.
- **Renaming** happens in place. Enter saves. Escape or a click elsewhere does not.

### Muting notifications

Everyone can mute text channels for themselves. Nobody else can see it.

- **One channel:** "Mute notifications" in its menu, behind a right click or a long press, and
  behind the bell at the top of the open channel.
- **All text channels of a server at once:** "Mute all text channels" behind the same bell, in the
  menu of the "Text" heading and of the empty part of the list, and in the settings under
  Notifications.
- **A muted channel notifies about nothing,** not even mentions. It still shows what is unread,
  and a bell with a line through it at the end of its row. A count of mentions takes that place
  while there is one.
- **Unmuting brings back** what was chosen before, such as "All messages" for one channel. While
  all are muted, each channel's menu offers "Unmute all text channels" in place of its own mute.
- It follows the person to their other devices. An older server knows no mutes, and the app then
  leaves these entries out.

### Channel settings

![The settings of a voice channel in one window](desktop-channel-settings.png)

Whoever manages a channel changes everything about it in one window: its name, what it is
for, its [look](#the-look-of-a-channel), its group and, for a voice channel, its sound. It
opens with "Settings" in the channel's menu, with the button at the top of the open
channel, and from "Channel permissions" in the server's settings.

- **Save** saves the name, topic, look and sound together, and is off until something
  changed. Only what this person changed is sent, so it does not undo what someone else
  changed meanwhile.
- **Moving to another group** asks its own question about who gains and loses access, and is
  done at once. What was typed in the window stays.
- **Who can see and use it** has a page of its own, "Channel permissions", because it has
  roles, people and exceptions. The button is there for whoever may change them. It waits
  until other changes are saved, so that none get lost.
- Whether it is a voice or a text channel cannot change.

### Closing groups

![Two closed groups, one with a mention and people in its calls](desktop-closed-groups.png)

A press on a heading closes the channels below it, and another one opens them. "Voice" and
"Text" work the same. Everyone can do this for themselves, without any permission.

- **Remembered** for each server and group, on [all of the person's
  devices](../security-model.md#settings-on-all-devices). Everything is open at first.
- **What stays** in a closed group: the channel on the screen, and the call that this person is in
  or joins, with everyone in it.
- **What is new** stands on the closed heading: it is bold when something is unread, and it has
  the number of mentions and of people in calls.
- **The arrow** points up while a group is open and down while it is closed, as at "Offline"
  in the list of people. An empty group has none.
- **Arranging** works as before. A channel dropped on a closed heading goes to the top of the group,
  which stays closed. Adding a spacer opens the group, so that it can be seen.
- **Screen readers** read a heading as a button that is expanded or collapsed, with what is new.

### Groups in groups

![Two groups, Discord and TeamSpeak, each with a channel and two groups in it](desktop-inner-groups.png)

A group can hold other groups, for example one for each place that people moved in from. They stand
below its channels, a little to the right. Nothing changes on a server until someone makes one.

- **One level deep.** More levels would leave no room for names in the list, above all on a phone.
- **Making one:** "Make a group in Discord" in the menu of the outer group. It follows the
  permissions of that group until someone changes that.
- **Moving one:** drag it by its heading to right below another heading or between the groups there.
  For an empty group, that is the middle of its heading. The line starts further right when the group
  would go inside. Below all groups is a place to make it the last one.
  "Move to a group" in its menu does the same without a mouse. Moving asks about permissions the way
  it does for a channel.
- **Closing** the outer group closes everything in it, and its heading counts all that is new
  there. The inner ones keep their own choice for when it opens again.
- **Deleting** a group keeps its channels. They go to the group around it, or out of every group.
  Nobody gains or loses access.
- An older server has no groups in groups, and the app then leaves these entries out.

### Spacers

![Lines and headings between the channels](desktop-spacers.png)

A spacer is a row between channels that nobody can open: a heading, a line or a gap.
Whoever may manage channels adds one with "Add a spacer below" in the menu of a channel, or
"Add a spacer" on a heading. It moves, and is renamed and deleted, like a channel.

- **A heading** says up to 40 characters, on the left, in the center or on the right. On
  the left it starts where the names of channels start, so that it does not look like a
  group. It is small and muted, because bold and bright names mean unread messages.
- **Who sees it** is written in the window: everyone on the server, or only people who can
  view the group itself. Dragging a heading to another group, or out of one, asks first and
  says who sees it there.
- **Voice or text:** in the list it can stand anywhere between the channels of a group.
- **Deleting** asks nothing, because "Undo" brings it back.
- **Two gaps or lines side by side** show as one, because the channels between them may be
  hidden from this person. Whoever may manage the channels sees both.
- **Screen readers** read a heading as a heading and pass over lines and gaps. For someone
  who may change them, they are there with the same actions as a channel.

### The look of a channel

![Channels with an emoji, and icons with a color](desktop-channel-looks.png)

Whoever manages a channel can give it an emoji and its icon a color, in the
[settings of the channel](#channel-settings).

- **An emoji** takes the place of the # of a text channel. On a voice channel it stands after
  the speaker, because that says that a click joins a call.
- **A color** is only on the icon. The name keeps its color, because a bright one means
  unread messages. The colors are those of roles, without yellow and coral, which stand for
  talking and warnings. The app makes one lighter or darker where it would be hard to see.
- **No bold names,** because bold means unread too.
- **Off for yourself:** "Show emoji and colors of channels", in the settings for the look.
- Screen readers say the name and kind of the channel, as before.

### Joining a voice channel

**Decided by the project owner, 2026-12-27:** a click on a voice channel joins it.

| A click, a tap or Enter on | Does | Tooltip and screen reader |
| --- | --- | --- |
| A voice channel | Joins the call and shows the channel | "Join Workshop" |
| Another one during a call | Moves there at once | "Move to Lounge" |
| The channel of the call, also while joining | Only shows it, so a double click is harmless | "Show Workshop" |
| A channel this person may not join | Shows it with the reason | "Show Workshop" |

- **Only looking:** a right click, a long press on a phone, or the menu key on the channel
  offers "Open without joining". Screen readers have it as an action of the channel. The
  hotkeys for the next and previous channel also join nothing, and neither does moving the
  focus or scrolling.
- **Muted and deafened** stay so after a move. Someone who was deafened is also muted after
  undeafening, until they unmute. Nothing opens a microphone that the person closed.
- **A share asks first,** and nothing else does: "Stop sharing and move to Lounge?", with
  "Move" and "Stay here". Enter stands for "Stay here", and a click beside the question
  does nothing, so that neither a double click nor a second Enter answers it.
- **If the server refuses,** the person stays in the call they are in and reads why. If the
  move fails after that call was left, the message offers "Go back to Workshop".
- The page of a channel keeps its "Join call" button for people who only look, or who left
  the call.

### Sounds for joining and leaving

**Asked for by the project owner, 2026-12-27:** one sound when the person joins a call,
another when someone else does, and a third when someone leaves, each with its own volume.
They are on Windows and Linux, under "Voice and sound" in the settings, with the same choices
as the sounds for muting.

- **Each can be off** by itself, with its volume all the way down. Only the sounds for muting
  and deafening have a lowest volume, because half of those would mislead.
- **Leaving is heard at once,** and so is coming back, however soon.
- **A lost connection is not leaving.** The media server says which it was. The person's own
  sound does not play again when their connection comes back. Someone else who loses theirs
  makes no sound if they are back within 15 seconds, and has left if they are not.
- **Several people at once** are one sound: after someone is heard joining, or after the
  person's own sound, nobody else is for 2 seconds. Leaving has 2 seconds of its own.
- **While deafened,** others come and go without a sound, because the person asked for
  silence.
- **They can have a speaker of their own,** as "Null9's own sounds" under "Voice and sound".
  "Streams and the soundboard" is the choice beside it, on Windows and Linux.
  So can the sound that a recording begins with and messages that are read out, because this
  is one choice for all of them. At first they play where the call does. If their speaker is
  unplugged during a call, they go back there within 2 seconds.

### How the built-in sounds sound

**Asked for by the project owner, 2026-12-29:** sounds of a higher quality for each event.

- **Four styles** play the same melodies: "Original", a gentle electric piano that the owner
  picked by ear as the default, "Mallet", "Bells" and "Retro".
- **Muting and deafening fall, the opposites rise,** in every style. Each note is damped when
  the next begins, so that the direction stays clear.
- **They are worked out in the app** (`app/lib/sounds/tones.dart`), so there are no recordings
  and no licences. Each ends in silence within a second, and those of one style are about
  equally loud.

### Join sounds that people choose

**Asked for by the project owner, 2026-12-29:** a sound of up to 10 seconds that everyone in
the voice channel hears when someone joins, and that person too. Each person chooses their own.

- **Choosing one** is under "Account" in the settings. The app takes a WAV file and plays it
  before asking "Use this sound?", because others will hear it.
- **It replaces** "You join" for the person, and "Someone joins" for the others.
- **One at a time.** Whoever joins while another one plays gets the usual sound, so that
  several people can't add up to a noise. It ends early when they leave.
- **Listeners decide.** "Voice and sound" has one volume for all of them. At the bottom the
  usual sounds play instead. While deafened, and for someone whose own volume is at zero,
  none plays. Null9 also makes a sound quieter if it is much louder than speech.
- **Moderators** who can mute members can turn someone's off, in the menu of that person, and
  allow it again. The person reads on their account page where it is off.
- If the sound has not loaded within 3 seconds, the usual one plays.
- Phones play these too, but have none of the other sounds.

![The question before a move ends a share](desktop-move-while-sharing.png)

## People list

![People who are online and offline, in a sidebar on the right](desktop-people.png)

**Asked for by the project owner, 2026-12-27:** the people of the server stand in a
sidebar on the right, which can be resized and closed, with names in the colour of
people's roles.

- It lists the people who can see the open channel, and says which channel that is. It
  changes with the channel, and when someone's access changes. The server decides who that
  is. Beside the lists of threads and search results, it has everyone on the server.
- When the app cannot find out who can see a channel, it says so and lists nobody.
- It stands across from the channel list, so it is on the left for someone who moved
  that list to the right.
- The People button at the top opens and closes it, and shows which it is.
- It is 180 to 400 wide. Drag its edge, or move the edge with the arrow keys.
  Double-click the edge for the usual 240.
- The messages keep at least 400. In a narrow window, beside a thread that leaves no
  room, and on Android, the People button opens the same list in a window. That does not
  change what the person chose for when there is room.
- Each person takes one line: the name, then the role. The username shows when the mouse is
  over it, and screen readers say it. If it is not the same as the name, it always stands
  beside it, because someone can take another person's name but not their username.
- Whoever is online stands under their highest role, in the order of the roles, with the number
  of people beside its name. Those without a role stand last, under "Others online", or under
  "Online" when nobody has a role. A role that is [hidden in the people
  list](permission-screens.md) makes no group, and the list does not name it. The project owner
  asked for this on 2026-12-30.
- "Offline" can be folded. Only the pictures of people who are offline are dimmed, so
  that every name stays easy to read.
- The app remembers the width, whether it is open and what is folded on the device.

A name has the colour of the person's highest role that has one: here, beside messages,
under voice channels and in the call. The role's name stands above or beside the
person's name here, so that the colour is not the only sign, unless the role is hidden here. The app changes the shade where it would
be hard to read, and the look settings can turn the colours off. Screens about verifying
people show no role colours, and warnings keep their icon and words.

A right click on a person, or a long press on a phone, opens the same menu about them as in
a call.

### Pokes

**Asked for by the project owner, 2026-12-29:** "Add the ability to poke people. When poked a
user will get a popup and Null9 will flash on the taskbar."

- "Poke" is in the menu about a person and in their profile, while they are online and the role
  allows it. It asks for a few words first, which can be left empty. Enter sends it.
- The window that opens for the other person says who it was, when, and what they wrote. A click
  beside it does not close it, because it can open while someone is clicking.
- There is one window for all pokes. More from the same person count up in it, with the last
  five messages.
- While another app is in front, Null9 flashes on the taskbar until it is opened, and the
  system shows a notification. That also reaches someone who hid the window in the tray. On
  Linux the desktop decides how the flashing looks. Wayland has none, so only the notification
  comes.
- During do not disturb, the window waits in Null9 and nothing flashes.
- "Let people poke you" is in the settings, under Notifications. "Block pokes and whispers" in
  the window stops one person, who is not told. The menu about them undoes it.

## Text channel

![Desktop window with channels, chat and an open thread](desktop-chat.png)

| Shows | Needs |
| --- | --- |
| Name and topic | Both, with live changes |
| Messages | Pages of history, live new messages, edits and deletions |
| Bold, italic, lists, quotes, links and code | Message text stored as typed. The app does the formatting |
| Names to choose from after an `@` | Everyone who can see the channel, with display names and usernames |
| Files | Upload and download with permission checks and a size limit |
| Reply count under a message | Number of replies, last person and time |
| Pull request details | Developer integrations, planned for roadmap step 6 |
| Sending and failed messages | A sender-made id, so that a retry never posts twice |

Typing `@` opens the list of names above the box, in threads and while editing too. The
arrow keys move in it, Enter or Tab takes the marked name, and Escape closes it. A name
written by hand counts as well, with or without capitals. If two people have the same
display name, only their usernames work.

Message text comes from other people, so the app does not trust it:

- Nothing in a message loads by itself. Images and HTML stay as text.
- Only `http` and `https` links open, in the browser, and only when someone clicks them.
- A link whose text is not its address shows the real site beside it. Clicking it shows
  the full address and asks first.
- An address that could be misread stays plain text. That covers a name before an `@`,
  and letters from other alphabets that copy a known name.
- A message built to be slow to draw is shown without formatting.

## Thread

![Android thread with the call bar below it](android-thread.png)

Opens beside the chat on desktop and as its own screen on Android.

| Shows | Needs |
| --- | --- |
| First message and replies | Replies tied to one message, in pages, with live updates |
| All threads someone is in | A list of followed threads with unread state |

## Call

![Android call with a large hold-to-talk button](android-call.png)

The controls sit under the channel list on desktop. On Android a bar stays on
other screens, and the full call screen has a large hold-to-talk button.

| Shows | Needs |
| --- | --- |
| People in the call | The encryption group on the device, not the server's list. Anyone able to decrypt the call appears, even if the server says they are not there |
| Talking, muted, deafened | Live state for everyone in the call |
| Ping, and more about the connection | Measured by the app |
| Volume for each person | Kept on the device |
| "Encrypted" | Every check in [call keys](../call-keys.md) passing, never a fixed label |
| Call code, opened from the window behind "Encrypted" | All six groups of five digits |
| "Tess joined", "Tess is back" or "Tess joined on a new device" | Changes to the encryption group, and the device keys seen in this call |
| Join, move and leave | A call access token, and a clear reason when refused |

![Desktop call with the call code open and a message about a new device](desktop-call-privacy.png)

- The call code vouches only for people who have compared it. The text beside it says
  so, and says that comparing outside Null9 is safer than reading it aloud.
- Everything about encryption is checked in the background. [Screens for encryption and
  verifying people](verify-screens.md) has the status, the errors, and the optional
  comparison of codes.
- "Encrypted" never stands for "code compared", because an impostor's call is encrypted
  too. Pictures from before this change may still show "Code compared" beside "Encrypted".
- Every device in the call has its own row, here and in the list of people. Two devices
  are never merged, even when both carry the same name. When someone has two, the window
  tells the user to ask that person whether both are theirs.
- People tick each device whose code matched. The app never ticks anything by itself.
- A tick belongs to the code on screen when it was made. If the code changes while the
  window is open, the new code shows at once and a tap made on the old one is ignored. If
  a device joined, the ticks clear and the window says "Someone joined, so the code
  changed. Compare it again."
- When any other device joins, even one seen earlier in the call, or a new group starts,
  every tick clears. Someone leaving and the hourly key change alter the code but keep the
  ticks.
- The same device key returning is announced as "back". A different key is announced as a
  new device.
- On Windows and Linux, "Microphone" on the page of the call also has the switch "Night voice", below the
  microphones, for who tries what comes after 0.5.0. While it is on, the call panel says "Night voice is on" with
  "Turn off", or "Night voice did not start"
  or "Night voice stopped" with "Try again". Its rules are in
  [voice-settings.md](../voice-settings.md#night-voice).

### The buttons of a call for one thumb

On an Android phone, "Look" in the settings has "Arrange the app" with three choices: "As usual",
"Left thumb" and "Right thumb". It is "As usual" at first, and is kept on this phone only. Until the
release after 0.5.0, it needs the switch "Try what comes after 0.5.0".

- From the corner at the chosen side: mute, deafen, "More", a gap, leave. Each button is 64 by 56,
  and 64 by 48 above the keyboard. The gap keeps a thumb from leaving by accident.
- The row keeps its width on a large phone, so that nothing moves out of reach.
- With large text there are two rows: mute and deafen in the lower one, "More" and leave above.
  With more space in large text too, they are one row of icons above the keyboard.
- "More" opens from the same side. What opens over the page of a call ends above the buttons, so
  mute, deafen and leave stay in view.
- Buttons never move by themselves. News, such as a stream to watch, goes above them.
- A screen reader and the Tab key meet the buttons in the same order as "As usual", for both thumbs.
- Tablets, a phone held sideways or too low for the buttons, and the other interfaces keep the usual
  buttons. The setting then says so.

New signs and offers in a call go above the buttons, in `news` or `fixed` of `OneHandPanel`
(`app/lib/screens/one_hand.dart`), and never between them.

### Sharing the screen of a phone

Only behind "Try what is coming in 0.5.0", until 0.4.0 is out.

- "Share your screen" stands on the page of the call. The window after it warns that
  notifications can show in the picture, and asks to keep passwords and the bank closed.
  The person can choose the size of the picture there.
- "Go on" opens Android's own question, every time. From Android 15 on, and on
  some phones with Android 14, the person picks one app or the whole screen there. Refusing it
  is not an error, so the app says nothing.
- In a call, a notification says "Not sharing yet" during that question. Android shows it
  because Null9 already holds the microphone, so that the person is still heard beside the
  app that they choose.
- While the share runs, a notification says so, with "Stop sharing". The page of the call has
  the same button.
- The picture turns with the phone. The size that the person chose counts for the short side,
  so upright and sideways are equally sharp.
- The share ends when the person or Android ends it, when the call ends, when the person
  loses the permission, and when the screen turns off. The app says why, unless the person
  ended it.

## Watching a shared screen

![Desktop window with a shared screen in the centre](desktop-screen-share.png)

The voice channel fills the window: the shared screen in the centre and people below. A
text channel can stay open beside it, and people choose which one.

| Shows | Needs |
| --- | --- |
| Several shares at once | Each share's owner, and a choice of which to receive |
| Resolution and frame rate | Read from the video being received |
| Sound from the shared screen | A separate audio track with its own volume |
| Pop out and full screen | App only |

### In a window of its own, and in full screen

- On Windows and Linux, two buttons above the picture open the stream in a window of its own
  or in full screen. A double click on the picture also opens full screen.
- The app then says where the stream is, and "Show it here" brings it back. Closing the
  window does too. A stream is drawn in only one place at a time.
- A window stays while the person reads other channels or minimizes the app. Each stream can
  have one, so several can stand side by side on any monitor.
- In the window, F, F11 or a double click changes full screen, and Escape leaves it. A
  stream that was opened in full screen goes back to the app then.
- The name and the button lie over the picture. They go away after 3 seconds and come back
  when the mouse moves or a key moves to the button. With a screen reader they stay.
- Without a picture, the window says why: "Reconnecting", or that encryption is being
  checked. When the stream ends it says so, and closes after 10 seconds. When the person
  leaves the call, it closes at once.
- Messages in the app stay unread while someone uses such a window.
- The window of a [stream](../streams.md) has its chat and viewers beside the picture. A
  button hides them. They start hidden in full screen, and a window under 700 pixels wide has
  no room for them. The chat is the same one as in the app, whatever the app itself shows.
  In the chat an F is only a letter, and a press on the picture gives it the keys back.
- The window is another view of the same app. It shows the picture that the call has already
  decrypted, joins nothing and gets no key.
- Phones have full screen only.

### Streams without voice

[Streams](../streams.md) has the pictures and the rules. What the screens do:

- "Streams" stands above "Threads" in the list of channels, and says how many are live. An
  older server has no streams, and then the entry is not there.
- The page lists the streams that run, then those that ended. A stream of a channel that the
  person may see but not join has its chat and no "Watch".
- Starting one asks for a title, the voice channel, and what to share. It says who will see
  the title and the chat, and that the microphone stays off.
- The picture has the chat beside it, and the viewers behind a tab there. On a phone the
  chat is below the picture. The keyboard takes the place of the picture if it must.
- While this device streams, a panel above the call bar says so on every screen, with
  "Stop streaming". Its chat stays beside the channel that the person reads.
- "Encrypted" stands with the picture only. Above the chat it says that the server can read
  the chat and the title.

### The details of the voice connection

![The ping of a call and what is behind it](desktop-voice-details.png)

The call panel shows the ping, beside "Encrypted" and no longer beside the name as in the
picture, so that the name has room next to "More". The ping opens a panel with packet loss,
jitter and data in both directions, how long sound is held back, and the codec. On a phone it
is on the page of the call, because the panel has no room for it.

- It opens and closes like the details of a stream, below.
- The first sentence says what is wrong, or that the connection looks fine. The ping then
  turns into a warning sign in another color: from 2% packet loss, a ping of 250 ms or a
  jitter of 40 ms.
- The numbers are about the last 10 seconds. They need a second of sound, so a direction in
  which nobody talks has none.
- Packet loss includes what was sent again in time, because voices come later when that
  happens. The media library does not count that for received sound. The app then goes by
  how often it asked for something again, which says too little when many packets in a row
  get lost.
- What others say can also get lost on their own way to the server. This device can't tell
  that apart, and the sentence says so.
- The app measures on this device. The panel shows no network addresses.
- The owner and administrators of the server get the ping and packet loss too, as the last line
  of the panel says.

### Finding out why it sounds bad

The panel always ends with "Find out why it sounds bad", also without a warning. Without a call
the button is in Settings, "Voice and sound", and in the command line it is `/check`. The person
says a sentence, hears it come back from the server, and says whether they heard it. The window
then has one sentence with what is wrong, what to do and a button that leads there.

- **It never changes a setting by itself,** and nothing starts before "Start".
- **The others don't hear the person until the result shows.** The call panel says "Muted
  during the check". Its buttons can still be pressed beside the window on a computer, and
  "Unmute" ends the check.
- A press beside the window doesn't close it. "Stop", the cross and Escape end the check at once.
- On a phone it is a page, with the call panel below it.
- "Copy the result" copies text without names, addresses or the names of devices.
- It can't tell on Android that a voice is distorted.

Its drawings and all its sentences are in [screens for bad sound](third-calls-and-streams-screens.md#find-out-why-it-sounds-bad).
Its rules are in [security-model.md](../security-model.md#hearing-oneself-back), and its limits in
[voice-settings.md](../voice-settings.md#when-a-check-calls-a-voice-too-quiet).

### The connections of others

**Asked for by the project owner, 2026-12-30:** administrators see the ping and packet loss of
other people. Only the owner of the server and people with the administrator permission do.

- In a call, a line below each person's name has their ping and the larger one of their two
  losses. It turns into a warning with another icon and color at the same limits as one's own.
- The list of channels has only the warning icon, because there is no room for more. Its
  numbers are in the hint of the icon.
- The menu behind a right click or a long press on someone, in both places, has the ping and the
  loss in each direction. This works without joining the call.
- The ping is rounded to 10 ms and the loss to whole percents, so that they say little about
  where someone is.
- The numbers come from each person's own app, about every 5 seconds. Someone whose app is too
  old has none, and the menu says so.
- A bad ping or loss is about the way between that person and the server.

### The details of a stream

![The connection of a stream and who watches it](desktop-stream-details.png)

An icon beside the buttons for the window and the full screen opens a panel. It says how the
stream does on its way between this device and the media server, and who watches. It is also
in the window, in full screen, and in the call panel of the person who shares.

- The panel opens while the mouse is on the icon or the keyboard is there. A press keeps it
  open, which is also the way on a phone. For one's own share or stream it opens above the icon, and on a phone
  above the whole call panel, so that it never covers "Encrypted", "Stop" or the buttons of the call. Tab goes on into the panel if something in it can be
  used. Escape or a press somewhere else closes it.
- The first sentence says what to look at if the stream stutters: lost packets, a connection
  or device that is too slow, or a long delay. Otherwise it says that this end looks fine.
- The numbers are about the last 4 seconds. The app measures only while the panel is
  open, for the line in one's own panel while the app is in sight, and for [how a stream went](../streams.md#how-a-stream-went) while someone watches one's own.
- It measures on this device and tells nobody. The panel shows no network addresses, and
  nothing about the connections of other people.
- A viewer sees what each side works with: "Mako encodes with" and "You decode with". The
  app of the viewer tells the first from the codec, so nothing more is sent. VP8 means the
  processor. H.264 means a graphics card or OBS, and the codec can't tell those apart.
- The person who shares or streams sees without opening anything how much goes out: "Sending 4.8
  of up to 28.0 Mbps" stands below the encoder in the panel of their share or stream. The second number is the
  most that a graphics card may send now. It falls when the connection is slow, and a still picture needs far less. With
  OBS or the processor as the encoder, only the first number is there. With [two sizes](../watch-keys.md#two-sizes), both numbers are for both together. In a
  low window and on a phone with large text, the line is left out and the details have it.
- Under Wayland and with the encoder of a graphics card, a program of its own sends the picture and
  [tells the app these numbers](../call-keys.md#how-the-app-and-the-share-part-talk).
- A viewer can't see the losses between the person who shares and the server. So the panel
  sends them to that person when their own end looks fine.

### Choosing what to share

![Choosing a screen or window, its resolution and its frame rate](desktop-choose-share.png)

The project owner wants any resolution and frame rate to be possible, with hardware
acceleration to keep shares smooth. The numbers in the mockup are examples, not
targets.

| Shows | Needs |
| --- | --- |
| Resolution and frames per second, listed or typed in | What the source, the video encoder and the server's own limit allow |
| Whether the graphics card does the work | The encoder really in use, not the one asked for |
| Upload needed, and whether there is enough | An estimate for the choice made, and the measured connection |

- Opening this window starts a check of the graphics card, video encoder, screens and
  upload speed. By the time someone has picked a source, the best-looking settings that
  should stay stable are filled in. They change with the source, and people can still
  change them.
- Nobody waits for the check. Until it finishes, the window offers safe settings. A
  setting someone chose by hand is never replaced. "Check again" repeats the check.
- The check runs at no other time. Results stay on the device and are never logged or
  sent anywhere. The upload test goes only to the person's own Null9 server.
- The server accepts an upload test only from someone signed in, with a limit on its size
  and on how often it runs.
- The call comes first: the upload test is short, and stops if the sound suffers.
- Resolution and frames per second are lists. Both begin with "Recommended", which follows
  the check. Sizes are listed for 16:9 and 21:9, and "Other…" takes any height or frame rate.
- The window starts with what the person used last: sharp text or smooth motion, resolution,
  frames per second, sound and encoder. It is one set for shares and streams, kept on the
  device when a share starts. "Recommended" is kept as that, so it still follows the check.
  The screen or window is never kept: it is picked each time, so nothing is shared by habit.
  What a server does not allow shows as "Recommended" there, and is back on the next server.
- A picture fits into the size that someone picked and keeps its shape. An ultrawide screen
  shared at 1920 × 1080 goes out with 1920 columns and fewer lines, without black bars. A
  picture is never made larger. When a window changes its shape during a share that the share
  part sends, only the height is sure to stay within the picked size.
- A choice that the computer, connection or server cannot manage is still listed, with
  the reason beside it. For now that is only what the server does not allow.
- Without hardware encoding, the app says so and suggests a lower setting.
- "Sharp text" and "Smooth motion" decide what gives way first when the connection gets
  worse: frame rate or detail.
- Mute, deafen and leave stay usable while this is open.
- On Linux with Wayland, the system shows its own window for choosing a screen. The
  app then asks only about quality and sound.

## Finding the settings

**Asked for by the project owner, 2026-12-27:** the settings of the app are easy to find,
not behind a menu.

- They open with one click on "Settings" at the right end of the top bar, beside the
  person's own picture. The button shows when they are open, and a second click closes them.
- The word stands beside the gear, because a server has a gear of its own. On Android and
  with large text there is only the gear.
- The page and the button's tooltip say "Null9 settings". A server's settings carry the
  server's name.
- The menu behind the person's picture keeps the account's name and "Sign out".
- "Account" also holds the second step at sign-in. It is off until the person turns it on.

![Desktop window with a QR code and a key for an authenticator app](desktop-two-factor-add.png)

### Security keys

![Settings with two security keys, and the way to add another](desktop-security-keys.png)

- The same place in "Account" lists the security keys of the account, with the day each was
  added and last used. Adding one takes the password, a name and a touch.
- **Windows shows its own window** for the touch and the PIN. On Linux and Android, Null9
  says what to do and asks for the PIN when a key has one. Android also takes a key that is
  held against the phone.
- **At sign-in,** Null9 asks for the key right away if it is the only second step. Otherwise
  the person chooses between the key and a code.
- **Lockout:** with one key, the page suggests a second one. With an authenticator app beside
  the keys, it offers to remove the app and says why: a code can be tricked out of someone.
  Nothing is removed unless the person asks.
- Where the device can't use keys, a code still works, and the page says what is missing.

![Android sign-in waiting for a security key](android-security-key-sign-in.png)

### Smart cards

![Window with two certificates of a smart card to choose from](desktop-smart-card-choose.png)

- Certificates on smart cards are in the same list, with an icon of their own, and follow the
  same rules as security keys. Someone can have both, and then chooses which one to use.
- **Adding one** takes the password, a name for the card and its PIN. If the card has several
  certificates, the person chooses one by the name on it and who gave it out.
- **Every use takes the PIN.** Windows asks for it in its own window. Android asks before the
  YubiKey is held against the phone, so that it takes only one try.
- **What went wrong** is said in words: no card, another card, a wrong PIN with how many tries
  are left, or a card that is locked.

## Streamer mode

**Asked for by the project owner, 2026-12-30:** a streamer mode while streaming.

![Desktop window with the page about streamer mode](desktop-streamer-mode.png)

- It turns on when the person starts to stream or share, and off when that ends. "Always" is
  for streaming with another program, which Null9 does not notice. "Never" turns it off.
- **A sign in the top bar,** a crossed-out eye, shows that it is on and opens the page.
- What is hidden says so in its place, so that nobody looks for a fault. Buttons to copy still
  work. Invites and codes have "Show anyway", and are hidden again for the next stream.
- Notifications of messages are held back. The messages stay unread, and do not pop up later.
- Pokes are held back too, also on the taskbar. The window about them opens once streamer mode
  is off, and one that was open closes until then.
- Hiding and holding back each have a switch. Both are on at first.
- Other interfaces follow it too. Warnings always stay in sight.
- [What it hides and what it can't](../security-model.md#streamer-mode) is in the security model.

![Window with an invite that is hidden](desktop-streamer-invite.png)

## Look settings

![Settings with ready-made themes, colours, layout and a live preview](desktop-look-settings.png)

People start from a ready-made theme and change it with a live preview. The
[light theme](desktop-chat-light.png) is one of them.

| Shows | Needs |
| --- | --- |
| Colours for the list, background, text and talking | Four chosen colours. The app works out the rest |
| A drawing behind the messages, and its colour | App only. "None" turns it off |
| A picture of someone's own in its place | App only. Shared as a part of the theme file |
| Side of the channel list, spacing, corners, text size | App only |
| Whether names have the colour of a role | App only, and not part of a theme |
| A warning when text would be hard to read | App only |
| Save, share as a file, import | A small, versioned theme file |

- A theme file holds only named values, such as colours and sizes. It never holds
  code, styles or web addresses, and the app refuses anything it does not know. A
  theme from a stranger must not be able to run anything or contact anyone.
- A theme file is at most 64 KB, or 1 MB with a picture in it. Every number has a fixed
  range, and a value outside it is refused.
- Fonts come only from a built-in list. A theme's name has a length limit and is
  shown as plain text.
- Mute, deafen, leave, the call sign and security warnings always show, with a
  minimum contrast that no theme can lower. That holds over a picture too: "Encrypted",
  "Checking encryption", "Reconnecting", mutes by a moderator, warnings and errors keep it on
  a white and on a black dot, and so on everything between.
- A backdrop is one of ten drawings that ship with the app, or a picture that someone picked.
  A theme names a drawing and gives it a colour.
- A backdrop stands still, so it costs nothing while a game runs. The app picks how strong it
  is, so that text on it keeps at least the contrast it needs. It is left out when the
  system asks for more contrast.
- A picture has the background colour over it, so it shows at most 60% and less where text
  needs it. The app picks that amount. A theme can not ask for more.
- Themes live on the device at first. Having them follow someone between devices
  would need a small settings store on the Null9 server.

### Easier reading

More space in text, in three steps, and the font OpenDyslexic. It is the first part of
the page "Look" ([drawings](easier-reading-screens.md)), and behind the switch for what comes after 0.5.0.

- It is the person's own and not a part of a theme. No theme, theme file, server or time of day
  changes it, and a shared theme does not carry it. The small picture of a shared theme shows
  the theme without it.
- "Messages only" is chosen at first. That is what people wrote, in every interface, and the field
  for a new message. "The whole app" is everything, also the lettering of other interfaces.
- The widest step puts 0.12 times the size of the letters between them and 0.16 times between
  words. Messages always have lines of 1.5 times the size. The whole app gets 1.4 to 1.5.
- With the widest step in the whole app, the list of channels is 320 pixels wide. Words that no
  longer fit beside each other in a choice go below each other.
- With "the whole app", letters larger than those of messages, such as headings, get the same
  space as messages and so a smaller share of their size. Flutter takes one number for all sizes.
- Code keeps its own font and the space between its letters, so that columns line up.
- Mute, deafen, leave and the call sign stay whole and in view with all of it, on a phone too.
- What no longer fits in the panel of the call scrolls, and its buttons do not. Another interface
  that would have too little room gives way to the normal view, and a line above says so.
- The app promises no effect of the font.

### Pictures of your own

![A channel with a picture of hills behind the messages, and a theme with the same picture](desktop-own-picture.png)

"Use your own picture" takes a PNG, JPEG, WebP or GIF file. The app draws it again in at most
1600 by 1600 pixels, which leaves out the place, time and camera, and the movement of a GIF.

The picture is inside the theme file, never an address. As that file can come from a stranger:

- A theme holds one still picture, of one narrow kind of PNG: 1 to 1600 pixels on each side,
  8 bits for red, green and blue, no opacity, not interlaced, and no other parts. The app
  refuses the whole theme for anything else.
- The app counts what it unpacks and stops at the size that the picture says it has.
- The app unpacks it with its own Dart code, away from the thread that draws the screen. No
  picture decoder of the system or of Flutter gets to see the file.
- It is kept on the device only once someone uses the theme, under a name that the app works
  out from what is in the picture.
- A theme without a picture still has to fit in 64 KB.

### Themes in the chat

![Two themes in a channel, each with a preview and a button to use it](desktop-theme-card.png)

"Post in a channel" sends the theme as it is now, with a message if someone wants to add one.
It lists the text channels of the open server where they may send files.

- The chat shows a theme as a small preview, drawn with the parts of the look settings.
- Nothing changes until someone presses "Use this theme". That puts it among their own
  themes, under another name if theirs has the same one. "Undo" takes both back.
- "In use" stands on the button of the theme that someone has now.
- With "Load pictures by themselves" off, a theme waits for "Show" too.
- A file that is not a theme inside shows as any other file, and says so.

### The themes of a server

![Three themes on a server, with who shared them and a button to use each](desktop-server-themes.png)

"Themes on" and the server's name, at the top of the look settings, opens the list for the
server on screen.

- The newest come first, six at a time. Each one is a file of up to 1 MB to load. Previews
  keep only a small copy of the picture, because a full one takes 10 MB of memory.
- "Share" adds the theme that someone uses now. It is there only for people who may send
  messages and files on the whole server.
- Whoever shared a theme can take it out, and so can people who may delete the messages of
  others. The app asks first. People who use it already keep it.
- Themes wait for "Show" when "Load pictures by themselves" is off.
- One that the app can not use keeps its name in the list, with the reason.
- A server that is too old for the list says so.

### Ready-made themes

![The ten ready-made themes with a backdrop, taken from the app](desktop-themes.png)

Ten ready-made themes have a backdrop: Neon grid, Code rain, Deep space, Night city,
Northern lights, Dragon forge, Deep sea, Cherry blossom, Field map and Arctic day. The plain
ones stay, and Null9 dark is still what everyone starts with.

![Nostalgia, a green theme with raised edges, taken from the app](desktop-nostalgia.png)

Nostalgia looks like the green game launchers of the early 2000s. It uses the "Raised"
corners, which are square and give buttons a light and a dark edge, as if they stand out.
Anyone can choose those corners for a theme of their own. The app does not use another
product's name or logo for it.

## Title bar

![Twelve title bars: three themes in the normal view, and one for each interface](desktop-title-bars.png)

On Windows and Linux, the app draws the title bar of its window itself: in the colours of the
theme, or in the look of the chosen interface. It has the app's name at the left, and the usual
buttons to minimize, maximize and close at the right, in their usual shapes.

- It works as in any other window: drag it to move or snap the window, press it twice to
  maximize, and right click it for the window's menu, if the desktop has one. The edges resize the window. "Minimize to
  tray" and "Close to tray" count for its buttons too.
- On Windows, the system still treats it as the title bar. So it does the moving and snapping,
  and Windows 11 offers its layouts at the button to maximize. On Linux, the app hands the mouse
  to the desktop when someone grabs the title bar or an edge.
- "Use the system's title bar" in the settings, under Window, brings the other one back. That
  choice stays on the device.
- The edge bar has none. A stream in its own window keeps the title bar of the system.
- Under Linux the window has a thin line around it, but no shadow. Some desktops, such as those
  that tile all windows, may show their own title bar as well.

An interface can draw on it with `trim` in its `AppInterface`. Only quiet things belong there,
and nothing behind the name or the buttons that makes them hard to see.

## Other interfaces

An interface is another way to lay out the whole app. The normal view, which the rest of this
page describes, stays the default. People choose one under Look in the settings, from cards with
a small picture and one line each. The choice is kept on the device and is not part of a theme.
Android offers those that have a [version for phones](#interfaces-on-a-phone).

These rules hold for every interface, and the app keeps the first five itself:

- "Normal view" stands above every interface, so the way back never depends on one.
- Every notice and warning shows above it, such as a failed encryption check or a recording.
- Settings, and pages that an interface does not draw itself, open in the layout of the normal
  view, with a way back above them.
- Those pages, and every menu and window, wear the look of the interface: its colours, its
  letters for headings and buttons, and its backdrop. They keep the text size, the spacing and
  the side of the list that the person chose. The command line and the edge bar use the
  person's theme, so their pages do too.
- The theme editor shows the person's own theme all the same, because that is what it changes.
  It says so while an interface has colours of its own.
- If an interface can't be drawn, or the window is too small for it, the normal view takes its
  place and says why.
- Changing the interface never touches the call. It joins nothing and opens no microphone.
- Mute, deafen and leave are one action away in every state of it. Someone who talks has a
  shape or a word as a sign, not only a colour.
- It draws only what the app already has, and calls the same actions as the normal view.

![The same settings page with nine interfaces chosen, each in its own look](desktop-interface-pages.png)

To add one, write an `AppInterface` in `app/lib/interfaces/` and add it to the list in
`app_interface.dart`. `InterfaceHost` is what it gets to work with. The tests in
`app/test/interfaces/every_interface_test.dart` then run for it too. If it has colours of its
own, give it `pages`, a `PageLook` for the pages that the app draws. The tests in
`page_look_test.dart` check that their text is easy to read.

One of them is for a TV and a gamepad: the
[big screen mode](big-screen-and-control-pad.md#big-screen-mode). It differs from the others. It
draws every message and warning itself, in a large form, and `BigShell` keeps the panel of the call
beside every window. A new message goes into `_noticeList` of the main screen, and with it into
`app/test/big_screen/big_notices_test.dart`, which checks that it can be read and closed with four
directions, "select" and "back".

An interface that is a picture of something, such as the old radio, has fixed colours of its
own and does not follow the theme. They still go through a `Palette`, which keeps text easy to
read. Its fonts are read only once it is chosen (`app/lib/interfaces/scene_fonts.dart`). What
moves in a drawn scene does so through `SceneMotion`, or step by step through `SceneBeat`. Both
rest while Null9 is not in front and for people who want less motion.

### Interfaces on a phone

![The old radio on a phone, during a call](android-radio.png)

On Android, an interface takes the place of the list of channels.

- A text channel opens over it as the usual page, in colours that go with the interface. "Back"
  leads back to it. So do the other pages, which wear its look as on a computer. The command line
  shows the channel itself, because its line belongs to both.
- The usual panel about the call stays at the bottom, in the interface's colours, with the
  encryption and the buttons to mute, deafen and leave. The app draws it below the interface, not
  as a part of it, so nothing in an interface can hide it. The warnings stand above.
- While the keyboard is open, that panel is one line, in the normal view too. It keeps the
  encryption, mute, deafen and leave, and whatever is wrong or being recorded.
- On a phone held sideways or in split screen, the panel is one long line, or two where that has
  no room, in the normal view too. It still has every sign, "More" and a stream being watched.
- After joining, the interface stays on screen. If the person holds a button to talk, the page of
  the call opens, because the button is there.
- The interface scrolls when a phone is small or held sideways. A tablet gets this version too,
  because the keyboard on its screen would leave too little height for the other one.
- A narrow window on a computer still gets the normal view.
- In the normal view of a phone held sideways, the signs of the call beside the open channel scroll,
  and the buttons to mute, deafen and leave stay in view.

To offer one on Android, give the `AppInterface` a `PhoneInterface`. `PhoneInterface.strip` is
for one that stands beside the pages of the normal view. The tests in
`app/test/interfaces/phone_interface_test.dart` then run for it too.

### Command line

![Channels, messages and the call as lines of text, with a list of commands](desktop-command-line.png)

One line at the bottom does everything. What starts with `/` is a command, and everything else
is a message to the open channel. A list shows what can be done and changes with each letter.
Enter does the marked line, Tab completes it, the arrow keys move and Escape empties the line.

- A command is never sent as a message, also when there is none like it. To send a message that
  starts with `/`, begin with a space.
- `/mute` never unmutes. The other direction is `/unmute`, so nobody opens their microphone by
  typing the same command twice.
- Each channel keeps what was begun there, in the normal view too.
- Joining a call leaves the text channel open. The call has a column of its own, with a bar for
  how loud each person is. The bars of someone who talks stand taller, and "talking" is beside
  their name. In a narrow window the call stands below the channels.
- Everything can also be done with a press, on the same channels, menus and call buttons as in
  the normal view.
- It uses the colours of the person's theme.
- On a phone the list of channels or the open one stands above the line, and "Back" goes from one
  to the other. The keyboard stays closed until someone wants to write, and a "/" beside the line
  opens the commands. Beside the list, the line takes commands only, so that no message goes to
  a channel that is not on screen.

![The command line on a phone, with a channel open](android-command-line.png)

### Edge bar

![The bar with who is in the call and the call buttons, the bar folded, and the chat opened beside it](desktop-edge-bar.png)

The window becomes a narrow bar at the left or right edge of the monitor, above other windows,
so that a game or a document keeps the rest of the screen. Folded, it is half as wide and
shows only those who talk or want to be noticed.

- Mute, deafen, leave and "Normal view" stay on the bar, folded too. So do the
  encryption sign and the sign of a recording.
- Pressing the channel's name, a person, the encryption sign or the messages opens that beside
  the bar. The bar itself never moves or scrolls away.
- Notices open by themselves beside the bar and are only as high as they need, so that the game
  shows below them and gets the mouse there. Closing one leaves a warning button on the bar.
- The bar says in words whether others hear this person, as the call does elsewhere. Someone
  muted by a moderator sees that in red, with a button that can't be pressed. Folded, there are
  only the signs, with the words on hover.
- Pressing a person shows the same words about them as the page of the call. Whoever records or
  has a warning has a sign on the bar, folded too, and gets a place first if not everyone fits.
  Then come those who talk. The rest are "+3", in red if one of them has a warning too.
- The bar names who records for as long as they do. On a screen less than 720 high its buttons
  are icons, so that this and a problem with the encryption have room for their words.
- A press on the bar leaves the keyboard with the game. Only a panel that the person opened
  takes it, to write in. On Linux the bar therefore can't be reached with the keyboard while no
  panel is open. It takes a mouse to open one or to go back to the normal view.
- "Normal view" puts the window back where it was. The app also remembers that place,
  not the one of the bar. To move the bar to another monitor, move the normal window there first.
- No app can stand above a game in exclusive full screen on Windows, or above any full-screen
  window on most Linux desktops. A game in a borderless window works on Windows. Wayland lets
  no app choose the place of its window. There the normal view stays and says so.

On a phone the edge bar is a strip at the right of every page, inside the app. It does not float
over other apps, because that takes a permission to draw over everything.

![A channel on a phone, with the strip of the edge bar during a call](android-edge-bar.png)

- In a call it has the people, the count of new messages, and the buttons to mute, deafen and
  leave. A press on someone opens the usual menu. "+2" opens the page of the call. Whoever
  records or has a warning always gets a place before the others.
- The panel about the call stays at the bottom without those buttons, so the encryption and every
  other sign are in words. The app draws it and the warnings, not the strip.
- Out of a call it has the voice channels with people in them. A press opens the usual page and
  joins nothing.
- Where there is little height, such as beside the keyboard, the ways to other pages go first,
  then the faces, and never the buttons.

### Old radio

![A red radio with four people as tubes on top, rooms on a dial, and the chat on a sheet of paper](desktop-radio.png)

- Rooms are stations on the dial. Drag the needle, click a room, or use the arrow keys to look
  into one. That never joins a call. Only the "Join" key does, and it says first who records.
- Each person in the room at the needle is a tube on top. It glows brighter while they talk,
  with a sign of sound waves beside it. Mutes, recordings and warnings have the same signs as in
  the list of channels. A click opens the usual menu about them.
- When there are more people than places, whoever records or has a warning always gets one, then
  whoever talks. "and 20 more" opens the usual page of the call.
- The usual panel about the call stands on the loudspeaker, with the encryption, and the keys
  below the dial are the usual four buttons.
- Text channels are the keys below the paper. When there are many, unread ones get a key first,
  and "All channels" lists the rest.
- On a phone, the dial, the room at the needle and a key for each text channel stand one below the
  other. The paper is the page that a key opens.
- Nothing in it moves by itself.

### Dive

![Layers of water with fish and a yellow submarine, bottles on the surface, and an open letter](desktop-dive.png)

- Each voice channel is a layer of water, deeper and deeper. This person is the submarine, and
  everyone else a fish. The account decides which fish, so it is the same for everybody.
- Only "Dive in" joins a call. The water and the fish never do, so that a stray click opens no
  microphone. Above the button stands who records.
- Whoever talks has a sign of sound waves. Mutes, recordings and warnings have the usual signs,
  and a click on a fish opens the usual menu. In a full call the places go as on the old radio.
- Text channels are bottles on the surface. Those with something new shine and come first. A
  press opens the letter, and another one puts it back.
- The usual panel about the call and the four buttons stand below the water. "Surface" leaves.
- On a phone everything is one long scroll, from the sky to the deepest channel. A bottle opens
  its letter as a page of its own.
- The fish move only while someone in the call talks, the window is in front and the system
  does not ask for less motion.

![The dive on a phone, during a call](android-dive.png)

### Campfire

![People in cloaks around a fire at night, lanterns on a branch, and an open letter](desktop-campfire.png)

- The people in the call sit around the fire, up to three on each side and the rest behind them
  where there is room. "and 19 more" opens the usual page of the call. Whoever records or has a
  warning always has a place. This person is the one who looks, so they have no figure.
- The fire leans to whoever talks. With several it stands straight, so that it says nothing
  wrong. Whoever talks also has a sign of sound waves and an open mouth.
- A click on someone opens the usual menu. Whoever is quieter for this person sits further back.
- Other voice channels are fires far away. Only "Walk over" joins one, with who records above it.
  The menu with all fires opens their usual page and joins nothing.
- Text channels are lanterns on the branch. Those with something new are lit and come first.
- The usual panel about the call and the four buttons stand below the scene.
- The fire flickers only while someone in the call talks, as the fish of the dive. Out of a call
  it is embers.
- On a phone up to two people sit on each side, and "and 19 more" is below the fire. The
  lanterns slide sideways above, and only their names are left where the screen is low. The other
  fires are rows below. A press on one opens its usual page, and only "Walk over" joins it.

![The campfire on a phone, during a call](android-campfire.png)

### Arcade hall

![A hall of lit machines, the one of the call with people at both sides](desktop-arcade.png)

- Each voice channel is a machine. The one of the call stands in front, with its people at both
  sides, and the others are in rows behind it. The whole hall scrolls.
- Only "Join" joins a call. Clicks on a machine or a person never do. The glass says how many
  people are there and who records.
- Someone who shares a screen has it on the glass of their machine. It plays there once this
  person watches it, and never by itself. A share outside of their call is on a screen on the
  wall, in front of all machines, also when it comes from another server.
- The machine of the call stays in front, with its people, while another server is open.
- The account decides what each person wears, so it is the same for everybody. This person has a
  white shirt with a yellow stripe. A click on someone else opens the usual menu.
- Whoever talks has a sign of sound waves and an open mouth. Mutes, recordings and warnings have
  the usual signs. In a full call the places go as on the old radio.
- Text channels are signs on the wall. Those with something new are lit and get a place first.
- The usual panel about the call and the four buttons stand below the hall. The buttons stay in
  place when someone shares a screen.
- Lamps go round the machine of the call, and whoever talks stands on their toes. Both only move
  while someone in the call talks, as the fish of the dive.
- On a phone the people stand in front of their machine, and the signs slide sideways above.
- The machines can't be played. Nothing in the hall is from a real game.

![The arcade hall on a phone, during a call](android-arcade.png)

### Role-playing game

![The role-playing game with a monster, four people in the call and the menu](desktop-game.png)

The people in the call are the party, and "The Backlog" is a monster made of the messages that
are unread on this server. It says how many there are, and its bar falls only when the app
marks messages as read. Its bar is full at the most that was unread since the person last had
read everything, or came back to this interface. Once all is read, a chest stands in its place.

![Reading a channel, with the monster and the party at the side](desktop-game-reading.png)

- **Menu.** Read, Travel (the voice channels), Items (the person's own soundboard), Volume,
  People and More are above a line. Mute, Deafen, Share and Run are below it, and stay there
  however large the text or small the window is. "Run" leaves the call at once, and its
  tooltip and spoken name say "Leave call". The arrow keys and Enter work all of it.
- **Lines.** What happened is told in one line, such as "The Backlog takes 5 damage." It is
  told after the app did it, and goes away once it is no longer true.
- **Call.** The window at the top left is the call panel of the normal view without its four
  buttons, so it has the same signs for encryption, recording and the microphone. The window
  at the bottom right has everything about each person that the normal view says.
- **Figures.** They get smaller the more people there are. Those who don't fit are behind
  "and 20 more", and whoever talks always has a place. A click on someone opens the same menu
  as in the normal view. On a very wide screen the windows stay together in the middle.
- **Motion.** While someone talks, they hop and the monster sways, about once a second.
  Nothing moves while the call is silent, the window is not in front, the person is alone or
  in no call, or wants less motion.
- **Lists.** They end on a whole row, with a small arrow while there is more. Unread channels
  come first.
- **Letters.** The game's own words are in a pixel font. Whatever people wrote, such as
  messages and names, and all numbers are in the app's font, because they have to be easy to
  read.
- **Colours.** It has a palette of its own, all in `game_colours.dart`, whatever theme the
  person uses. The drawings are ours, and are in the code as rows of letters.

![Two warnings above the game in a small window](desktop-game-warnings.png)

When warnings above it take the room in a small window, the scene goes first. The menu and
everything about the call stay.

On a phone, the monster and the party stand above one window and the menu. "Party" shows
everyone in the call there, in place of "Volume", because each person's menu has that. A
channel opens as a page, and the monster remembers meanwhile how strong it was. After joining
a room, the window goes back to the party. People with a problem come first there, and
you come last.

![The role-playing game on a phone, during a call](android-game.png)

### The Grim Engine

![The Grim Engine: candles, hooded skulls, old paper and sixty switches](desktop-grim-engine.png)

A joke that works. Everything the normal view does in a call or a text channel can be done
here, between toys that do nothing at all. "Pages" leads to search, threads, streams and
people.

- **Real:** the messages and the field to write in, on old paper with a tab for each channel.
  Whoever is in the call, as a hooded skull with their signs, their menu and a volume crank.
  The first four signs at the top say who talks, whether your microphone is open, what is new
  and whether the call is encrypted. The last gauge is the real ping.
- **"Buttons that just work"** is the call bar of the normal view, with every sign and
  warning. It is plain on purpose, never tilts, and nothing is ever drawn over it. It grows
  over the switches when it has more to say.
- **Joining** takes four silly steps: wheel, writ, seal and femur. Only the last one joins.
  "Just join" beside them does the same in one press. A writ is good for one channel.
  A room that is being recorded says so before anyone joins, as in the list of channels.
- **Toys:** sixty switches, the candles, the organ, the other signs and gauges. They are
  silent, change nothing in Null9 or the call, and nobody else sees them. "Bat text" turns the
  messages upside down, never what you write.
- **The sending machine** starts its show after a message has left, and holds nothing up.
- **Breakdowns:** five toys break now and then: the organ, the wheel of the rite, the
  sending machine, the gauges and the switches. The first goes after about three minutes, then
  one every five, and never more than three by themselves. "Sabotage" breaks one at once, and
  "Blessing" stops the wear. Nothing breaks while the window is not in use or something else
  is open in front of it.
- **Never broken:** the people, the messages, the signs, the plain buttons and every warning.
  With the wheel seized, "Just join" works. With the cannon full of rats, messages leave as
  always.
- **Repairs:** a broken toy has a button that opens a hatch over the messages, with a small
  game behind it: repeat a tune, connect pipes, bonk rats, turn a valve in time or match
  cords. None has a time limit or can be lost, and all work with the keyboard. "Let the duck
  fix it" skips the game, and Escape closes the hatch.
- **Messages behind the hatch** are not marked as read, and the hatch says how many are new.
  It falls shut by itself when someone starts to record, the encryption has a problem, or a
  moderator mutes the person.
- **Under the grate** is a button that leads back to the normal view after five seconds.
- With reduced motion in the system, nothing swings, flies or drifts, the rats sit still and
  the needle waits on the green. Without a call and
  without a toy in use, everything stands still, as it does while the window is not in use.
- What stands still is kept as a picture, and a computer that draws slowly gets fewer
  movements, so that it takes little from a game beside it.
- In a small window, the candles, the organ and other toys give way first.
- On a phone all of it is one long scroll: the choir, the signs, the channels, the rite of
  joining, and then the toys. The signs slide sideways. A channel opens as a page, and the call
  panel below stays as plain as the call bar. A hatch covers all of the scroll, never a warning
  or the panel, and "Back" closes it too.

![The Grim Engine on a phone, during a call](android-grim-engine.png)

![A hatch over the messages, with cords to put into sockets](desktop-grim-repair.png)

It has its own colours and lettering, in `app/lib/interfaces/grim/grim_colours.dart`, because
it does not follow the person's theme. A test checks that its text can be read. All drawings
are our own.

### Front page

![The front page with a headline, the call and the other channels](desktop-front-page.png)

The server is a newspaper. The newest message of the open channel is the headline, and below it
is the channel as in the normal view. The other text channels are stories on the right, those
with unread messages first. The call and the voice channels are on the left.

- **Words.** A headline has the words of a message exactly as they were written, cut after a
  whole word at about 90 letters. The name of its author and the time are always with it. Null9
  adds nothing, and never says it in other words.
- **What is left out.** A channel with notifications off never makes a headline or a story, and
  is only named under "More channels". Until it is known which channels those are, none does.
  Direct messages are not on the page.
- **Reading.** Only the open channel marks messages as read, as everywhere else. A story
  doesn't. Twelve stories at most are loaded, and the rest are only named.
- **Picture.** The newest picture of the open channel stands whole below the headline, in
  black and white, with who sent it. It is left out unless at least three messages still show
  below it, or if the person turned off that pictures load by themselves.
- **People.** Their pictures are square, and black and white. The names above messages are in
  the page's letters, and the messages themselves are as everywhere else.
- **Call.** The panel is that of the normal view without its four buttons, which are below it
  in the page's own style. In a crowd, three to six people are listed, those who talk and
  those with a warning first. The rest are behind "and 19 more", so that the rooms stay in view.

![The morning edition, with dark letters on light paper](desktop-front-page-morning.png)

"Morning edition" and "Evening edition" at the top change between light and dark paper. The
choice stays on the device. The page has its own colours, all in `paper.dart`, whatever theme
the person uses.

On a phone all of it is one column: the name of the paper, the people in the call in a row that
slides sideways, the voice channels in another, the headline and the stories. Problems come first
in that row, with their words in full below it, and this person comes last. A press on someone
opens the usual menu. Held sideways, the people are on the left and the headline is on the right.
A tablet has room for the people as on a computer. The headline is from the first channel with
unread messages, or else from the one that was open last. A press opens the channel, and only
that marks messages as read.

![The front page on a phone, during a call](android-front-page.png)

![Two warnings above the front page in a small window](desktop-front-page-warnings.png)

When warnings above it take the room in a small window, the name of the paper and the headline
go first. The signs of the call always show whole, so the people move down below them, and the
buttons stay at the bottom. A list fades out where it goes on. The notices at the top of the
window, in every view, have a button "More below" while there is more to read.

### Power lines

![A night street in a cartoon style with three people under a red wire, and old monitors on a desk](desktop-power-lines.png)

- Voice channels are wires over a street, seen from a dark room with old screens. The wire of this
  person's call is red. Only the tag of a wire joins a call, and it says first who records.
  In a low window people stand beside the tags instead of below them.
  When many warnings take the room, the server's name and the light switch go before any person
  or sign.
- Everyone else in the call is a made-up character. The look comes only from the account's id, so it
  is always the same and says nothing about the person. Whoever talks has full color, a moving
  mouth, a wave on the wire and the sign of sound waves. Everyone else is dim.
- Mutes, recordings and warnings have the usual signs above the name, and a click opens the usual
  menu. Whoever is quieter for this person stands further away. In a full call the places go as on
  the old radio.
- The reflection in the glass is this person. It has no mouth while they are muted. The usual panel
  about the call says the same in words.
- Text channels are small monitors. Noise and a number mean something new, and those come first.
- The light switch changes between day and night in the street, for this person only.
- On the way to another wire, a short line shows on black over the street for 1.7 seconds. It lets
  clicks through. It stays away with less motion, and while anyone records or has a warning.
- That line and the one beside the light switch are only for the mood. They are about places,
  weather and time, never about the call, encryption or who is here. A new one needs a security
  review (`app/lib/interfaces/power/power_words.dart`).
- Mouths, eyelids, the wave and the fan move only while someone in the call talks, as the fish of
  the dive.

On a phone the tags hang on their wires, up to three people stand below them, and the monitors
slide sideways under the street, beside the light switch. Lines that do not fit are in a menu,
which joins none. There is no reflection, fan or line of words. A narrow phone has one wave, on the
free part of the red wire, for whoever talks. Names on the wires of other calls show only where at
least eight letters fit, because the tag has their number. The sign of a warning stays. Where
little height is left, the monitors are only names at the top, and the street scrolls.

![Power lines on a phone, during a call](android-power-lines.png)

### Starship bridge

![The bridge of a starship with four made-up creatures at their desks, and a shared screen on the main screen](desktop-starship-bridge.png)

- Voice channels are the decks of a ship. "Join" on a deck is the only way to join a call, and the
  deck says first who records. "Look" stands there where a person may not join. The number of a
  deck is only its place in the list, so a screen reader leaves it out.
- Everyone in this person's call sits at a desk on the bridge. This person has the red chair. The
  look of a creature comes only from the account's id. Whoever talks has the sign of sound waves and
  lights on the desk that move. Mutes, recordings and warnings have the usual signs.
- They stay there while another server is open, as in every interface with people. Their menu then
  has only the volume, because the rest of it would act on the server on screen.
- The desks are as large as the window lets them be. In a full call the places go as on the old
  radio. A long name is cut on a desk, and is whole when pointed at, for a screen reader and in
  the menu of the person.
- What this person watches is on the main screen, with the same picture, checks, questions and
  buttons as the [usual page](#watching-a-shared-screen). "Watch" is the only way to start, and
  several screens are in a menu, which also leads to all of them side by side. Without anything to
  watch, there are stars.
- Text channels are the log. Amber means something new. The log can be closed for a larger bridge.
- Mute, deafen and leave stay where they are when someone shares or a warning appears. What is
  shared has a card between them and the panel about the call, or above both in a narrow window.
- Stars and lights move only while someone in the call talks, as the fish of the dive.

On a phone the log, the bridge and the decks are below each other. Held sideways during a call, the
bridge comes first, and the log is one row that slides sideways.

![The starship bridge on a phone, during a call](android-starship-bridge.png)

![The starship bridge on a phone held sideways](android-starship-bridge-sideways.png)

The main screen is `app/lib/interfaces/scene_screen.dart`, and any interface can have one. It asks
for a stream only through `InterfaceHost.watch`. `CallDock.holdsButtonsStill` keeps the buttons in
their place.

## When something is missing or wrong

![A new server with Lounge and general, asking for an invite](desktop-new-server.png)

![Making a voice or text channel](desktop-make-channel.png)

![Desktop chat offline while the call goes on](desktop-chat-offline.png)

![Android call reconnecting](android-reconnecting.png)

![Android call stopped because the encryption check failed](android-encryption-failed.png)

![Android call with the microphone blocked](android-microphone-blocked.png)

![Desktop message after the system refused to share the screen](desktop-share-refused.png)

![Desktop message about a channel this person may not join](desktop-no-permission.png)

- **New server:** opens on the text channel "general" beside the voice channel "Lounge",
  and offers to make an invite. It starts with one use and seven days.
- **Making a channel:** the window says that voice or text cannot be changed later. Whoever
  may manage channels has a + beside every heading, also an empty one. It opens the window
  with that kind or that group chosen, so a name is enough. A right click or a long press on
  a heading, a channel or the empty part of the list offers both kinds for that place, and
  so does the menu key on a channel. Someone who may only manage one group gets this there
  and nowhere else.
- **Sound of a voice channel:** the last part of the closed "Advanced settings" has two
  menus, for the codec and the bitrate. The closed line says what is set, such as "Opus for
  voice, 96 kbps". A line under each menu says what the choice does and what it costs. The same menus are under "Change
  sound" in the channel's menu, for whoever manages it, and people in the call switch at once.
  "Music channel. Noise removal is off here." stands at the top of the channel. The
  call panel and the settings for noise removal say so during the call. If someone switches
  a channel between voice and music, the people in its call get a message, because it
  changes what others hear of their room.
- **No channels left:** if all of them were deleted, the screen offers to make the first
  one. Someone who may not make channels is told who can.
- **Chat offline:** if the Null9 server is lost, the call goes on. Unsent messages stay
  in place, marked as waiting, and are sent once.
- **Reconnecting:** covers a lost connection and a new call group. Sound and sharing stop,
  and start again by themselves only once every encryption check passes. Mute still works
  and keeps its setting. After a new group, the code counts as not compared.
- **Encryption check failed:** the app stops the microphone, every screen share and all
  sound from the call, because that sound may not come from the person shown. Share is
  disabled. The only ways on are to join again or leave. There is no way to continue
  without encryption.
- **Microphone blocked:** the person can still listen. The button opens the system's
  settings, and the microphone works as soon as it is allowed, without joining again.
- **Screen capture refused:** the call goes on. "Try again" opens the choice once more.
  Closing the system's window counts as cancelling and is not treated as a fault.
- **No permission:** names the channel or action, and says to ask someone who manages the
  server. A channel that someone may not see is never named.
- **Loading:** keep the last known list on screen and mark it as updating.
