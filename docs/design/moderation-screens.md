# Moderation screens

**Status:** Proposals for the first two groups of the moderation tools
([#513](https://github.com/Sinoffate/null9/issues/513)). The project owner approved the plan on
2026-12-30 and has not seen these screens yet. They follow the security design in
[#512](https://github.com/Sinoffate/null9/issues/512), and the answers of `security-engineer` in
[#524](https://github.com/Sinoffate/null9/pull/524). [A person's history, warnings and notes](member-history-screens.md) are on a page of their
own. So are [automatic rules](message-rule-screens.md), [checks for new members](new-member-screens.md) and
[the page for the host](host-account-screens.md).

The rules from [main screens](main-screens.md) and [permission screens](permission-screens.md)
hold here too. Until 0.4.0 is out, all of this is behind the switch for 0.5.0.

## Rules for these screens

- **Say how much, before it happens.** Whatever can't be undone names its number on the button
  itself, such as "Ban and delete 38 messages".
- **Never name or count what the viewer can't see.** The sentence about other channels is always
  there, so it gives nothing away.
- **Say what happened, not what was asked.** After acting on several, the app tells what was done
  and what was not.
- **"Moderators" in these texts** means people who may delete other people's messages in that
  channel. Lockdown and slow mode both go by that permission, so there is one rule to learn.
- Questions start on "Cancel", and Escape cancels.

## Finding the tools

![The tools above the channels, with the reports open](desktop-moderation-list.png)

![The same on Android, open and closed](android-moderation-list.png)

The project owner asked on 2026-12-30 for these tools in the left sidebar, for people with the
right permission. "Moderation" is a part of the channel list, below "Threads" and above the
channels.

| Entry | Who sees it | Beside it |
| --- | --- | --- |
| Reports | People with "Handle reports" | How many are new |
| Lockdown | People with the permission for it | "Until 15:20" while one is on |
| Manage people | People who may give roles or timeouts, remove or ban | |
| Invites | People who may make invites | |
| Log | People who may see the log | |

- **Only what someone may open is there,** by the same rule as in the server's settings. When a
  permission is given or taken away, the entry comes or goes at once. If the open page is one of
  them, it says why it closed, as today.
- Someone who could see nothing but "Invites" gets no "Moderation", because most members may make
  invites. They find it where it is now.
- The page opens beside the channel list, which stays. The pages are the same as in the settings
  and can still be reached there.
- The part is closed at first, so that the list stays short. A press on the heading opens it, and
  the device remembers that for each server. While it is closed, the number of new reports stands
  beside the heading, and "Lockdown until 15:20" while one is on, so that closing it hides
  nothing urgent.
- "Server settings" stays in its one place below the channels.
- On Android, a page takes the whole screen, and Back leads to the list.
- The part has no place in the order of channels, so [arranging them](main-screens.md) doesn't
  move it. It works like a group of channels that can be closed. A screen reader hears
  "Moderation, 2 new reports", and whether it is expanded.

## Lockdown

For [#515](https://github.com/Sinoffate/null9/issues/515).

### Starting it

![The window that starts a lockdown](desktop-lockdown-start.png)

"Start a lockdown…" is in the menu of the server's name at the top, and on the page "Lockdown".
Both are there only for people with the permission for it.

- Joining is always paused. "Also stop writing" is ticked at first, because a raid is the usual
  reason. Calls go on in either case.
- It ends after 10 minutes, 30 minutes, 1 hour, 6 hours, 1 day or 3 days. 1 hour is chosen at
  first. There is no "until I end it", so that nobody forgets it.
- The window says how many invites stop working for now. Someone who may not see all invites
  reads "Invites stay" without a number.

### While it is on

![The line above the server while it is on](desktop-lockdown-on.png)

- A line above the server says until when, for everyone. Nobody can close it. Whoever may end it
  also has "Who joined lately" and "End lockdown", which works at once and without a question.
- If only joining is paused, the line says "Nobody new can join", and everyone writes as usual.
- For someone who can't write, the message box is replaced by when it comes back. What they had
  typed is kept. Replies in threads, files and polls stop too. Reading, reactions, calls and
  reports go on.
- "Change…" opens the first window again, with "Save", to make it longer or to let people write.
- When it ends, the line goes away and a screen reader says "The lockdown is over".

### Who joined lately

![The page Lockdown, with three people selected](desktop-lockdown-joined.png)

This list is on the page "Lockdown" all the time, also when none is on.

- Newest first, with the invite each one used, for the last hour, day or week.
- "Select everyone from Lou's invite" appears once someone from that invite is selected.
- Someone who ranks at or above the viewer has no box, and the reason stands in its place.
- [Acting on several people](#several-people-at-once) works from here.

### On Android, and for someone who wants to join

![Starting it, being unable to write, who joined, and an invite that has to wait](android-lockdown.png)

Someone with an invite reads that the server takes nobody right now, and that the invite is not
used up. The app does not say why or until when, because that would help whoever caused it. If
they were making an account, what they typed is kept for "Try again", but not the password.

| Needs | From the server |
| --- | --- |
| Whether it is on, until when, and what it stops | For every member, live. Who started it, only for those who may end it |
| Starting, changing and ending it | A permission of its own. If two people press at once, the second sees the first one's |
| A reason of its own for a refused join and a refused message | Also a sentence that an older app can show |
| Who joined lately | Time and invite of each, in pages, under the same rules as the [log](permission-screens.md#log) |

## Slow mode

For [#517](https://github.com/Sinoffate/null9/issues/517).

![Slow mode in the settings of a channel](desktop-slow-settings.png)

It is one choice in the settings of a text channel: off, 5, 10 or 30 seconds, 1, 5 or 15 minutes, 1
hour or 6 hours. "Other…" takes any time from 5 seconds to 6 hours. It is off at first.

Whoever may delete other people's messages in the channel can set it, also without being allowed to
change the channel. For them, "Channel settings" at the top and in the channel's menu opens the
same window with "Slow mode" alone. Someone who may change the channel but not delete messages
sees the time there, and that setting it takes "Delete messages". For whoever may set it, a press
on "Slow mode, 30 seconds" at the top of the channel opens the window too.

![Waiting to send the next message](desktop-slow-wait.png)

![Waiting, and choosing the time, on Android](android-slow.png)

- The top of the channel says "Slow mode, 30 seconds" to everyone, before they write.
- After sending, people can go on typing. The button to send shows the seconds left, and the line
  above says the same in words. Above a minute, both count in minutes.
- Enter during the wait sends nothing and keeps the text. Nothing is sent by itself when the time
  is over, because the talk may have moved on.
- Threads of the channel share its wait. A file or a poll counts as a message.
- A GIF goes at once otherwise. During the wait it goes beside the text instead, and then with the
  next message.
- In a channel with a form, the line stands beside "Fill in the form", in place of who is typing. On
  a phone it stands above that.
- Someone who is not slowed sees only the line at the top, with "You are not slowed" as its
  tooltip.
- If the server refuses because of another device, the text stays in the box and the countdown
  starts from the server's answer.
- A screen reader reads the wait once when it starts, and "You can send again" when it ends. It
  never counts aloud. With reduced motion, the ring stands still and only the number changes.

| Needs | From the server |
| --- | --- |
| The time for each channel | With the channel, live |
| When this person can write again | After each message, on opening the channel, and with a refusal. As seconds left, so a wrong clock does no harm |
| Whether this person is slowed, and may set the time | Their permissions in the channel, which the app has already |

## Deleting many messages

For [#514](https://github.com/Sinoffate/null9/issues/514).

### Together with a ban, removal or timeout

![Banning someone and deleting what they wrote in the last day](desktop-ban-delete.png)

The windows for a ban, a removal and a timeout get one more choice, "Also delete what they wrote":
nothing, or in the last hour, day or week.

- **It starts at "Nothing"**, every time. The picture shows it after choosing.
- The app then says how many messages and files that is. While it counts, the button can't be
  pressed. With none, it says "They wrote nothing in this time", and the button stays "Ban".
- The number is about the moment the window opened. What they write until the ban counts too, and
  the message at the end has the final number.
- Someone who may delete no messages anywhere doesn't get the choice.
- "For how long" comes with [#459](https://github.com/Sinoffate/null9/issues/459). Until then, the
  window is without it.

### Selecting messages

![The menu of a message, with "Select messages"](desktop-select-menu.png)

![Four messages selected](desktop-select-messages.png)

- "Select messages" starts with that message ticked. A click anywhere on a message ticks it, and
  Shift with a click ticks all between.
- Up to 100 at a time. At the limit, the line says "100 is the most at once".
- The line takes the place of the message box, and typed text is kept. Escape stops selecting.
- The last question says how many and from whom, and only then are they gone.
- Messages that the viewer may not delete have no box.
- If someone else deletes one meanwhile, it leaves the selection.

### Several people at once

![Banning three people and deleting what they wrote](desktop-ban-several.png)

The pages "People" and "Lockdown" have a box beside each person. "Time out…", "Remove…" and
"Ban…" open one window for all of them, with every name. Up to 100 people at a time.

- If all of them came with the same invite, the window offers to delete it as well.
- Afterwards, the app says "Banned 3 people and deleted 112 messages". If some could not be done,
  it names them with the reason and keeps only those selected.

### On Android

![Banning, selecting, the question, and the result](android-delete-many.png)

A long press opens the menu of a message, as today, and "Select messages" is in it. While
selecting, a tap ticks. Back stops selecting.

### Its progress, and what it needs

- Deleting goes on if the window is closed. The messages disappear for everyone as they are
  deleted. Above a few seconds, a line says "Deleting, 2,400 of 10,000".
- The ban, removal or timeout comes first, and the deleting after it.

| Needs | From the server |
| --- | --- |
| How many messages and files, for each time | Counted only where the viewer can see and may delete |
| One request for many, safe to repeat after a lost answer | What was done, for each person, and the final number |
| Everyone's open chat updating | One event for many messages, not one for each |

**A stolen moderator's account** can't be told apart from its owner, so the server limits how much
one account can delete in a time. When the limit is reached, the window says so and when more is
possible. The log keeps who deleted how much. What keeps an account from being stolen is
the second step at sign-in and signing out a lost device, not these windows.

## Reporting something

For [#171](https://github.com/Sinoffate/null9/issues/171), following the security design in its
comments.

![Reporting a message](desktop-report.png)

"Report…" is in the menu of every message, file and person that isn't the viewer's own, for
everyone, also during a timeout or a lockdown.

- **No reason is chosen at first,** and the button waits for one. The words are optional, except for
  "Something else" and for something said in a call. Nothing is recorded there, and the
  window says so.
- **It always says who will read it.** The box above the button changes with the choice:

| What is reported | Who reads it |
| --- | --- |
| Most reasons | "Moderators of nullHybrid", and that they don't see who sent it |
| Someone who is a moderator | "People who rank above Mako". If there are none, the owner |
| Harm to a child, or an intimate image shared without consent | Only whoever runs the server, and that moderators and the owner don't see it in the app |
| The owner | The same |

![A reason that goes only to whoever runs the server](desktop-report-host.png)

**Reports that go only to whoever runs the server** are read with commands on the machine, until
there is a page for the host ([#521](https://github.com/Sinoffate/null9/issues/521)). Nobody is
notified, so the window is honest about it. Before "Send report", it says:

- that they will see who sent it. "Cancel" stands beside the button.
- in a report about the owner: "On many servers, the owner also runs it. If you think so, don't send
  this." The app can't know whether they are the same person.
- "It can take days until someone reads this."
- their name and [contact](../self-hosting.md#say-who-runs-it). If nobody has filled those in, it says
  "This server doesn't say who runs it", and the report can still be sent.
- **where to get help outside,** above the rest:

| Reason | Where |
| --- | --- |
| Harm to a child, also by the owner | The police, the [CyberTipline](https://report.cybertip.org/) in the United States, and the hotlines listed by [INHOPE](https://inhope.org/) elsewhere |
| Intimate image | The police, [StopNCII](https://stopncii.org/) for adults, and [Take It Down](https://takeitdown.ncmec.org/) for pictures from before someone was 18 |
| Anything else about the owner | Only the contact above |

- The app opens these pages only when someone presses them, in the browser, and tells them nothing.
- For the two reasons, the window never shows the picture and never lets anyone add one. Once one is
  chosen, the list closes to that line, with "Change", so that everything fits.
- A report hides nothing by itself. After sending, the app offers what helps at once: muting the
  person, or blocking them.
- Reporting the same thing twice says "You already reported this", with its state.
- Whoever sent too many reads when they can send the next one, and the contact of the host.

![The menu, the window, a private message, and the reports someone sent](android-report.png)

- **From private messages,** the person ticks what to send. The app says that nothing else
  from the conversation is sent, that the server can't check it, and that whoever handles it will
  know who sent it. It names them, as in "the moderators will know that it was you", so that nobody
  takes it for the person they report. In a group, it says "will know that it was one of you". This
  stands above the button and can't be missed or turned off. For the two reasons
  above, only a description goes out, and no message can be ticked.
  For both, the window says not to delete the conversation, because the authorities may need it.
  For harm to a child, which is often only words, it also says not to warn the person, and to call
  for help if the child is in danger. For an intimate image, it says not to save, copy or forward it.
  Each of these stands on a line of its own right under the reason, and comes into view once the
  reason is chosen.
  The Security lead wrote these words, and a lawyer has to read them before the release.
  "Report…" is in the menu of each message from someone else, also in a request. That message is
  ticked at first, and the nearest ones can be added, up to 20. Private messages belong to no
  server. If the two share several, the person chooses which one gets the report. None is chosen
  at first, and the button waits for it, because this decides who learns who sent it. The box
  names the readers of that server. Without a shared server, nobody can take a
  report. The window says so as it opens. Instead of a report it offers the contact of whoever
  runs the server, "Where to get help" for the two serious reasons, and "Block", in this order. It
  leaves out the youngest age, which could keep a younger person from asking for help.
- **"Reports you sent"** is on the page "Account" of the person's own settings, and says
  whether someone has looked at each.
  It never says what was decided about someone else. One notification comes at the end, with
  "Your report was looked at".
- **Without an account,** the page for joining shows how to reach whoever runs the server, as it
  does today.

## Working through reports

![The list, with one report open](desktop-reports.png)

"Reports" is a page of the server's settings. A number beside it counts the new ones, in the
channel list too, and one notification says "There is a new report in nullHybrid",
without a name or a reason.

- **Who sees the page** depends on a permission of its own, "Handle reports", which the server's owner
  can give to a role without anything else.
- **"Take it"** tells the others who works on it, so that two people don't act twice. It locks
  nothing. "Let it go" gives it back.
- **The copy** of a channel message is from the moment of the report, so its words stay when the author
  deletes or changes it. Of a file, moderators see only the original, and "The author deleted this
  file" once it is gone. "Go to it" opens the place, if it is still there and the viewer can see the channel.
- **"Hide"** goes in the log like deleting a message, with who did it. The log never says that there was
  a report. It takes it away from everyone at once, its author too, and can be taken back until the
  report is closed. For others it looks like a deleted message.
- **The other actions** open the same windows as elsewhere. Those the viewer may not use are left
  out. The reason stays empty, so that nobody writes "reported by" into the log by habit.
- **The code of a report** is four random letters and digits, not a running number. With a
  running number, a gap would tell a moderator that there is a report they don't get to see.
- For the same reason, the list always has the sentence about reports that are not listed, and the
  log leaves out entries about those.
- Moderators don't see how many people reported something. It stays one report.

![Writing down the outcome](desktop-report-close.png)

- A report ends with an outcome. If something is hidden, whoever closes the report also
  chooses whether to delete it or to show it again.
- The note is for other moderators. "Done" lists closed reports with outcome, note and who closed
  them, and "Open it again" is there. The page says that a report is deleted 90 days after it was
  closed, as the log is, or after the time that the host chose.
- Someone who deleted their account is "Deleted account" here too.

![The list, a report, a covered picture, a private message, and the outcome](android-reports.png)

- **From a private message,** the report says that the server can't check it, in a box above the
  words. They stand in quotes, without the picture and time of a real message, so that nobody takes
  them for proof.
- **A reported picture or video is always covered,** also after opening it once before. It plays or
  shows only after a press.
- **"Pass it on to whoever runs the server"** is for a picture that turns out to be one of the two
  severe reasons. The report then leaves the list of every moderator, and the picture is hidden at
  once. The app asks first, because the moderator can't get it back. The person who reported it
  sees "Sent" again.
- **Nobody in the app learns of the reports that go to the host,** the owner included. The page "Server"
  always has one line for the owner, whether there is such a report or not: "Whoever runs this
  server should look for reports regularly", with a link to [the guide](../self-hosting.md).

| Needs | From the server |
| --- | --- |
| Sending a report | The id of the message, file or person, the reason and the words. The server makes the copy itself |
| Who would read it, before it is sent | "Moderators", "above them", the owner or whoever runs the server, and never a list of names |
| The list, live | Only what this viewer may see, so that a count or an empty page gives nothing away |
| Taking, hiding, closing, passing on | One request each, refused with the newer state if someone was faster |
| Whoever reported it | Its state in one word. Who it was is never sent to moderators, not even as an id |

## Keyboard and screen reader

- Lists with boxes: the arrow keys move, Space ticks, and Shift with an arrow key ticks on the way.
  The number selected is announced when it stops changing.
- A row reads as one sentence, such as "Threats or violence, message from Dax in off-topic, 6 minutes
  ago, new".
- The box that says who reads a report is announced when it changes.
- When a report leaves the list, focus goes to the next one.
- State never depends on color alone, and every target on a phone is at least 48 high.

## In the other interfaces

Each needs only ways in: "Report…" in its menus, the line for a lockdown, and the wait before
sending. The windows open above any interface, and the pages in the normal view. The command
line gets `/report`, `/lockdown` and `/slow 30s`, which open the window and never act at once.
