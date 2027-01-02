# Screens for tasks and newcomers

**Status:** Proposals for [#604](https://github.com/Sinoffate/null9/issues/604), which come after release
0.5.1. The project owner agreed to [what each feature does](../plans/chat-and-hosting.md) on
2026-12-30. The screens are our choices, and what they added is listed under
[beyond the plan](#beyond-the-plan). The pages for the host are in [screens for the host](host-screens.md).

The rules from [main screens](main-screens.md) and [messages and cameras](social-screens.md) hold here
too. Names, addresses and numbers in the pictures are examples.

## Rules for these screens

- **Nobody learns more than they may see.** A task, a timeline or a welcome page never names a channel, a role
  or a person that is hidden from whoever looks.
- **What a person typed is kept** when something could not be saved or sent, and the button is "Try again".
- **An entry that the person may not use is not there.** Only where they would look for it, a line says who may.
- **On an older server,** a button for something it can't do is not there.

## Where to find them

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675).

| What | On a computer | On Android |
| --- | --- | --- |
| [Tasks](#tasks) | "Kept here" at the top of a channel, "Make a task" in the menu of a message, "Add a task" in the plus | The same |
| Your own tasks | A tab of "Catch up" | The same |
| [Screenshots](#screenshots) | A key, or "Take a screenshot" in the plus | "Mark up" on a picture |
| [Something broke](#something-broke) | Last in the plus | The same |
| [Welcome page](#welcome-page), [message of the day](#message-of-the-day) | By themselves, and in the menu of the server | The same |
| [Invite with a picture code](#invite-with-a-picture-code) | "Invite people" | The same |
| [Moving in](#moving-in) | "Add a server", or "Server" in the settings | The same |

## Tasks

For [#612](https://github.com/Sinoffate/null9/issues/612). The server's half is in
[#713](https://github.com/Sinoffate/null9/pull/713).

![The tasks of a channel, beside it](desktop-tasks.png)

- **"Tasks" is a tab** of "Kept here", once the channel has had a task.
- **A task** has one line of text, and may have a person and a day. "New for you" stands there until the person has seen it.
- **A day that is over** reads "Was for 28 December". It is not red, and nothing tells the channel.
- **The tick** marks it as done. "Undo" stays for a few seconds.

![Making a task from a message](desktop-task-make.png)

- **"Make a task"** is in the group "Keep" of a message's menu. The first line of the message fills in the text, which can be changed.
- **"Who does it"** offers only people who can see the channel.

![One task, with what happened to it](desktop-task-open.png)

- **"What happened"** lists who made it, gave it, changed it and ticked it off, up to the last 100 steps.
- **"Hand it back"** needs no right to write in the channel, so that nobody is stuck with a task.

![Tasks in all their states](desktop-tasks-states.png)

- **A deleted message** takes its words out of the task. The task stays, with "Title gone with its message".
- **Two people at once:** the second one sees both texts and picks. Nothing is saved over in silence.
- **Only moderators see "Delete",** on the page of one task, because the list belongs to everyone. It asks first.

![Your own tasks from all channels](desktop-your-tasks.png)

- **"Your tasks"** has those of all servers, by channel. One whose channel the person can no longer see is gone.

![The tasks of a channel, making one, one task, and your own on Android](android-tasks.png)

**Keyboard and screen reader:** Tab goes to the list, the arrow keys move in it, Space ticks off and Enter opens. A screen reader
says "Try the audio fix on a phone, for Ann, by Friday, not done, 1 of 4". After a tick it says "Done, undo available", and the
focus goes to the next task.

| From | What |
| --- | --- |
| The server | The open tasks of a channel, at most 200, and the done ones in pages |
| | The steps of one task, and the person's own tasks |
| | News when a task changes, and a refusal when a change is based on an old version |
| The app | "Undo", which opens the task again |

## Screenshots

For [#613](https://github.com/Sinoffate/null9/issues/613).

![Choosing a part of the screens](desktop-screenshot-pick.png)

- **The key** freezes all screens. Dragging takes a part and shows its size. Enter takes the screen that the pointer is on. Escape closes.
- **By keyboard,** the arrow keys move the part, and Shift with them changes its size.
- **"Take a screenshot"** in the plus does the same without a key.

![Drawing on the picture before it is sent](desktop-screenshot-mark-up.png)

- **Tools:** arrow, box, pen, text and cover, with a few colors, undo and redo. Each has a name and a key in its tooltip.
- **"Cover"** paints one solid color. It never blurs, because a blur can be undone. What was covered is gone from the file that is sent.
- **"To #netcode on nullHybrid"** always says where the picture goes. It starts with the channel that was open. Nothing is
  sent before "Send".

![All black, not allowed, throwing away, not sent, and the settings](desktop-screenshot-states.png)

- **All black** is explained before the drawing window opens.
- **Without a connection** the picture waits in the channel, as any message does. "The picture was not sent" is for one that the server refuses.
- **No key is set at first,** so that Null9 never takes one that a game uses.

![A picture before it is sent, and drawing on it, on Android](android-mark-up.png)

- **On Android** the system takes the screenshot. "Mark up" is on every picture before it is sent, there and on a computer.

**Keyboard and screen reader:** the tools are one toolbar with the arrow keys. A drawn thing can be selected with Tab, moved with
the arrow keys and removed with Delete. A screen reader says what was drawn and where it stands.

| From | What |
| --- | --- |
| The app | The picture, which stays in memory until it is sent or saved |
| The server | Nothing new. It gets the finished picture as any file |

## Something broke

For the [plan of the same name](../plans/chat-and-hosting.md#something-broke). The server's part is [#806](https://github.com/Sinoffate/null9/issues/806), described in the
[server interface](../server-api.md#something-broke), and the app's is [#807](https://github.com/Sinoffate/null9/issues/807).

![Saying what is wrong, and who should know](desktop-broke-start.png)

- **Three fields,** and only the first has to be typed. The role that was picked last is filled in, and the person who opens it is in charge.
- **"Who should know"** decides who can see both channels. People who can see everything on the server can see these too.
- **From the page of game servers,** the line is filled in with the server that doesn't answer.

![The channels stand first, and the timeline beside them](desktop-broke.png)

- **"Broken now"** stands above the other channels while something is open, and is not there otherwise.
- **"Timeline"** is the first tab of "Kept here" in this channel only, and the panel is open at first.
- **"Add to the timeline"** in the menu of a message puts it there. The message then says so. An entry can also be typed.
- **Who opened it, who is in charge and when it ended** come in by themselves.
- **"Take over"** needs the permission of this feature. It asks nothing, and is an entry in the timeline.
- **No clock runs in seconds.** "Broken for 23 minutes" changes each minute.

![The write-up, made from the timeline](desktop-broke-over.png)

- **"It works again…"** is there for whoever is in charge, and for people with the permission of this feature. It opens the write-up, and ends nothing yet. "Post it" or "Save as a file" does.
- **"What happened"** is empty at first. Null9 writes nothing by itself.
- **"Change"** opens the entries, to correct one or leave it out.
- **What is left to do** becomes tasks in the channel that the write-up goes to. Only people who can see that channel can be given one.
  When it is only saved as a file, they stand in the file and nowhere else.
- **Posting it where more people can read** says so first: "12 people who can't see this channel will read it".

![Something broke in all its states](desktop-broke-states.png)

- **On a locked phone and in streamer mode** the note says only "Something broke on nullHybrid", as for
  [private messages](social-screens.md). Elsewhere it says "Mako asks for help.", without the role, because the
  server doesn't say which role was told. In streamer mode nothing pops up. The same goes for the note about a new task, "You have a new task".
- **"Open again"** is for the same people as "It works again…". It makes a new voice channel, and the timeline goes on.
- **Afterwards** the text channel goes back among the others, and is closed for writing. The voice channel goes
  when the last person leaves.

![Opening it, the note for the role, the timeline and the write-up on Android](android-broke.png)

**Keyboard and screen reader:** the note takes no focus, and is read once. The timeline is a list. A screen reader says "14:11, the disk of the machine is
full, from a message of Orrin, 3 of 5". New entries are not announced, because the message was.

| From | What |
| --- | --- |
| The server | A permission of its own, "Open channels when something breaks" |
| | Making both channels at once, or neither, with the role that may see them |
| | The timeline: entries with time, writer and message, and who is in charge. The words of a deleted message go |
| | Closing: the text channel for writing at once, the voice channel when it is empty |
| | Opening it again, with a new voice channel |
| The app | The write-up and the file, made on the device |

## Welcome page

For [#615](https://github.com/Sinoffate/null9/issues/615).

![The page for someone who has just joined](desktop-welcome.png)

- **It comes once,** after joining. "Skip" is always there, except for rules that the server makes people accept.
- **Each answer gives a role,** and a role opens channels. The list at the left changes only after "Done", so that nothing jumps.
- **"Good places to start"** has up to 10 channels, in the order that the settings give. One that the
  person can't see yet is not named. After "Done" they stand in place of the questions, with those that an answer has opened.
- **The menu of the server** has the page again, to change them later. It shows the
  roles that the person has, because the server keeps no answers.

![Writing the message of the day and the welcome page](desktop-welcome-settings.png)

- **One page "Welcome"** in the settings has both. "Show how it looks" opens them as a newcomer sees them.
- **Who may:** a permission of its own. Without it, the page is not in the settings.
- **At most 5 questions,** with up to 10 answers each. An answer may give no role.
- **Hidden channels** on the page, which the person who edits it can't see, stay when they save. The page doesn't show that they exist.

![The welcome page and the message of the day in all their states](desktop-welcome-states.png)

- **A role with power** over other people or the server can't be offered. The server checks it when it is marked, when it changes and when someone picks it.
- **Rules and approval** by a moderator, from [#520](https://github.com/Sinoffate/null9/issues/520), stand first on the same page. Until they are done, nothing else is.

![The page, where to start, the message of the day and an invite on Android](android-welcome.png)

## Message of the day

![The message of the day, on selecting the server](desktop-message-of-the-day.png)

- **It stands above the messages** of the channel that opens first, until "Got it". It takes no focus and covers nothing.
- **Once for each message.** After "Got it" on one device, it is gone on all of them. The menu of the server keeps it until it ends.
- **In a call** it waits until the call is over. The menu says "New".
- **Changing the heading or the text** shows it to everyone again. Changing only its last day doesn't.
- **It ends** on a day that the writer sets, or when it is switched off. It is then gone from the server's menu too.

**Keyboard and screen reader:** each question is a group with its name. The answers are toggles, and the arrow keys move between them. The message of the day is a region
that a screen reader reads once, after the name of the channel.

| From | What |
| --- | --- |
| The server | The page: words, questions, answers with roles, and channels to start |
| | Saving the answers, with the names of those that could not be used |
| | The message of the day, and whether this person has seen it |
| | A check that a role on the page has no power |

## Invite with a picture code

For [#616](https://github.com/Sinoffate/null9/issues/616). The page that the link opens is in
[#710](https://github.com/Sinoffate/null9/pull/710).

![An invite as a picture code](desktop-invite-code.png)

- **"Invite people"** makes an invite for one person and one day, and shows it at once as a code and as a link.
- **The code is made on the device.** No other service ever sees it.
- **"Show a code"** is on each invite in the list, in place of "Copy". Its window has "Copy link". It is missing for one that gives a role which the person can't give.

![The code in a light theme](desktop-invite-light.png)

- **The code is dark on white** in every theme, with a white border, because phones read nothing else well.

![The invite with a picture code in all its states](desktop-invite-states.png)

- **Used or ended:** the code goes away while the window is open. The window doesn't say who used it, because the server
  doesn't tell.
- **In streamer mode** the code and the link are hidden, as [all invites](main-screens.md#streamer-mode) are.
- **Opening a link** asks before anything is sent, and shows only the address, because nothing else is known yet. It never claims whose server it is.
- **A link with anything unexpected** in it does nothing at all, as [#616](https://github.com/Sinoffate/null9/issues/616) asks. Nobody is contacted.

![Opening an invite on Android](android-invite-open.png)

**Keyboard and screen reader:** the code is a picture named "Picture code with the invite". The link beside it does the same without a camera. "Copied" is
announced.

| From | What |
| --- | --- |
| The server | The invite and when it is used, so that the window can say so |
| The app | The code, from the link, and the question before contact |

## Moving in

For [#614](https://github.com/Sinoffate/null9/issues/614). The server's half is in
[#704](https://github.com/Sinoffate/null9/pull/704).

![Where to move in from](desktop-move-in.png)

- **Discord** needs the link of a template, which Discord makes. Null9 asks for no Discord account.
- **TeamSpeak** needs its address and a key with `scope=manage`, because one that only reads can't see the groups. The page shows the command
  that makes it. The key never goes to a Null9 server, and is forgotten after the preview.

![The preview](desktop-move-in-preview.png)

- **Nothing is made** before "Move in", and the page says so.
- **A window** on a computer, and a page on a phone.
- **Each row can be unticked.** Without its group, a channel stands alone.
- **Each channel** has its name as it will be here. The lines below say what changed, and who gets in, such as "Only for Raiders".

![The roles that come over](desktop-move-in-roles.png)

- **Nobody gets full rights,** and the preview doesn't ask who should. A role that had them says that it comes over without. The
  owner can give them afterwards, and someone who isn't the owner reads that instead.
- **"What it may do"** shows each permission before and after.
- **"Everyone"** is the last row. A new server always gets it. On a server that exists it is not ticked at first: everyone then keeps
  what they may do here, and what moves in stays closed where they could do less there.

![What is left out](desktop-move-in-left-out.png)

- **"Left out"** lists what Null9 has no match for, so that nobody finds out later.

![Moving in, in all its states](desktop-move-in-states.png)

- **During a call** these pages leave mute, deafen, leave and "Encrypted" in view, as the map asks for every page.
- **All or nothing.** After a broken connection the answer may be lost, and not the request. So the app says to look before
  trying again, so that nothing is made twice.
- **Reading TeamSpeak** takes a while, because it must be asked slowly. A bar shows how far it is.
- **At the end** it offers an invite with a role, for posting in the old place. Nothing is posted there by itself.

![Moving in on Android](android-move-in.png)

**Keyboard and screen reader:** the preview is a list. A screen reader says "Stage, voice channel, was a stage, ticked, 7 of 9". Space
unticks, and the numbers at the bottom are announced once, after the last change.

| From | What |
| --- | --- |
| The app | Reading the template or the TeamSpeak server, on the device |
| The server | Making everything at once, or nothing, and the reason when it refuses |
| | The channels and roles that are there, for names that are taken |

## In the other interfaces

Tasks and timelines open as in the normal view, because "Kept here" is shared by all of them. The welcome page, the invite and moving in
are pages of their own, in the colors of the chosen interface. The message of the day stands where that interface shows the newest message. The command
line gets `/tasks`, `/task`, `/welcome`, `/motd` and `/invite`.

## Beyond the plan

1. **"Hand it back"** works for people who may read but not write.
2. **"Your tasks"** is a tab of "Catch up", so that no new button is needed.
3. **Null9 explains an all black screenshot** and what helps.
4. **The timeline** is a tab of "Kept here", and stands in no other channel.
5. **"Broken now"** is a heading above the channels, only while something is open.
6. **Posting a write-up** says when more people will read it than could see the channel.
7. **The message of the day** waits until a call is over.
8. **Opening an invite** asks before the app contacts a server.
9. **An invite shows only the address** of its server before that.
10. **A used code goes away** while its window is open.
11. **Moving in ends with an invite** that gives a role.
12. **The preview is one list,** not two side by side as in the plan. Most names stay the same, and the lines below a name say what doesn't.
13. **Moving in doesn't ask who gets full rights,** though the plan says so. Not asking is safer, and the owner can give them in a moment.
