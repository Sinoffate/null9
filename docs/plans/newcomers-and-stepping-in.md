# Better chats, easier starts, and a server that goes on

Thirteen features that the project owner picked from the feature list. They follow the plans for [chat and hosting](chat-and-hosting.md), [the host and
tools](host-and-tools.md) and [everyday tools](everyday-tools-and-moving.md), and the same rules hold. **The owner asked for the tour first, on 1 January 2027, to help bring in testers ([#949](https://github.com/Sinoffate/null9/issues/949)). They approved the other twelve the same day.** [The tour](#a-short-first-tour) and [short commands](#your-own-short-commands) are built, and so is the server's part of [seeing it as someone else](#see-it-as-someone-else).

| Group | Feature | Size | Needs first | Issues |
| --- | --- | --- | --- | --- |
| **Better chats** | [Your own short commands](#your-own-short-commands) | Small | Nothing | [#963](https://github.com/Sinoffate/null9/issues/963) |
| | [What was changed](#what-was-changed) | Small | Nothing | [#984](https://github.com/Sinoffate/null9/issues/984) |
| | [Tables in messages](#tables-in-messages) | Medium | [Long pastes](https://github.com/Sinoffate/null9/issues/838), for large tables | [#965](https://github.com/Sinoffate/null9/issues/965) |
| | [Who knows about this?](#who-knows-about-this) | Small | Nothing | [#966](https://github.com/Sinoffate/null9/issues/966) |
| | [Come back to this later](#come-back-to-this-later) | Small | Nothing | [#967](https://github.com/Sinoffate/null9/issues/967) |
| | [New version of a file](#new-version-of-a-file) | Medium | Nothing. Better after [clearing old files](https://github.com/Sinoffate/null9/issues/609) | [#968](https://github.com/Sinoffate/null9/issues/968) |
| | [Suggestion box](#suggestion-box) | Small | Nothing. Better after [forms](https://github.com/Sinoffate/null9/issues/843) | [#969](https://github.com/Sinoffate/null9/issues/969) |
| **Easier starts** | [Check my setup](#check-my-setup) | Medium | Nothing for the command. The page needs the [private room for tests](https://github.com/Sinoffate/null9/pull/861) | [#960](https://github.com/Sinoffate/null9/issues/960), [#962](https://github.com/Sinoffate/null9/issues/962) |
| | [Ready-made servers](#ready-made-servers) | Small | The preview from [moving in](https://github.com/Sinoffate/null9/issues/614) | [#970](https://github.com/Sinoffate/null9/issues/970) |
| | [See it as someone else](#see-it-as-someone-else) | Small | Nothing. Half of it is there already | [#964](https://github.com/Sinoffate/null9/issues/964) |
| | [A short first tour](#a-short-first-tour) | Small | Nothing. Better after the [welcome page](https://github.com/Sinoffate/null9/issues/615) | [#949](https://github.com/Sinoffate/null9/issues/949) |
| **It goes on** | [Works when the internet doesn't](#works-when-the-internet-doesnt) | Medium | [The trial](https://github.com/Sinoffate/null9/issues/971), which says yes | [#1120](https://github.com/Sinoffate/null9/issues/1120), [#1121](https://github.com/Sinoffate/null9/issues/1121), [#1122](https://github.com/Sinoffate/null9/issues/1122) |
| | [Someone who can step in](#someone-who-can-step-in) | Medium | [The security design](../stepping-in.md), which is done | [#1002](https://github.com/Sinoffate/null9/issues/1002), [#1003](https://github.com/Sinoffate/null9/issues/1003), [#1004](https://github.com/Sinoffate/null9/issues/1004) |

The screens are in [#961](https://github.com/Sinoffate/null9/issues/961). The order: the command for "Check my setup", short commands, "See it as someone else" and the trial for working without the internet can start at once, in this order. The screens for the twelve come next, and the rest follows them. In the app, all but the tour and "Check my setup"
stays behind the switch for [what comes after 0.5.0](https://github.com/Sinoffate/null9/issues/603) until 0.5.0 is out.

## Your own short commands

**Done when:** `/rules` puts a text of ten lines into the message box, on every device of that person.

- **What it does:** you save a text under a short word. Type `/` and the word, and the text stands in the message box. Nothing is sent before you press "Send", so you can still change it.
- **Saving one** works from the menu of your own message or in the settings, under "You". Typing `/` shows yours below Null9's own commands.
- **Null9's own commands win.** A word that Null9 uses can't be taken. If a later version brings a command with the same word, yours stays and gets a mark that asks for a new word.
- **A place for the cursor:** one mark in the text says where you go on typing, such as after "Hello".
- **On all your devices,** through the [settings that they share](../security-model.md#settings-on-all-devices). So the host could read them, and the app says to keep no passwords there. If a new
  device has the same word with another text, both stay, such as `/rules` and `/rules-2`.
- **Up to 50,** each as long as a message. In a channel the usual rules count, so a text can't mention anyone whom you couldn't mention yourself.
- **From the menu of a private message** nothing can be saved, because the host could read it then.
- **Left out:** commands that everyone on a server shares, and ones that do something, such as giving a role.

## What was changed

**Done when:** a press on "edited" shows what a message said before, and a host who doesn't want that turns it off.

- **What it does:** "edited" becomes a button. It opens the earlier texts with their times, the newest first, with what came and went marked by more than color.
- **Who sees it:** everyone who can read the message now. Nobody else, also not by way of a reply, a pin or a task, and they don't learn how many changes there were. The server checks it at each look.
- **Typing mistakes stay private.** A change within the first minute after sending leaves no earlier text.
- **You can take an earlier text out,** because the reason for a change is sometimes a password. Moderators can too. "An earlier text was removed" stays in its place.
- **The app says so before your first change:** "Others can see what it said before."
- **Only from now on.** The server never kept earlier texts, so older changes show nothing.
- **Deleting a message deletes all its earlier texts,** and so does deleting the account. The page on [children's privacy](../childrens-privacy.md) says it.
- **The switch** is with the rules for messages, for the whole server. Turning it off deletes all earlier texts at once, after a question.
- **Not in** search, notifications, reading aloud, the [host's AI](../own-ai.md) or a [saved copy of a channel](everyday-tools-and-moving.md#take-a-channel-with-you).
- **The last 20** of each message are kept. Files that were taken out of a message don't come back.
- **Private messages are left out.** They are sealed, and keeping earlier texts of them on the server would undo that.

## Tables in messages

**Done when:** twelve rows from a spreadsheet stand as a table in the channel, and a press on a heading sorts them.

- **What it does:** a paste from LibreOffice, Excel or a web page becomes a table at the message box. "Keep it as text" undoes it.
- **Typing one** works with lines such as `| Name | Points |`, which many people know from GitHub.
- **Sorting** is a press on a heading: up, down, and back to how it was sent. Only you see it sorted. Numbers sort as numbers.
- **It travels as that text,** so nothing changes on the server, and private messages have it too. An older app shows the lines with the bars, which people can still read.
- **Up to 12 columns and 50 rows,** and as long as a message may be. A larger one becomes a file, like a [long paste](everyday-tools-and-moving.md#long-pastes-become-a-file), and its preview is a table too.
- **Wide tables** scroll sideways in their own box, and never make the channel wider. On a phone the first column stays in sight.
- **"Copy as a table"** puts it back into a spreadsheet. A cell that would start a formula there gets a mark in front, so that someone else's message never calculates or opens anything on your computer.
- **Formatting, links and mentions** work in cells. A table that is made to be slow to draw shows as text, as with other messages.
- **With a screen reader** it is a real table, with the heading of each cell.
- **Left out:** calculating, merging cells, and changing a table together.

## Who knows about this?

**Done when:** someone with a broken microphone finds the two people who know about sound, without asking everyone.

- **What it does:** you write up to 10 things that you can help with into your profile, such as "sound under Linux" or "raid leading". On the page "People", the search finds them, and a tab "Can help" has all of them with who is there now.
- **In the message box,** `/whoknows sound` shows the same people, and puts the names that you pick into your message. Each of them has to be able to see that channel.
- **Only what people wrote themselves.** Null9 never guesses it from messages or games.
- **For each server on its own.** Your work group doesn't see what you know about games.
- **"Not now"** takes you off the list for as long as you want, and "do not disturb" shows next to your name.
- **The same words:** while you type, the app offers what others on this server wrote already, so that there aren't five names for one thing.
- **It's someone else's text:** up to 40 characters, no links, and moderators can take one off.
- **The server keeps it** until you take it out, leave the server or delete your account.
- **Left out:** points, thanks and rankings. People would collect them.

The [server part](../server-api.md#who-can-help-with-what) is built. The app part waits for its screens.

## Come back to this later

**Done when:** someone reads a question on the phone at the bus stop, and answers it in the evening without searching.

**The server's part is built.** [For later](../server-api.md#for-later) and "Marking as unread" under [Messages](../server-api.md#messages) say how it works.

- **"Mark as unread"** in the menu of a message: the channel shows as unread from there on, on all your devices.
- **"Keep for later"** in the same menu, in the group "Keep": the message goes on a list that only you see, a tab "For later" in "Catch up". A press leads back to it, and "Done" takes it off.
- **This is "Save for me"** from step 6 of the [roadmap](../roadmap.md), which comes earlier this way. Reminders at a time stay there.
- **Nobody learns of it,** also not the person who wrote the message. The host could find it in the database, as with how far you have read.
- **The server keeps only which message,** not its words. If it is deleted, or you can't see the channel any more, it goes from the list.
- **Up to 200,** and the oldest are not thrown away by themselves: the app says when it is full.
- **In private messages** both work, and stay on the device at first, because the server must not learn which message matters to you.
- **Left out:** folders and labels.

## New version of a file

**Done when:** the plan for the raid is changed three times, and everyone who opens the old message gets the newest one.

- **What it does:** "New version" in the menu of your own file, or dropping a file with the same name on it. The message then shows the newest one, with "Version 3". A press on that lists the older ones, with their times, to open or save.
- **Nothing is swapped in secret.** A line in the channel says "Ann put in version 3 of plan.pdf" and leads to it. Otherwise someone could exchange a file that others already trust.
- **Who may:** only the person who sent the file, and only while they may send files there.
- **The new one is a file like any other:** the same limits for its size, and the same rule that Null9 opens nothing by itself.
- **Older ones take up space** and count as yours. The last 10 are kept. You can delete single ones, and clearing old files starts with them.
- **Deleting the message** deletes all versions.
- **What was made from a file stays as it was,** such as a picture on the photo wall.
- **An older app** shows the newest one without the list.
- **Left out:** several people changing one file, showing what is different between two versions, and private messages at first.

## Suggestion box

**Done when:** members see which of their ideas the group wants most, and what became of them.

- **What it does:** someone who may change a text channel turns on "Suggestion box" for it. Each new message there is a suggestion, with a title and a few words. Talking about it happens in its thread.
- **Voting** is one press, "I want this too", and a second press takes it back. Everyone sees how many, and who, as with [polls](https://github.com/Sinoffate/null9/issues/477).
- **Sorted** by votes, or the newest first.
- **What became of it:** people who may delete messages of others set "Planned", "Done" or "Not now", with a line that says why. The person who suggested it gets a notice. What is done or not planned moves below.
- **The server checks both:** one vote for each person, and only people who see the channel.
- **Votes go** when someone takes them back, leaves the server or deletes their account.
- **An older app** shows ordinary messages.
- **Left out:** votes that nobody can see, votes against, and sending a suggestion on to GitHub.

## Check my setup

**Done when:** a new host who forgot one port in the router reads which one, and what to press.

- **Why two parts:** most trouble comes before the app can connect at all. So the first part is a command on the machine, and the second a page in the app.
- **The command,** `deploy/check.sh`, looks at what it can see from inside: Docker and its version, whether the name points to this machine, the certificate and how long it lasts, whether something else uses the ports, free space, memory, and whether all parts of Null9 run. `setup.sh` names it at the end.
- **The page,** "Check my setup" under "Health", tests from outside what the machine can't see of itself: the address, the certificate, and whether voice gets through on each of the ports in the [guide](../self-hosting.md#what-you-need), with a call of a few seconds that nobody else is in.
- **It has to come from outside.** In the same house, a test says little about the router. Then the page says so, and asks you to open it on a phone with Wi-Fi turned off. We use no company's test page for it.
- **Upload:** the server sends the app 10 MB and says how fast it went, "at least 38 Mbit/s", and for how many viewers of a stream that is enough. The phone's own connection can be the limit, and it says that too.
- **Each line** is fine, worth a look, or broken, in words and not only in color. What is broken has one sentence on what to do, and a link to the place in the guide.
- **Common traps by name:** an address that the internet provider shares between customers, a proxy in front that doesn't pass on live connections, a router that can't reach itself from inside.
- **"Copy for help"** gives the result without names, addresses or keys, so that it can be posted.
- **Only for accounts that can host,** and the app tests only the server that it is connected to. So nobody can use it to look at other machines.
- **It changes nothing** on the machine or the router.
- **Not behind the switch** for later features, because new hosts need it now.
- **Left out:** opening ports by itself, and testing all the time. [Warnings about the machine](https://github.com/Sinoffate/null9/issues/617) do that.

## Ready-made servers

**Done when:** a new server for a gaming group has fitting channels and roles in a minute, and nobody had to read about permissions.

- **What it does:** "Add a server" asks what it is for. Each choice shows all channels and roles first, and each can be renamed or unticked before anything is made.

| For | Channels | Roles |
| --- | --- | --- |
| **Gaming** | Welcome, chat, looking for players, clips, two voice channels, and one to be away in | Moderator, Member |
| **A project** | Welcome, chat, questions, decisions, finished work, a voice channel for meetings and one for working quietly | Lead, Member, Visitor, who sees only the first three |
| **A family** | Chat, photos, shopping, one voice channel | Parent, Child, who can't make invites or delete messages of others |
| **Empty** | One for text and one for voice, as today | None |

- **Almost nothing new on the server.** It only takes one more word for where things come from, so that
  its log doesn't say "Discord" for a ready-made server. The lists are in the app, and use what [moving in](../server-api.md#moving-in) uses. So all of it is made or nothing, and nobody gets administrator rights by it.
- **No surprises:** each role says in one sentence what it can do and what not.
- **In the language of the app,** and changeable later like any other channel.
- **Left out:** sharing your own server as a pattern, and a place to look for patterns of others.

## See it as someone else

**Done when:** a host sees before saving that "Visitor" could suddenly read the channel for moderators.

**This is there already:** the page of a role has "Preview as Visitor". It lists the channels that the role sees and what it can do in each, as they are saved now. Few people find it, and it doesn't know about changes that aren't saved yet. So two things are new:

- **Before you save:** "See it like this" stands next to "Save" on the page of a role and the permissions of a channel or group. It shows the preview with your changes, and marks what is new and what is gone.
- **In the shape of the app:** the channel list as that role would see it, and for an open channel which buttons are there. A yellow line on top says "You are looking as Visitor", with "Back" always in the same place.
- **It is a picture, not another sign-in.** There are no messages in it, and nothing can be pressed but channels and "Back". It ends by itself when a call needs an answer.
- **Several roles at once** can be ticked, because most people have more than one.
- **What you can't see stays hidden.** The server leaves out channels that you can't see yourself, and the page always says so, as the preview does today.
- **Who may:** the same as today, `explain_access`, and only for roles below one's own.
- **The server's part is built:** [a preview](../server-api.md#seeing-what-permissions-lead-to) takes several roles, and a trial run says what they would see before and after the change. The app's part waits for the screens.
- **Left out:** looking as a certain person in this shape. "Why can they do this?" and the preview for a person stay as they are.

## A short first tour

**Done when:** someone who never used Null9 has found in under a minute where to talk, write and share.

- **What it does:** someone who just made an account sees four small notes that point at real places in the window: the voice channels, the message box, the line "Streams", and the settings. "Share" itself is only there during a call, so that note names both. Each has one sentence and "Next".
- **"Skip"** is on every note but the last, which has "Done", and Escape does the same while the note has the keyboard. It never comes back by itself. "Show the tour" on the page "Updates" in the settings starts it again.
- **It presses nothing.** It joins no call and sends nothing. People can use the app meanwhile: a note goes away when they open a page or join a call, and the next one comes afterwards.
- **Only what is there:** without the right to share, that note is left out.
- **The microphone** is the one thing that newcomers get wrong most often, so the first note offers to test it, with the page that exists.
- **After the [welcome page](chat-and-hosting.md#welcome-page),** not on top of it. Never during a call, and not for guests, who have one call and no time.
- **On a phone** the note about writing points at the first text channel, because the message box is on its own page. The one about sharing comes once Android can share a screen. In the [other interfaces](../design/where-things-go.md#in-the-other-interfaces) the same sentences stand in one window without arrows.
- **With a screen reader** each note is read out and the keyboard is where it points.
- **Only for new people.** Someone who uses Null9 already doesn't get it with an update, and neither does a second device. The device remembers it from the first note on.
- **Nobody counts** who skipped it.
- **Left out:** tours for hosts and for single features. The patch notes tell about new things.

## Works when the internet doesn't

**Done when:** the router loses the internet in the middle of an evening at home, and the call and the chat go on.

- **What goes wrong today:** the server stands in the next room, but the app looks for its name on the internet. Nobody answers there, so it can't even begin. What people say already takes the short way through the home network, once they are connected.
- **What it does:** the host turns on "Works in the home network" with the address and port there, because another web proxy can use other ports at home. The app remembers the server's address there. If the name doesn't answer, it asks whether you are at home, and tries that address after a press. Later it does so by itself, in a network where it reached the server at that address before. A line says "Without internet, within your network".
- **It is still the same server.** The app asks the machine for the certificate of the real name, as always, and sends nothing before that fits. There is no "connect anyway". So another device that took the address gets nothing. An address, remembered or found, is only a hint where to ask.
- **For how long:** until the certificate ends, because a new one needs the internet. Servers with Let's Encrypt have at least three weeks left at any time, if renewing works: from [February 2027](https://letsencrypt.org/2026/10/07/64-day-certs.html) a certificate lasts 64 days and is renewed after about 43. After that the app says why it stops.
- **At a LAN party,** the server's machine has come along and has another address. People type the new one where the app says that it can't reach the server. The certificate has to fit there too. Looking for the server in the network by itself is left out at first: everybody in the network would hear the question, and it doesn't get past a guest Wi-Fi.
- **In a stranger's network** the same address can belong to another device. It gets no sign-in, but would learn the server's name. Many networks use the same addresses, so a fitting address alone never makes the app try.
- **Not together with a [spare server](../spare-server.md) at first.** The spare could take over for the people outside while the home goes on, and both would take new messages. So the host can have one or the other.
- **What members learn:** the address of the server in the home network, such as `192.168.…`. It says little and leads nowhere from outside, but the host's page says it before turning this on. It is off at first.
- **What doesn't work meanwhile:** people outside, new invites by link, previews of links, Plex from outside, updates, game news, and [your own login service](../own-login.md) if it stands elsewhere. Each says so once, and nothing waits in a loop.
- **Messages that couldn't be sent** wait as today. Nobody writes to two servers, so nothing has to be put together afterwards.
- **Windows** says that there is no connection when only the internet is gone. The app must not believe that while the server answers at home, or new calls are refused.
- **Android** is the hard part: it sends apps over mobile data when the Wi-Fi has no internet. Each connection to this server has to choose the Wi-Fi on its own, and the other servers stay on mobile data. That has to hold for the media library too.
- **[The trial](https://github.com/Sinoffate/null9/issues/971#issuecomment-8294870446) says that it works** on Windows and Linux, with calls, sharing and chat, also behind another web proxy. Android was an emulator, so a real phone has to try it first.
- **Without a server at home,** there is nothing to find. For a LAN party with friends who have none, [hosting an evening](../host-an-evening.md) is the answer, if its trial works. Both need every connection to go through one place in the code, so that is built once.
- **Left out:** going on without any server, and bringing together what two halves of a group wrote while they were apart.

## Someone who can step in

**Done when:** the owner of a group is gone for months, and the group still has someone who can give roles, make channels and let people in.

The [security design](../stepping-in.md) has the details. Where it says more than this page, it counts.

- **What it does:** the owner of a server picks one member as stand-in, and how long to wait: 30, 60 or 90 days. The member has to say yes. Both can end it at any time.
- **When the owner hasn't opened Null9 for that long,** the stand-in gets a button "Step in". Then 14 more days begin. The owner gets a notice on every device each few days, and the administrators see that it runs.
- **Opening Null9 is enough to stop it.** The owner sees what happened and doesn't have to press anything. A phone that only waits for messages in a pocket doesn't count as opening.
- **After the 14 days,** the stand-in becomes the owner. Everyone sees a line that says so.
- **If the owner comes back,** they can take the server back for 30 days, with one press and their password. During this time nobody can remove or ban them, and the server can't be deleted or given on. Otherwise they stay a member with their roles.
- **Password and second step** are asked when picking someone, when saying yes, when stepping in and when taking it back. The stand-in has to have a second step. The log has all of it.
- **Nobody is fooled by a clock:** only the time in which the server ran counts, and it starts anew after a restored backup, a move or a takeover by a spare. So on a machine that isn't always on, it takes longer. Until the time is over, the stand-in doesn't learn when the owner was last there.
- **What a stand-in never gets:** the owner's account, password or private messages. Nobody can read those, as before.
- **The machine is something else.** Who owns the server in Null9 can't restart the computer that it runs on. So the host's page gets "If I can't look after it": a page to print, with what runs where, what has to be paid, where the backups are, and the first three commands. It has gaps to fill in by hand, and the app keeps nothing of it. That is a letter for a drawer, and no password belongs into Null9.
- **Accounts that can host** are not passed on by this. Someone with the machine can already [make one](../server-api.md#running-it). A new command there gives a server to another member, for when nobody was picked.
- **Left out:** several stand-ins, voting for a new owner, and stepping in faster in an emergency. An administrator can do nearly everything meanwhile.

## What needs a security review

`security-engineer` [looked at three of these early](https://github.com/Sinoffate/null9/pull/930) and agreed with their rules:

- **What was changed** can be built by them. What is deleted or switched off has to be gone from the database, and not only hidden.
- **Works when the internet doesn't** can be built after its trial. The review looks for two things: the name is checked and never the address, and there is no way around a certificate that doesn't fit.
- **Someone who can step in** needs a short design and a record of the decision first, because ownership is hard to give back. It says above all how the server itself keeps the 30 days, and that the new owner gets no way to the old one's account, keys and private messages.

## Choices that the owner may want to change

1. Votes in a suggestion box show who voted, as polls do.
2. Earlier texts of a message are on at first, a host can turn them off, and authors can take one out.
3. Short commands are for oneself. Nobody shares them with others on the server.
4. Working without the internet is off at first, because members learn the server's address in the home network.
5. A stand-in waits at least 30 days and then 14 more, and the old owner has 30 days to take it back.
6. Stepping in covers the server in Null9, and a printed page covers the machine.

**Nothing was tried yet.** Facts about other products come from the pages linked here, read on 1 January 2027.
