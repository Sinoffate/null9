# Everyday tools, and moving a server

Eight features that the project owner picked on 30 December 2026. They follow the plans for [chat and hosting](chat-and-hosting.md) and for
[the host and tools](host-and-tools.md), and the same rules hold. **The owner approved all eight on 31 December 2026. Of these, [moving the server](../move-server.md) is built.**

| Group | Feature | Size | Needs first | Issues |
| --- | --- | --- | --- | --- |
| **Every day** | [Long pastes become a file](#long-pastes-become-a-file) | Small | Nothing | [#838](https://github.com/Sinoffate/null9/issues/838) |
| | [Mark what was decided](#mark-what-was-decided) | Small | Nothing | [#839](https://github.com/Sinoffate/null9/issues/839), [#840](https://github.com/Sinoffate/null9/issues/840) |
| | [Find a time](#find-a-time) | Medium | [Events](https://github.com/Sinoffate/null9/issues/552) and [times for everyone](https://github.com/Sinoffate/null9/issues/606) | [#841](https://github.com/Sinoffate/null9/issues/841), [#842](https://github.com/Sinoffate/null9/issues/842) |
| **Work together** | [Forms for a channel](#forms-for-a-channel) | Medium | Nothing | [#843](https://github.com/Sinoffate/null9/issues/843), [#844](https://github.com/Sinoffate/null9/issues/844) |
| | [Take a channel with you](#take-a-channel-with-you) | Medium | A trial of the pages in three browsers | [#845](https://github.com/Sinoffate/null9/issues/845) |
| | [Find words inside pictures](#find-words-inside-pictures) | Large | A trial of two libraries | [#846](https://github.com/Sinoffate/null9/issues/846) |
| **A safe home** | [Try an update first](#try-an-update-first) | Medium for step 1, large for step 2 | A security design for step 2 | [#847](https://github.com/Sinoffate/null9/issues/847), [#848](https://github.com/Sinoffate/null9/issues/848) |
| | [Move the server to another machine](#move-the-server-to-another-machine) | Medium | A security design, and [taking over with a spare](https://github.com/Sinoffate/null9/issues/745) | [#848](https://github.com/Sinoffate/null9/issues/848) |

The screens for all of them are in [#836](https://github.com/Sinoffate/null9/issues/836). The order: the first two and step 1 of "Try an update first" can start at once. The others follow as soon as what they need is there. In the app, all of it stays behind the switch for
[what comes after 0.5.0](https://github.com/Sinoffate/null9/issues/603) until 0.5.0 is out.

## Long pastes become a file

**Done when:** a log of 3,000 lines is one tidy box in the channel, and a link leads to line 1,204 of it.

- **What it does:** a paste of more than 25 lines or 2,000 characters becomes a text file at the message box. "Keep it as text" undoes that with one press, if it fits into a message.
- **In the channel** the file shows its name, its size, and the first 10 lines with numbers. A press opens all of it, with numbers, a search and "Copy". Pressing a line number copies a link to it for this message.
- **The name** can be changed before sending. Null9 suggests `paste.txt`, or an ending that fits if the text starts like a known kind, such as JSON.
- **Every text file gets the same preview,** not only a paste. Only up to 1 MB of it is loaded.
- **It is someone else's text.** The preview shows it as it is: no links to press, nothing runs, and signs that hide or turn text show as a mark.
- **Without the right to attach files,** a paste stays text, and the app says when it is too long.
- **An older app** shows an ordinary file. Private messages work the same, sealed as always.
- **Left out:** changing a file in Null9, and finding words inside of files.

## Mark what was decided

**Done when:** someone who was away finds in ten seconds what the group agreed on, and why.

- **What it does:** "Mark as decided" in the menu of a message, in the group "Keep". The message gets a sign, and stands in a tab "Decisions" in "Kept here", the newest first.
- **One line of your own** can say what was decided, such as "We play on Fridays", because the message itself is often just "ok, let's do that".
- **A press leads back** to the message, with the talk before it.
- **"This replaces"** names an older decision. That one stays in the list, crossed out, with a link to the new one.
- **Who may:** everyone who may write in the channel. The entry says who marked it and when. That person and people who may delete messages of others can take it off.
- **If the message is deleted,** its words go from the list, by the same rule as for [tasks](chat-and-hosting.md#turn-a-message-into-a-task). The person's own line stays if it doesn't repeat them.
- **Nobody is notified.** The people in the channel see the sign.
- **Left out:** voting, which [polls](https://github.com/Sinoffate/null9/issues/477) do, and private messages at first.

## Find a time

**Done when:** six people in three time zones find an evening without writing a single "I can't on Tuesday".

- **What it does:** someone picks up to 14 days and the hours to choose from, such as 18:00 to 24:00. Each person marks when they are free by dragging over a grid, in their own time zone. Colors and numbers show which half hours suit most.
- **Three kinds of answer:** free, "if need be", and not free. Whoever didn't answer is listed by name, so that silence doesn't look like a no.
- **"Plan it"** at a good time makes an [event](https://github.com/Sinoffate/null9/issues/552) with the title and the people who can. They get its reminder.
- **Not the same as the [game night vote](game-nights.md#game-night-vote).** There someone offers up to 10 fixed times and games. Here nobody knows a time yet. The vote gets a button that leads here.
- **Everyone who sees the channel sees the answers,** and the app says so before the first one. Nothing is read from a calendar.
- **On a phone** the days stand below each other, and a press marks an hour.
- **With a screen reader** it is a list of days and hours with three choices each.
- **What is kept:** answers go a week after the last day, and when the person leaves or deletes their account.
- **An older app** shows a plain message that says to update.
- **Left out:** asking the same every week, and links to other calendars.

## Forms for a channel

**Done when:** a bug report in Null9's own channel always has the version, the steps and what was expected.

- **What it does:** someone who may change a channel gives it a form, with up to 10 fields: one line, several lines, a choice from a list, yes or no, or a file. Each has a name, a hint, and "has to be filled in".
- **"Fill in the form"** stands above the message box. Two are ready to use: a bug report and a request.
- **The result is a message** with the fields in order, and people answer in its thread. It is stored with the names that the fields had then, so a later change of the form doesn't touch it.
- **"Only with the form"** is a choice for the channel: then a new message needs the form, and threads stay free. The server checks both this and the fields that have to be filled in.
- **What was typed stays** on the device if the window is closed.
- **The form is no secret.** It asks everyone who fills it in to put no passwords there, because everyone in the channel reads the answers.
- **An older app** shows the fields as ordinary text. In a channel that takes only the form, it is told to update.
- **A channel has up to 3 forms.** The log says who changed one.
- **Left out:** forms for people outside the server, answers that only some people see, and sending the result on to GitHub. That can follow with [step 6](../roadmap.md).

## Take a channel with you

**Done when:** a channel of 20,000 messages with 500 pictures opens on a computer that never had Null9.

- **What it does:** "Save a copy" in the settings of a channel makes a folder with pages for any browser: messages by month, threads, names, pictures, files, pins and decisions. A search over the pages is the browser's own.
- **It is made on the person's device,** with what that person can read, and lands where they choose. The server makes no file.
- **First it says** how many messages and how much space, and lets the person pick a time span and leave out large files. It can be stopped and goes on later.
- **The pages are harmless:** no scripts, nothing from the internet, and all text is shown as text. Pictures, sound and video show if the app knows their kind by their content. Every other shared file gets `.saved` added to its name, so that a double click runs nothing.
- **Who may:** a new permission, at first only for the owner and administrators. The channel first says "Ann saved a copy of this channel", and so does the log. Only then does the app save.
- **That is a promise of our app, not a lock.** Whoever can read a channel can also copy it by hand or with a changed app. The screen for the permission says so.
- **What is deleted later stays in the copy.** The app says that before. [Spoilers](chat-and-hosting.md#spoilers) stay covered. The first page says who made it and when.
- **Not the same as [a copy of a person's own data](https://github.com/Sinoffate/null9/issues/170),** which holds nothing by others.
- **Left out:** private messages at first, reading a copy back in, and copies by schedule. [Backups](host-and-tools.md#backups-that-test-themselves) are for that.

## Find words inside pictures

**Done when:** a search for an error text finds the screenshot from last month that shows it.

- **What it does:** while someone adds a picture, their own device reads the words in it. Search then finds the picture, marked "Found in a picture".
- **Exactly the picture that is sent is read,** after marking up. What someone covered up isn't in the text.
- **The person sees them before sending,** under "Words in this picture", and takes them out with one press. That matters, because a password in a screenshot can now be found by a search. A setting turns it off for good.
- **The words go with the picture.** In a channel the server gets them, as it gets the picture. In a private message they are inside the sealed message, and only the devices of these people search them.
- **They are only for search and screen readers,** and never notify anyone, become a link or go to [the host's AI](host-and-tools.md#ask-your-own-ai). Machines misread, and a changed app could send other words, so a search always shows the picture itself. A hidden [spoiler](chat-and-hosting.md#spoilers) stays hidden in the results.
- **A screen reader** can read them out as "Words in this picture".
- **It must not slow down sending.** If reading takes longer than 3 seconds, the picture goes without.
- **They go with the picture** when it is deleted.
- **Nothing is asked from the internet.** The parts for reading come with the app, or once as a signed download like the noise remover's.
- **Which library is open,** so a trial comes first, with 100 screenshots of games, logs and chats, on Windows, Linux and a middling Android phone:

| Library | For it | Against it |
| --- | --- | --- |
| [ocrs](https://github.com/robertknight/ocrs) | Rust. MIT or Apache 2.0. Version 0.14 is from November 2026 | It calls itself an early preview and knows only Latin letters. The terms of its models need a check |
| [Tesseract](https://github.com/tesseract-ocr/tesseract) | Apache 2.0, more than 100 languages, looked after for many years. The data for English is 4 MB | C++, so it needs care with strangers' pictures. Made for printed pages more than for screens |

- **Not taken:** the one in Windows, because Microsoft [says](https://learn.microsoft.com/en-us/answers/questions/4354/is-the-ocr-api-supported-from-win32-applications-w) that it needs a kind of
  packaging that Null9 doesn't use, and anything that sends pictures to a company.
- **If neither finds at least 8 of 10 words** in the trial, we would rather not build it.
- **Left out:** pictures from before, videos, handwriting, and finding things or people in pictures.

## Try an update first

**Done when:** a version that can't start on this server's data is found before anyone is sent away.

### Step 1: does it start?

- **What it does:** before an update from the app stops anything, the new version starts on a copy of the database, out of sight. If it doesn't, the update ends there, and nobody noticed anything.
- **Why first:** today the server learns that only after it went away, and then goes back. Going back works, but everyone is thrown out for it.
- **It says how long** the change of the database took on the copy, so the notice about the restart can say how long the server will be away.
- **It uses what the [weekly test of backups](../self-hosting.md#back-up-every-night) already does:** a database of its own, without network and without the server's real keys, thrown away afterwards.
- **It needs room** for a second copy of the database. If there isn't enough, the app says so and asks whether to go on without the test.
- **The [helper](../decisions/0012-server-updates-from-the-app.md) does it,** with the signed version only. So a host has to turn the helper on again once to get this. For updates by hand there is a command.

### Step 2: look around

- **What it does:** "Try it first" keeps that copy running for two hours. The host opens it in the app, in a frame that says "This is a copy", and looks around in the channels and settings.
- **Nobody signs in to the copy.** The host confirms on the real server, with password and second step as for an update, and the app asks through the real server all the time. The copy shows only what that person may see there.
- **It can only be read,** and has no sign-ins, private messages or calls in it. It does nothing to the outside: no notices to phones, no feeds, no AI, no links to other servers.
- **"Switch over"** is an ordinary update of the real server. The copy is thrown away.
- **It never stands on the internet.** The copy has no network, and only the real server reaches it. The [security design](../look-around.md) says how.
- **If step 1 turns out to be enough,** we would stop there and ask the owner.

**Left out:** trying a version that isn't signed, and members trying it too.

## Move the server to another machine

**Done when:** a group's server stands on another machine within an hour, with the same address, and nobody had to sign in again.

- **What it does:** one command on the new machine gets it ready, one on the old machine packs everything into one locked file, and one on the new machine opens it. Then the address is pointed to the new machine.
- **What is in it:** the database, shared files, settings, and the keys that sign-ins and authenticator apps depend on. The keys of calls stay out, and calls end.
- **The lock:** [age](https://github.com/FiloSottile/age), a format for locked files that others look after. There is no password to lose: the new machine makes a key, and the file is locked for that machine alone. Both show a short check to compare. The key is deleted once the move worked, so an old file opens nowhere. A file older than a day is refused, or than up to 7 days if the host chose that for a large server.
- **The old server stops before it packs,** and stays off. Otherwise people would write on both, and someone who was removed on one could still be in on the other. The command says how long it will take before it stops anything.
- **It can't come back by accident,** such as after a power cut. The new one counts as a planned takeover, as with a [spare server](../spare-server.md), and the old one keeps the signed record of it. The Null9 server checks that itself. That is why this waits for it.
- **Changed your mind?** One command turns the old server on again, as long as the new one was never opened.
- **Only on the machines,** never in the app. Otherwise someone who takes over an administrator's account could carry everything away.
- **The same address** means that apps find it by themselves. With a new address, people type it once, and [security keys](../security-model.md#security-keys) have to be added again, because they are bound to the name.
- **Another kind of processor is fine,** and so is a newer version of Null9 on the new machine. An older one is refused.
- **It checks before it trusts:** every file has a checksum, and the new server starts only when all is there. Until then the old one can be turned on again.
- **The guide has the steps** for Ubuntu and Unraid, from the first command to erasing the old machine, and what to do with the file afterwards.
- **Not the same as a [spare server](chat-and-hosting.md#a-spare-server).** That one follows all the time and needs both machines at once. Someone who has one doesn't need the file: the new machine becomes a spare and takes over. So the command refuses while there is one. The two share their list of what may be copied.
- **Left out:** moving only one group out of a server with several.

## What needs a security design

`security-engineer` looked at this plan early, and wrote a design for [moving a server](../move-server.md) and one for
[looking around in a copy](../look-around.md). Where they say more than this page, they count. For the other two that touch
private data, saving a channel and words in pictures, the rules above are enough.

## Choices that the owner may want to change

1. Everyone who may write can mark a decision.
2. Answers in "Find a time" have names, and everyone in the channel sees them.
3. Saving a channel needs a permission, and the channel is told.
4. Words in pictures are read by default, with a setting to turn it off.
5. Trying an update comes in two steps, and the second only if it is still wanted.

**Nothing was tried yet.** Facts about other products come from the pages linked here, read on 30 December 2026.
