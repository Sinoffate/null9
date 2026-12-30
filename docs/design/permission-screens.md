# Permission screens

**Status:** The project owner approved how permissions work on 2026-12-26. These screens
are proposals until the owner has seen them.

This says what each screen shows and what it needs from the
[Null9 server](../server-api.md). The rules from [main screens](main-screens.md) hold here
too, so mute, deafen and leave stay in reach on every one of them.

## Rules for these screens

- Allow, deny and not set are three separate choices, each with a word and an icon.
  "Not set" always says what happens as a result.
- The app never works out a permission itself. Every "can" and "cannot" is the server's
  own answer, so a screen cannot disagree with what the server does. The app compares
  ranks only to choose which actions to offer, and the server still decides.
- Something a person may not change is shown with the reason, not hidden, as long as they
  may see it. Menus leave out actions that the person cannot use.
- Nothing names or counts a channel that the viewer may not see. Previews, channel counts
  and the "why" answer always say "Channels you can't see are not listed", even when
  nothing is hidden, so the sentence itself gives nothing away.
- In the channel list, a channel group has its own heading, with its voice channels first.
  Channels outside a group stay under "Voice" and "Text".
- On Android, the settings are the same in one column. Only the screens that people need
  during a call are drawn.

## A channel and its group

![A channel that follows its group, with its permissions shown but not editable](desktop-channel-follows.png)

![A channel with its own settings, and an exception for one person](desktop-channel-own.png)

One line at the top says whether the channel follows its group or has its own settings,
with one button to switch. A channel that follows shows its permissions without controls,
so nobody changes one by mistake.

| Shows | Needs |
| --- | --- |
| Follows the group, or has its own settings | Which one, for each channel |
| Permissions for one role or person | Allow, deny or not set, for each permission that suits the kind of channel |
| The result beside "Not set" | The server's answer, and what decided it |
| Exceptions for one person | People with an exception here, and what it allows or denies |
| A permission the viewer cannot give | The viewer's own permissions |

![Saving a group change, with who loses access and which channels stay as they are](desktop-group-save.png)

Before saving a group change, moving a channel or following a group again, the app shows
what will happen.

| Shows | Needs |
| --- | --- |
| Who gains and who loses access | A trial run on the server that changes nothing |
| Channels that change, and channels that stay as they are | Which channels follow the group |
| People who will be taken out of a call | Who loses access to a voice channel |

- If anything changed between the trial run and saving, the server refuses and the app
  shows the new result.
- The server refuses the whole change if any part of it affects the viewer, or someone
  ranked at or above them. The screen then says which role or person stopped it, and
  nothing is saved.
- Someone may control one channel without having a ranked role. For them the exceptions
  list has no button to add a person, and says "You need a ranked role to make exceptions
  for people".

## Making a channel

The window for a new channel has "Advanced settings", closed at first, with one line that
says what is set. Inside are two choices: who can see the channel, and who can send
messages in it, or join it if it is a voice channel. Each starts at the server's default
role, or at the group's permissions, and can be limited to chosen roles and people. The
closed line uses plain words, such as "Everyone can see it and send messages". When only
some can see the channel, it says that first.

- The channel and its permissions are saved in one step, so it is never open for a moment.
- Whoever may use a hidden channel can also see it. Choosing one does the other.
- A limit changes only what it names. The channel keeps everything else that its group
  says, so one in a private group stays private, and what the group forbids stays so.
- Only roles and people below the maker's own highest role are offered. Someone who would
  shut themselves out is told so before they make the channel.

## Why can they do this?

![Every permission for one person in one channel, with the setting that decided it](desktop-why.png)

![Preview of the channel list as another person sees it](desktop-preview.png)

| Shows | Needs |
| --- | --- |
| Can or cannot, for each permission | The server's own check |
| The setting that decided it, with a button to open it | The role, group, channel, exception or timeout behind the answer |
| Preview as a role or a person | The channels that role or person can see, limited to those the viewer can see too |

- A preview lists the channels, what could be done in each, and which of the viewer's
  channels are hidden. It is a page of its own, so no messages are in it and nothing can
  be sent. The picture above shows an earlier idea.
- A preview never shows someone's unread messages, mentions or anything else private to
  them.

## The server itself

"Server" is the first page of the settings, for people who may manage the server. It has
the server's name, and the most people may send when they share a screen: the picture, the
frames per second and the speed. "No limit" is what a new server starts with. The page
says that each app applies the limits by itself, because the server cannot see inside
encrypted video.

## Roles

![The role list and the permissions of one role](desktop-roles.png)

The list runs from highest to lowest, with a line showing the viewer's own place. Roles
move with buttons, so ordering works by keyboard.

| Shows | Needs |
| --- | --- |
| Roles, and how many people have each | Names, order and counts |
| Which roles the viewer may change | The viewer's highest role |
| Permissions for the whole server | What the role has, and what the viewer may give |

![Choosing the colour of a role](desktop-role-color.png)

A role can have a colour, which names of the people who have it are written in. Whoever
may change the role picks a ready-made colour, one of their own, or none. None of the
ready-made ones is close to the yellow of talking or the coral of warnings. An example
shows a name on a dark and on a light theme. The role that everyone has cannot have one.

## Acting on one person

![The menu for one person on desktop](desktop-person-menu.png)

![The same menu on Android](android-person-menu.png)

![Choosing how long a timeout lasts](desktop-time-out.png)

- The person's picture and name are at the top. Lines keep apart what is about the call, about
  the person here, and removing or banning them, which has the warning color.
- "Volume for you" is a slider in the menu itself, and changes only what the viewer hears.
  The menu also opens with a right click or a long press on the person, in the call and in
  the list of channels. "Mute for everyone" is kept apart from it and named so that nobody
  mixes them up.
- "Move to a voice channel" lists the channels where the viewer may move people. If the
  person may not join the chosen one, the server refuses and nobody is moved.
- Only someone who could give a timeout can end it.
- Removing someone asks first.

| Shows | Needs |
| --- | --- |
| Actions this viewer can take on this person | The server's answer for that pair |
| Length of a timeout, from 1 minute to 28 days | The end time |

## When it happens to you

![Android call after a moderator muted this person](android-moderator-mute.png)

![Android call after being moved to another voice channel](android-moved.png)

![Android chat while timed out](android-timed-out.png)

- **Muted, moved or taken out of a call:** the app says what happened and who did it.
- **Muted by a moderator** is a separate state from muting yourself. When a moderator ends
  it, the app says "Mako ended your mute. Unmute when you are ready", and the person stays
  muted until then. No microphone ever turns on by itself.
- While muted by a moderator, someone can still share a screen, but without its sound.
  Screen sound always needs the permission to speak as well as to share a screen, and the
  share window says so when it is missing.
- **Moved:** the person arrives muted and chooses when to speak. They may go back.
- **Timed out:** the message box is replaced by the time it ends. It comes back by itself.

| Shows | Needs |
| --- | --- |
| Muted by a moderator, moved or taken out | The action and who did it, sent to that person |
| When a timeout ends | The end time, sent to the person |

## Log

![The log of permission changes and moderation](desktop-log.png)

| Shows | Needs |
| --- | --- |
| Who did what, to whom and when | Entries in pages, newest first |
| Filters for the kind of change and who made it | The same filters on the server |
| Only entries the viewer may see | Other entries left out by the server before it splits the log into pages, so that a short page gives nothing away |

The log always says that entries about channels the viewer can't see are not listed. It
never holds message text. Entries are deleted after 90 days.

Someone who has deleted their account is shown as "Deleted account" in the muted color, and
what the server did by itself as "The server".
