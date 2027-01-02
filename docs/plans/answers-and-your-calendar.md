# Answers to reports, and your own calendar

Seven features that the project owner picked from the feature list. They follow the same rules as the plans for [chat and hosting](chat-and-hosting.md), [the host and tools](host-and-tools.md) and [an easier start](easier-start-and-stickers.md). The first three help people who test Null9, so they come first.

| Group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **For testers** | [Already known problems](#already-known-problems) | Small | [Find a setting, and the help](https://github.com/Sinoffate/null9/pull/1135) |
| | [What became of your report](#what-became-of-your-report) | Medium | [Reports](https://github.com/Sinoffate/null9/pull/1129), and their [pages in the app](https://github.com/Sinoffate/null9/issues/1107) |
| | [Go back one version](#go-back-one-version) | Medium | Nothing |
| **Chats and events** | [Pictures as one set](#pictures-as-one-set) | Small | [Spoilers](https://github.com/Sinoffate/null9/pull/1172), which change the same code |
| | [Events in your own calendar](#events-in-your-own-calendar) | Small | Nothing |
| **Running a server** | [Files on another disk](#files-on-another-disk) | Medium | Nothing |
| **Make it yours** | [Colors from a picture](#colors-from-a-picture) | Small | Nothing |

**The order** is that of the table. "Go back one version" can start at once, and so can the calendar, the files and the colors, if someone is free. The three for testers are not behind the switch for later features, because newcomers would never find them there.

## Already known problems

**Done when:** someone whose stream stutters starts a report, sees that this is known and what helps until then, and doesn't have to write it.

- **What it does:** a list of what we know is broken in the version you have. Each entry says in one to three sentences what happens, on which systems, and what helps until it is fixed.
- **Where:** on the page "Updates", in the help, and while you write a report. There it shows up to three entries that fit your words, and "That's it" ends the report.
- **"I have it too"** sends the host one line with your version and system, if the host takes reports. You see it before it goes.
- **Only what fits you:** an entry about Android doesn't show on Windows. The search of the help finds all of them.
- **Where it comes from:** a file in the app, like the patch notes. Who finds a fault that stays in a version adds it there, and who fixes it moves it to the list of what was fixed. A check makes sure that each entry has an issue number.
- **It is as new as your version.** Nothing is fetched. Test versions come often, so their list is fresh, and the one in a stable version can be older. The page says from which day it is.
- **Nothing that helps an attacker:** a security hole that isn't fixed never goes into the list.
- **Left out:** votes, and a list of every open issue.

## What became of your report

**Done when:** a tester reports a fault, the host passes it on, and after the update that fixes it the tester reads "Fixed in the version you have. Does it work now?"

- **What it does:** "Your reports" shows each report that you sent to the host, with one of these:

| What it says | When |
| --- | --- |
| **Sent** | Nobody opened it yet |
| **Read** | The host opened it |
| **Known** | The host connected it to a known problem or an issue |
| **Fixed in 0.6.0** | The host said so, or the list of fixed faults in your version names the issue |
| **Can't repeat it** | The host couldn't make it happen. They can ask for more |

- **The host may add a line** of up to 300 characters, and you can answer once to each. It isn't a chat.
- **How you hear of it:** a dot beside "Updates", and one line at the next start, once for each report that was fixed. No notification on a phone.
- **"Does it work now?"** has "Yes" and "Still broken". "Yes" stays on your device. The second opens the report again, with your new version in it.
- **Without your name too:** you still see what became of it. The host isn't told who you are, or whether you read the answer. An answer from you goes without your name.
- **Only your own account** gets "Your reports". No page, list or count for the host hints at who sent one.
- **What the host writes is plain text.** An issue is kept as a number only, never as a link that the host typed.
- **Nothing is asked outside.** If the host passed the report on to GitHub, it keeps the number of the issue. The app compares that with the list that came with it, so GitHub never learns who reported what.
- **Gone with the report:** after 90 days, when you take it back, or with your account.
- **Reports that you put on GitHub yourself** or saved as a file aren't in the list. GitHub tells you about the first.
- **Left out:** emails, and a list of who reported the most.

## Go back one version

**Done when:** an update breaks someone's microphone, they press "Go back to 0.6.0-test.14", and two minutes later they are in the call with the old version.

- **What it does:** after an update, the page "Updates" has "Go back to" with the version that you had before. It says what you lose, asks what was wrong, and restarts the app.
- **It works without a connection,** because the app keeps the file of that one version. That takes about as much space as a download, and can be turned off.
- **For 14 days** after the update. Then the file is deleted.
- **After going back** the app doesn't offer the version that you left again, only newer ones.
- **If Null9 no longer starts** after an update, an entry "Null9, go back one version" in the start menu opens only this question, with the same checks. Where even that fails, the guide shows how to do it by hand.

| System | What happens |
| --- | --- |
| **Windows, Linux** | One button, as above |
| **Android** | Android refuses an older version over a newer one. The app says so, and shows how to do it by hand: link another device, remove the app, and install the older one. Otherwise private messages on that phone are lost |
| **Installed with winget, Arch or F-Droid** | The button is missing. The page names the way there |

- **"As long as it is still safe to use":** each version has a number for the oldest version that may still be used. If a hole is closed, the number goes up, and the app says "That version has a known hole" in place of the button. The app remembers the highest number that it has seen. If that memory is missing or was changed, there is no way back at all.
- **Checked twice:** the signed list and the file are checked when you update, and again in full when you go back. Only the version that ran on this device before counts, and only a press by you starts it. So nobody can talk the app into an old one.
- **Your data stays readable:** a version that changes how keys or messages are stored writes that down on the device. Then there is no way back past it, also without a connection, and the question before the update says that first.
- **A server can be too new or too old** for a version. The app checks that before it goes back, where it has a connection.
- **It starts with the second version that has it,** because the first has nothing to go back to.
- **A record** in `docs/decisions/` says why this is an exception to [0006](../decisions/0006-signed-updates.md), which never installs an older version.
- **Left out:** choosing any old version, and going back by itself. Servers have their own way, in the [guide for hosts](../self-hosting.md).

## Pictures as one set

**Done when:** ten screenshots in one message take the space of one large picture, and someone flips through all of them with the arrow keys.

- **What it does:** two or more pictures in one message stand together as a tidy group. Two are side by side, three and four fill a square, and from five on the fourth says "+6".
- **Opening one** shows it large, with "3 of 10", arrows at the sides, a row of small ones below, the arrow keys, and swiping on a phone.
- **One message holds up to 10 files,** as today. More make several messages, and the app says so before you send.
- **The order** is the one in which you added them, and you can drag them before sending.
- **"Save all"** puts them into a folder that you choose.
- **Other files** in the same message stay below the group, each as it is now.
- **What counts for one picture still counts:** a cleared one leaves a grey place, a spoiler stays covered in the group and while flipping, and the words in a picture stay with it. Loading pictures only when you press works as before.
- **Everywhere:** in channels, threads and private messages. The app does it alone, so old messages get it too, and an older app shows them one below the other.
- **With a screen reader** it reads "Group of 10 pictures", and each can be reached.
- **Left out:** albums with a name, and putting messages that were sent one by one together.

## Events in your own calendar

**Done when:** someone says yes to Friday's game night, and it stands in their phone's calendar. When it moves to Saturday, it moves there too.

There are two ways, and the first needs no address at all.

| Way | What it does | Good to know |
| --- | --- | --- |
| **Add this one** | A button on the event. Android opens its calendar with everything filled in, and a computer gets a small calendar file | It doesn't change when the event does. The app says so, and offers it again after a change |
| **Keep them all there** | An address of your own, which you give your calendar once. It then looks there by itself | Off until you turn it on |

- **What is in it:** only events that you said yes to, and that you can still see. Each has its title, the times, the channel's name, and a link that opens it in Null9. Not who comes, and not the description.
- **One address for each server,** because each server knows only its own events.
- **Whoever has the address can read it.** The app says that before it shows it: a calendar in the cloud, such as Google's or Microsoft's, then reads your events on its own computers. "Only say 'Null9 event'" leaves out the title and the channel.
- **It can be taken back:** "Make a new address" ends the old one at once. So does leaving the server, signing out everywhere, or 60 days in which no calendar looked.
- **How the server keeps it:** only as a hash, never in a log, and it opens nothing but this list. A wrong address and an old one get the same answer, and guessing is slowed down.
- **Checked each time a calendar looks:** whether you still said yes, and still see the channel. In doubt the event is left out.
- **A title can't smuggle anything in.** Someone else writes the titles, so each is made harmless as the [calendar format](https://www.rfc-editor.org/rfc/rfc5545) says. Tests try titles that want to add lines or whole events.
- **A proxy in front of the server** may write addresses into its own log. The guide shows how to stop that.
- **It can be late.** Your calendar decides how often it looks. Outlook does it [about every 3 hours](https://support.microsoft.com/en-us/office/import-or-subscribe-to-a-calendar-in-outlook-com-or-outlook-on-the-web-cff1429c-5af6-41ec-a5b4-74f2c278e98c), and Google's [often only once or twice a day](https://usecarly.com/blog/google-calendar-ics-refresh-rate/). Reminders in Null9 are always on time.
- **Google's calendar takes an address [only on a computer](https://support.google.com/calendar/answer/37100?hl=en&co=GENIE.Platform%3DDesktop),** and then shows it on the phone too. The app says that.
- **The server must be reachable** from where the calendar looks. Google and Microsoft can't reach one that is only in your home network or a private network. A calendar program on your own computer can.
- **Called off** shows as called off, and is gone after a day.
- **The host can turn the addresses off** for the whole server.
- **Left out:** Null9 reading your calendar, saying yes from there, and planned streams that you only follow.

## Files on another disk

**Done when:** a host with a full fast disk runs one command, all pictures are on the second disk, and the nightly backup still has every one of them.

- **What it does:** `./files.sh move-to /mnt/bigdisk` moves the shared pictures and files there. The database, the keys and the settings stay where they are. `./files.sh move-back` undoes it.
- **How long the server is away:** a few minutes. Most is copied while it runs, and then the rest. Nothing is deleted in the old place until every file was compared, and the command asks first.
- **Checks before it starts:** enough space, a disk that can keep others out, and how fast it is. It warns about a slow one.
- **When the disk is missing:** the server starts anyway. People write and talk as usual, files say "Not there right now", and sending one says why. "Health" tells the host. Nothing is written into the empty folder, and no file counts as lost.
- **How it knows:** a small file with a random mark of this server, which is no secret, lies on the disk. Without it, or with another one, the disk counts as missing. The server looks again while it runs, and files come back when the disk does.
- **Never half here and half there:** if the disk fails while something is written or moved, that stops. The server doesn't go on in the old place.
- **Only the server's own user can read the files,** and nothing is written outside the chosen folder.
- **A network drive is trusted like the server's own disk.** The files aren't locked there, so the guide and the [security model](../security-model.md) say to protect the drive and the way to it. They also say that a drive put back to an older state shows old files.
- **Backups, moving, the spare server and clearing old files** use the new place too. A backup on the same disk as the files gets the warning that it gets today. A night without the disk fails loudly and doesn't replace a good backup.
- **Unraid** has its own lines in the guide, as for backups.
- **Left out:** storage in the cloud, several disks at once, and sorting files by age. The database on a network drive stays out for good, because that can break it.

## Colors from a picture

**Done when:** someone picks a photo of a sunset, gets three themes that go with it, and every text in them can be read.

- **What it does:** "From a picture" in "Make a theme". It shows three suggestions, a dark one, a light one and a bolder one, in a small preview of the app.
- **Always readable:** the colors go through the same rules as in every theme of your own. A color that would be too close to the text is moved until it isn't. A test tries it with odd pictures: all white, all black, one single color, and very bright ones.
- **You go on from there:** a press opens the suggestion in the theme editor, where each color can be changed.
- **The picture itself** can also go behind the messages, if you want. That is off at first.
- **Also from a picture in a chat,** in its menu.
- **On your device only.** Nothing is sent, and the picture isn't kept. A theme that you share holds its colors, and the picture only if you put it in.
- **Gray pictures** give quiet themes. The app doesn't make up a color.
- **Left out:** a theme that changes with each song or game, and a model that reads the picture.

## What Security said

`security-engineer` agreed to going back a version, the calendar, the answers to reports and the files on 2 January 2027, with conditions that stand above. Each part gets its review again when it is built. Known problems, sets of pictures and colors open nothing new to others.

## Choices that the owner may want to change

| Choice | What we took |
| --- | --- |
| How far back | One version, for 14 days |
| Going back on Android | Only by hand, because Android doesn't allow it otherwise |
| A calendar's address | Off until someone turns it on, with the titles in it unless they choose otherwise |
| How you hear that a fault is fixed | In the app, and not as a notification on a phone |
| Files on a cloud storage | Not offered |
