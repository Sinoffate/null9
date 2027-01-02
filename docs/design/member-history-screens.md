# A person's history, warnings and notes

**Status:** Proposals for [#518](https://github.com/Sinoffate/null9/issues/518), part of the
[moderation tools](../plans/moderation.md) that the project owner approved on 2026-12-30. The owner has not
seen these screens yet. How long things are kept, and what is listed under
[what Security has to decide](#what-security-has-to-decide), is proposed here and not settled.

The rules from [moderation screens](moderation-screens.md) hold here too. Names in the pictures are
examples: Ann looks at the page of Dax.

**Built so far:** the page with timeouts, removals, bans and reports, behind the switch for 0.5.0. Until warnings and
notes are there, the entry in the menu is called "History", and the tab "Warnings" and the button "Warn…" are missing. Two
things differ from the pictures: on Android the buttons stand below the name, and the kinds are
always in sight. A press on someone without a page does nothing, as before.

## Rules for these screens

- **No score.** Nothing is added up, and no number of warnings stands beside a name. The page doesn't say what
  someone wrote or did in calls, apart from what a moderator acted on.
- **Only what the viewer's roles allow,** and nothing about someone who ranks at or above the viewer. One sentence
  says so on every page, also when nothing is missing, so it gives nothing away.
- **The person can read every warning** they got, for as long as the moderators can.
- **Nothing a person sees hints at notes or at a report.**

## Finding it

| Where | What |
| --- | --- |
| "People", in the settings or under "Moderation" above the channels | A press on a person opens their page. Someone who was banned is there too, under "Banned" |
| The menu of a person, in the group "Moderate" | "History and notes" and "Warn…", first in the group |
| A report | The name of the person it is about |

The entries are there only for people who may give timeouts, and only for someone who ranks below them. Anyone else who
can open "People" gets the profile with a press, as before.

## The page

![The page of one person, with the notes beside it](desktop-history.png)

| Part | Who sees it |
| --- | --- |
| When they joined, and their roles | Everyone who can open the page |
| Whose invite they used | People who may see everyone's invites, or who made that invite |
| Warnings and notes | People who may give timeouts |
| Timeouts | People who may give timeouts |
| Removals and bans | People who may see the bans |
| Reports about them | People with "Handle reports", and only those that they can read on the page "Reports" |

- **Newest first,** in pages. The tabs show one kind. A tab that the viewer's roles don't allow is not there.
- **Who did it and why** stands with each entry. A moderator who deleted their account is "Someone who
  left".
- **"Open"** leads to the report. The history never repeats what was reported.
- **"Warn…", "Time out…" and "More"** open the same windows as elsewhere. Those that the viewer may not use are
  left out.
- **If the person gets a role at or above the viewer's** while the page is open, it closes and says why, as the other pages do.

![The menu, an empty page, taking a warning back, rank, someone who is banned, and one's own warnings](desktop-history-states.png)

## Notes

- **For the moderators only.** A note has who wrote it and when. It is up to 500 characters of plain text.
- **The line below the field is always there:** don't write an age, or anything about health, beliefs or private life.
- **"Edit" and "Delete"** are behind the three dots, for one's own notes. Deleting is also there for someone who ranks above
  whoever wrote it. An edited note says "edited".
- **What was typed is kept** when it could not be saved, with "Try again".
- **The log** says that someone added, changed or deleted a note, never what it said. Only people who can open the page see
  that entry.

## Giving a warning

![Writing a warning, with what the person will see](desktop-history-warn.png)

- **The window shows what they will see,** while it is typed. "Send warning" waits for a text, of up to 500 characters.
- **Without the name of the moderator.** The warning comes from "the moderators of nullHybrid", so that nobody is singled out for it.
  Other moderators see who wrote it, and the window says both.
- **The message it is about** is a choice only when the window was opened from a message, or from a report about one. Only a link
  is kept, never the words, and it is gone with the message.
- **"Don't say that someone reported it"** always stands there, also when there is no report. If it came only with one, a
  moderator who shows their screen would give it away.
- **A warning changes nothing by itself.** Roles and permissions stay as they are.
- **"Take it back…"** is behind the three dots, for whoever wrote it and for people who rank above them. The person is told once. A warning can't be
  edited, because the person may have read it.

## Getting a warning

![What the person sees in place of the message box](desktop-history-warned.png)

- **It stands where they would write,** in every text channel of that server, until "I have read it". Reading, calls and the other servers go on,
  and nothing opens by itself over a call or a game.
- **What they had typed** is kept, in threads too, and is there again afterwards.
- **"It doesn't mean that you agree"** stands beside the button, because someone who feels wronged would
  otherwise not press it.
- **One notification** says "A message from the moderators of nullHybrid", without the text, because others may see
  the screen.
- **Several at once** come one after the other, oldest first.
- **The moderators read** "Not read yet", and then the day it was read.
- **The app asks for it, and the server refuses nothing.** An app that doesn't know warnings yet could never confirm one,
  and its user could not write again. Such a warning stays at "Not read yet".
- **"Warnings you got"** in the settings, on the page "Account" below "Reports you sent", has them all again, with the day each one is
  deleted. Without any, the button isn't there.

## On Android

![The history, the notes, writing a warning and getting one](android-history.png)

"History" and "Notes" are two tabs, and "History" has the kinds behind a filter at its top right once there are more than ten entries. The
actions stay at the bottom.

## How long it stays

| What | Until |
| --- | --- |
| Warnings | A year, or someone takes it back |
| Notes | A year after the last change, or someone deletes it |
| Timeouts, removals and bans | The log's 90 days, and as long as a ban or timeout lasts |
| Reports | As long as the report itself |
| All of it | The account is deleted |

Leaving the server deletes nothing early, because someone could leave and come back to get rid of a warning. The page
says the times in one sentence. What is stored goes into [children's privacy](../childrens-privacy.md) in the pull request
that builds it.

## Keyboard and screen reader

- In "People", Enter on a person opens the page, and the focus goes to its heading. "Back" returns to the same person in the list.
- Each entry is read as one: "Warning, today 15:02, by you, not read yet", and then its text.
- The warning is a region with the name "A warning for you". It is announced once and does not take the focus. Tab from the
  messages reaches it where the message box would be.
- After "I have read it", the focus goes to the message box.

## In the other interfaces

The page opens in the normal view. The warning comes through the shared notices, and stands above the interface's own box
for writing.

## What it needs

| Needs | From the server |
| --- | --- |
| One list of events for a person, in pages | Only what this viewer may see. Nothing says how much was left out |
| Warnings: give, take back, confirm | The text and a link to a message. Who wrote it, for moderators only, never to the person |
| Notes: write, change, delete | For moderators who rank above the person. No answer to the person, or to anyone else, may show that there are any |
| One's own warnings, from all servers | For the page "Account" |
| Whether the server knows all this | Otherwise none of it shows |

## What Security has to decide

1. Is a year right for warnings and for notes, also after someone left?
2. Is the permission to give timeouts enough to warn and to read and write notes, or does this need one of its own?
3. Is it right that the person doesn't learn which moderator wrote a warning?
4. A copy of one's own data ([#170](https://github.com/Sinoffate/null9/issues/170)) would have the warnings. In many places, people can ask for notes
   about them too. Should the copy leave them out, and the guide tell the host to answer such a request by hand?
