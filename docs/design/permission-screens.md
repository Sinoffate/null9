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
  own answer, so a screen cannot disagree with what the server does.
- Something a person may not change is shown with the reason, not hidden, as long as they
  may see it. Menus leave out actions that the person cannot use.
- Nothing names or counts a channel that the viewer may not see. The screen says only that
  some channels are not shown.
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

If anything changed between the trial run and saving, the server refuses and the app shows
the new result.

## Why can they do this?

![Every permission for one person in one channel, with the setting that decided it](desktop-why.png)

![Preview of the channel list as another person sees it](desktop-preview.png)

| Shows | Needs |
| --- | --- |
| Can or cannot, for each permission | The server's own check |
| The setting that decided it, with a button to open it | The role, group, channel, exception or timeout behind the answer |
| Preview as a role or a person | The channels that role or person can see, limited to those the viewer can see too |

- A preview shows the channel list and what could be done there. Messages stay the
  viewer's own, and nothing can be sent.
- A preview never shows someone's unread messages, mentions or anything else private to
  them.

## Roles

![The role list and the permissions of one role](desktop-roles.png)

The list runs from highest to lowest, with a line showing the viewer's own place. Roles
move with buttons, so ordering works by keyboard.

| Shows | Needs |
| --- | --- |
| Roles, and how many people have each | Names, order and counts |
| Which roles the viewer may change | The viewer's highest role |
| Permissions for the whole server | What the role has, and what the viewer may give |

## Acting on one person

![The menu for one person on desktop](desktop-person-menu.png)

![The same menu on Android](android-person-menu.png)

![Choosing how long a timeout lasts](desktop-time-out.png)

- "Volume for you" changes only what the viewer hears. "Mute for everyone" is kept apart
  from it and named so that nobody mixes them up.
- "Move to a voice channel" lists only channels that both people may join.
- Removing someone asks first.

| Shows | Needs |
| --- | --- |
| Actions this viewer can take on this person | The server's answer for that pair |
| Length of a timeout, from 1 minute to 28 days | The end time |

## When it happens to you

![Android call after a moderator muted this person](android-moderator-mute.png)

![Android chat while timed out](android-timed-out.png)

- **Muted by a moderator** is a separate state from muting yourself. Mute still works
  during it. When a moderator ends it, the person goes back to their own setting, so
  nobody's microphone turns on after they muted themselves.
- **Timed out:** the message box is replaced by the time it ends. It comes back by itself.

| Shows | Needs |
| --- | --- |
| Muted by a moderator | Sent to the person as well as the call |
| When a timeout ends | The end time, sent to the person |

## Log

![The log of permission changes and moderation](desktop-log.png)

| Shows | Needs |
| --- | --- |
| Who did what, to whom and when | Entries in pages, newest first |
| Filters for the kind of change and who made it | The same filters on the server |
| "Something in a channel you cannot see" | Entries with private names already removed by the server |

The log never holds message text. Entries are deleted after 90 days.
