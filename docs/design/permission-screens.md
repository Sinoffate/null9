# Permission screens

**Status:** The project owner approved how permissions work on 2026-12-26. These screens
are proposals until the owner has seen them.

On 2026-12-30 the owner chose control as fine as TeamSpeak's, with named settings on top of
ranked roles. The parts of this page marked "New" are the design for that
([#457](https://github.com/Sinoffate/null9/issues/457)). They are built one at a time, in
[#458](https://github.com/Sinoffate/null9/issues/458) to
[#462](https://github.com/Sinoffate/null9/issues/462), so each says which one it belongs to.
Decision 0015 has the rules behind them.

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

### Permissions with parts, in a channel

In the app since [#458](https://github.com/Sinoffate/null9/issues/458). What this says about
never and always comes with [#460](https://github.com/Sinoffate/null9/issues/460), and about
roles held in one channel with [#461](https://github.com/Sinoffate/null9/issues/461).

![One role in a voice channel, with the parts of sharing a screen open](desktop-channel-parts.png)

![The same on Android, and giving a role in one channel](android-channel-permissions.png)

- A channel keeps its three choices. Choosing one on a broad permission sets all its parts.
  When the parts differ, none of the three is chosen and the row says "Different for its
  parts".
- Only parts that can be set for this kind of channel are listed. If just one is left, the
  row has nothing to open.
- When a role says never or always, its row shows that instead of the three choices, and says
  that a setting here changes nothing. A button in the opened row leads to the role. What the
  channel had stored stays stored.
- "Copy from…" takes the settings of another channel or group that the viewer can see. It
  replaces what the roles have here. "Also copy the exceptions for people" is a choice of its
  own, off at first, and without it the exceptions here stay as they are. Roles held only
  there are never copied. The question before saving a group change comes here too, with who
  gains and who loses access.
- A channel that follows its group has no "Copy from…", because its settings are the group's.

| Shows | Needs |
| --- | --- |
| Which permissions fit this channel | The same list as the server's |
| Copying a whole channel | One trial run and one save for all overrides together, so the channel is never open in between |

### A role in one channel or group

New, [#461](https://github.com/Sinoffate/null9/issues/461).

![Giving someone a role in one channel](desktop-channel-role.png)

- "People with a role only here" is the last list beside the permissions. In a channel that
  follows its group, it shows those who hold a role in the group, and says so.
- Before the role is given, the window says what the person will also be able to do here, and
  whom they will rank above. It names only what can be set for a channel. If the role allows
  more than that, it adds "The rest of this role does not count here".
- "Roles" in the menu of a person opens two lists: "Roles in the whole server" and "Roles in
  one place", each of those with its channel or group and a button to take it away. The usual
  sentence about channels the viewer can't see comes with it. The list under "People" names
  both kinds.
- In the menu of a person in a call, a line under the name shows the role held in that channel,
  and "Give a role in Lounge" gives one there. So someone with a role only in that channel can
  hand out roles without opening the settings.
- The color of a name comes only from roles in the whole server, so nobody seems to change from
  one channel to the next.
- "Make a role" also offers Channel Admin, Operator and Voice as a start. The "Server" page
  gets "Role for whoever makes a temporary channel", which starts at "None".

| Shows | Needs |
| --- | --- |
| Who holds which role here | Roles held in this place, or in the group it follows |
| What the role will give, and the rank | A trial run on the server |
| Roles that can be given here | The viewer's rank here, and what they may give |

- Taking a role away also tries it first, and says what the person can no longer do.
- What the app offers in a channel goes by the ranks there, such as muting someone or moving
  them. Moving someone takes the higher rank in both channels.
- An older server shows none of this.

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

New settings have their own words here:

- "Never, because of the role Muted" and "Always, because of the role Host", with a button
  that opens the role at that permission.
- "Allowed by the role Channel Admin, which Tess holds only here".
- Below the permissions, a list "Limits" says what counts for this person and which role it
  comes from, or that it is the server's limit
  ([#459](https://github.com/Sinoffate/null9/issues/459)).
- A preview as a role adds "as if held in this channel only" when the role can be used so.

About the preview:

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

### The page of one role

The parts, the search and copying are in the app since
[#458](https://github.com/Sinoffate/null9/issues/458), and never, always and "Set all to…" since
[#460](https://github.com/Sinoffate/null9/issues/460).

![A role with some of its permissions opened](desktop-role-open.png)

![A role on Android: closed, a permission opened, parts opened, and searching](android-role-permissions.png)

There are 47 permissions, and the closed page has 22 rows, one more than before. All but
"Extras in calls" can be ticked without opening them. Opening one shows, in this order: its
parts if it has any, or else the choices, the limits and who may hand it on.

| Row | Its parts |
| --- | --- |
| Share files | Share files, Share themes |
| Delete other people's messages | Delete messages, Remove reactions, Remove themes |
| Share a screen | Share in the call, Stream without joining the call, Send the sound of a share |
| Mute people in a call | Mute people, Turn off someone's join sound |
| Move people or take them out | Move people, Take people out of a call, Join a full channel |
| Extras in calls | Make temporary voice channels, Be a priority speaker, Record calls, Use a join sound |
| Ban people and undo bans | Ban people, See the bans, Undo bans |
| Make, change and delete channels | Change channels, Make channels, Delete channels, Arrange channels, Change the voice quality |
| Change roles and permissions | Make and change roles, Give and take roles, Change the permissions of a channel, See why someone can do something |
| Change server settings and all invites | Change the server's name, Limits for sharing and viewers, Recording switch, Away channel, Everyone's invites, The server's own emoji |

- The box of a row with parts has a tick when all are allowed, nothing when none is, and a
  dash when it is some of them. The line below then says how many, such as "3 of 5 allowed,
  1 never".
- Ticking the box allows every part that the viewer may give, and unticking clears them. From
  a dash, the first press allows all. A part that is never or always stays as it is. "Set all
  to…" changes those too.
- "Extras in calls" is only a heading, so it has no box. Nobody should allow recording by
  ticking something else.
- A part that does little alone says what it takes as well: "Also takes Talk in calls" for the
  sound of a share, and "Also takes Invite people" for everyone's invites.
- Rows stay open while the page is open, also after saving. The page opens with all closed.
- A server that does not know the parts yet gets the rows without them. When a server has
  settings that this app does not know, the page says "This server has settings that this
  version of the app can't show. They stay as they are."

![Finding a permission by typing](desktop-role-find.png)

The search shows matching rows only, each part under the name of the row it belongs to. It
also knows other words for the same thing, such as "kick" for "Remove people" and "bandwidth"
for the limits of a share. Emptying it, or Escape, brings the page back as it was. Changes made
while searching are kept until "Save".

![Copying what another role says](desktop-role-copy.png)

![Copying, opening private channels, and who can act or give, on Android](android-role-changes.png)

"Copy from…" fills in the page and saves nothing. It first says what will change. What the
viewer may not give is left out and named. The name, the color, the place in the list, and who
can act on or give the role are never copied.

### Allow, not set, never and always

Built in [#460](https://github.com/Sinoffate/null9/issues/460).

- The box stays the quick way for "Allow" and "Not set". When a role says never or always, the
  word and an icon take the place of the box, so a press can't undo it by accident. The choice
  is changed in the opened row.
- "Always" is offered only for permissions that a channel can deny. For the others it would
  mean the same as "Allow". Someone who is not an administrator sees it with the reason why
  they can't choose it.

![The question before private channels are opened](desktop-role-always.png)

- Saving "Always" on seeing channels asks first, with the people who gain access and the
  private channels it opens.
- Saving "Never" asks first when someone loses something by it, and names them. If the viewer
  has the role too, as with Everyone, it says "You will lose this too". It always adds "The
  owner and administrators are not affected".
- Someone who is not an administrator can't change what a role always allows. Its row says so.
- "Extras in calls" has no "Set all to…", for the same reason that it has no box. The box and
  "Set all to…" of a row with parts change only what the viewer may give.
- The preview of a role lists both, and in the permissions of a channel the row says when a role
  overrules the setting there.

### Limits

Built in [#459](https://github.com/Sinoffate/null9/issues/459). A limit is in the row of the
permission it belongs to, and the closed row names it, such as "1 hour at most".

| Row | Limits |
| --- | --- |
| Give and end timeouts | Longest timeout |
| Ban people | Longest ban |
| Share files | Largest file, all files together |
| Invite people | Most uses and longest life of an invite |
| Make temporary voice channels | How many at once |
| Share in the call, and Stream without joining the call | Picture size, frames per second and speed, one set for both |

- Each is a list of usual values, with "Other…" to type one, and starts at "Not set, so the
  server's limit counts".
- Below it stands "Unless another role of theirs allows longer", because the most generous
  role wins. Values above the viewer's own limit are shown but can't be chosen, with "Your own
  limit is 1 day". The same goes for "Not set" when the viewer has a limit.
- A limit also counts when another role gives the permission. The row says so when this role
  sets a limit without allowing it.
- Under the limits for a share: "Each app applies this by itself, because the server can't
  look inside encrypted video".
- When someone with a limit of their own allows something, the role gets that same limit at
  once, because the server refuses more. "Copy from…" copies limits too, except those above
  the viewer's own.
- Whoever reaches a limit is told at the place where it happens. The windows for a timeout, a
  ban or an invite offer only what is possible and say "Your roles allow 1 hour at most".
  Banning gets "For how long", which starts at "For good" when the person's roles allow that,
  and the list of bans shows when each one ends.

### Who can act on them, and who can give the role

Built in [#462](https://github.com/Sinoffate/null9/issues/462).

![Who can act on the people with a role, and who can give it](desktop-role-protect.png)

Two sections below the permissions are closed at first, each with a line that says what
counts now.

- **Who can act on them** has a choice for removing or banning, timeouts, muting, moving or
  taking out, and whispering. Each is "Anyone above" or a list of roles. For whispers, which
  don't go by rank, it is "Anyone" or a list. The section always says that whoever is chosen
  still has to rank above the role and have the permission. A list with no role in it is "Nobody".
  Choosing takes being able to give the permission that the act needs.
- When someone has several roles, each of them protects: whoever acts has to be allowed by
  every one.
- Menus leave out an action that a role prevents, as they do for rank. The list of people to
  whisper to leaves them out too, apart from those picked before.
- Saving asks first when someone can no longer do something to the people of the role, and names
  them.
- **Who can give this role** names other roles that may give it, never to themselves. If the
  role holds "Administrator" or anything that changes or gives roles, the list can't be used
  and says why. In the other direction, those permissions can't be ticked while the list has
  a role in it, and say why.
- When such a role is about to allow more, the app asks before saving: "The role Host can hand
  out Builder. Its people will be able to hand out Delete channels too."
- Someone who may only hand out a role finds it under "Roles" in the menu of a person, where the
  other roles can't be chosen. They can open the page of people for it too.
- **May give this to others**, in each opened permission, is separate from having it. It says
  "Counts only with permission to change or give roles, or to change channels" when the role has
  none of those. A row that the
  viewer may not give says "You may not give this to others".
- Whoever makes an invite that gives a role chooses from the same roles.

| Shows | Needs |
| --- | --- |
| What the viewer may give, and up to which limit | The server's own answer, for each permission and limit |
| Who gains or loses something by a role change | A trial run for roles, as there is for channels |
| Saving a role | What the role said when it was loaded, for every new setting too |

### With a keyboard or a screen reader

- A row is two stops: the name, which opens it, and the box. Enter or Space opens or closes a
  row, and focus stays on it.
- The name is read with its line below and whether it is open: "Make, change and delete
  channels, 3 of 5 allowed, 1 never, closed". A box with a dash is read as "partly". Never and
  always are read as part of the name, since the row then has no box.
- The choices are one stop, and the arrow keys move between them. Each is read with the
  sentence below it. One that can't be chosen is still read, with its reason.
- The number of matches is announced when typing pauses, not at every key.
- Windows that ask start on the button that changes nothing, keep focus inside, and give it
  back to where it was.
- State never depends on color alone: each has a word, a sign or both. Every target is at
  least 44 pixels high, and rows grow with larger text instead of cutting it off.
- On Android, "More…" beside "Save" holds "Preview as Moderator" and "Delete role". The name
  and color are at the top of the page, above the search.

![Choosing the colour of a role](desktop-role-color.png)

A role can have a colour, which names of the people who have it are written in. Whoever
may change the role picks a ready-made colour, one of their own, or none. None of the
ready-made ones is close to the yellow of talking or the coral of warnings. An example
shows a name on a dark and on a light theme. The role that everyone has cannot have one.

![Hiding a role in the people list](desktop-role-hidden.png)

"Hide in the people list" stands below the color and is off at first. The [people
list](main-screens.md#people-list) then puts people under their next highest role. It is only
about looks: the color still counts, and profiles still show the role. The role that everyone
has is never a group, so it has no switch. Nor has any role on a server that is too old for it.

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
- Deleting what someone wrote, acting on several people, lockdown and reports are in
  [moderation screens](moderation-screens.md).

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
| Filters for one channel or group, and for the last day, week or month | The same filters on the server |
| All details of one entry, after pressing its arrow: the time to the second, usernames, what each setting was and is, and what someone lost by leaving | Those details in each entry, and the names of people who left |
| Only entries the viewer may see | Other entries left out by the server before it splits the log into pages, so that a short page gives nothing away |

The log always says that entries about channels the viewer can't see are not listed. It
never holds message text. Entries are deleted after 90 days.

New settings add entries that say what was set, such as "set Delete channels to never for
Moderator", "set the longest timeout of Moderator to 1 hour" and "gave Tess the role Channel
Admin in Lounge". The last follows the rule for channels the viewer can't see.

Someone who has deleted their account is shown as "Deleted account" in the muted color, and
what the server did by itself as "The server".
