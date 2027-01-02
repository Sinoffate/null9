# Children's privacy

How Null9 is designed around laws that protect children, and what falls to whoever runs a
server. It is not legal advice. Laws differ by country and change often, so ask a lawyer
before opening a server to the public.

## Who does what

- **The Null9 project** makes the software. It runs no accounts and receives no names,
  messages or usage data. GitHub sees who downloads the app or
  [checks for updates](security-model.md#what-the-app-contacts).
- **Whoever runs a server** decides who joins, and holds what the members write. We expect
  laws such as COPPA in the United States and the GDPR in Europe to look mostly to them. A
  lawyer has not confirmed that yet.

## The main things a server holds about a person

| What | Kept until |
| --- | --- |
| Username, display name and a hash of the password | The account is [deleted](self-hosting.md#delete-an-account) |
| What they write about themselves, and their profile picture. Both are optional, and only people who share a server with them can see them | They change or remove it, or the account is deleted |
| The effect for their name, the frame around their picture and the banner on their profile, which can be a picture they chose. All are optional, and only people who share a server with them can see them | They change or remove them, or the account is deleted |
| The sound they chose for joining a call. It is optional, and only people who share a server with them can hear it | They change or remove it, or the account is deleted |
| Their status: whether they are away or do not want to be disturbed, and up to 128 characters of their own. It is optional, and only people who share a server with them can see it | It ends at the time they chose, they change or remove it, or the account is deleted |
| Signed-in devices, with the name each one gave, and whether its app ever said that someone uses it | Signing out, or 30 days without use |
| If the account is tied to [the host's own login service](own-login.md): the service's fixed id for them, and for each device a sealed token to ask whether they may still be here. Never their name or email address there | The tie or the account goes, and a token with its session |
| That a login service, or tying the account, ended a sign-in, without whose it was | 90 days |
| Messages, filled in forms, files, voice messages and reactions | Someone deletes them. Of a file that was cleared to save space, the name and size stay with the message. A time limit is planned ([#172](https://github.com/Sinoffate/null9/issues/172)) |
| The [words in pictures](server-api.md#words-in-pictures) they sent in channels, if their app read them. People who can read the channel find the picture by them | The picture, its message or the account is deleted |
| The title, a few words and a small picture of pages that they sent a link to, unless they turn that off | The message or the preview is deleted, the link is edited out, or their account is deleted |
| Private conversations: who is in them, whether they accepted, how far they have read, and whom they asked. Never what they wrote | They leave, or their account is deleted |
| Private calls that someone missed: who called, in which conversation, and when | Each of their devices has stored it, after 30 days, or the account of either is deleted |
| Private messages, sealed so that the server can't read them, with who sent them and when | Every device has fetched them, 30 days pass, or the account is deleted |
| Files in private messages, sealed too, and which devices still need them | Every device has them, 30 days pass, or the sender or their account deletes them |
| A locked backup of their private messages, if they turn it on. It is sealed, and only their backup code opens it | They turn it off, or their account is deleted |
| Public keys of their devices for private messages | The device is signed out. In a group, someone's app then has to make the next change |
| Whom they have blocked, who may write to them, and whether their devices may connect directly to someone else's | They change it, or the account is deleted. The person who was blocked is never told |
| Themes they share with a server, which can hold a picture they chose | They or a moderator take them out, or their account is deleted. Leaving the server does not remove them |
| Which pictures they put on the photo wall of a server, and when. Everyone who can see the channel of the picture can see it | Someone takes it off, its message is deleted, or their account is deleted. The picture then stays without their name |
| That a picture of theirs has to stay off the wall, or that they were told that it is up. It does not say who took it off | Its message or their account is deleted |
| Sound packs they share with a server | They or a moderator take them out, or their account is deleted. Leaving the server does not remove them |
| Emoji they added to a server, which are pictures they chose | Someone with permission removes them, or their account is deleted. Leaving the server does not remove them |
| Pictures they chose as the background of a channel. Everyone who can see the channel can see one | Someone with permission replaces or removes it, or the channel or their account is deleted. Leaving the server does not remove it |
| GIFs they added to a server, which can show anything they chose | Someone with permission removes them, or their account is deleted. That also takes them out of messages, where their name then becomes "GIF". Leaving the server does not remove them |
| What they wrote on the game shelf of a server, with files and pictures | Someone with permission deletes or replaces it, and 30 more days pass, or their account is deleted. Leaving the server does not remove it |
| Saves and copies they made in a shared world on the game shelf, with a few words, and which worlds they have now, since when and on which device. Also who took a world from them, and from whom they took one, until that person takes it again or keeps a copy. Only people who can see the world can see it. The device, and who took it from them, only themselves | Five newer ones push a save out, someone with permission deletes the world or its game, or their account is deleted. Leaving the server does not remove it |
| Who wrote a deleted message, and when | The author's account is deleted. An empty record with the time stays |
| Their friends, and who asked whom. Only the two people can see it | One of them ends it, or an account is deleted. A request that someone deleted is kept, so that asking again does not reach them |
| The games they share, to find one to play together. It is optional. People who share a server with them, and share their own games, see which ones they have in common | They take the game out or stop sharing, or the account is deleted |
| Polls they made, and what they chose in polls, which everyone who can read the channel sees | The message with the poll is deleted, they take their vote back before it ends, or their account is deleted. Leaving the server does not remove it |
| When they asked for players for a game, and which games they said they are in for. Everyone who can read the channel sees it | They take it back before it starts, the message is deleted, they leave the server, or their account is deleted. Leaving the server does not remove the message in which they asked |
| Which [spot](server-api.md#spots) they have in a game or an event, and for which one they stand by. Everyone who can see the game or event sees it | They give it back or stop, the game or event goes, they leave the server, or their account is deleted. The names on the list of who stands by also go once the game starts or ends |
| Sets of spots that they saved for a game | Someone who may ask for players deletes or replaces it, or their account is deleted. Leaving the server does not remove them |
| Votes on a game night that they made, and which games and times they chose, which everyone who can read the channel sees | The message is deleted, they take their vote back before it ends, or their account is deleted. Leaving the server does not remove it |
| Messages in which they asked when people are free, and at which hours they said that they are free, which everyone who can read the channel sees | The message or their account is deleted. What they said also goes when they take it back, when they leave the server, and a week after the last day it was about |
| Events and streams they planned, and to which events they come: they said yes, or had marked its time as free. Only people who can see the event's voice channel can see it | A day after the event, or their account is deleted. A yes also goes when they take it back or leave the server, and a planned stream when they leave |
| Whose streams they want to hear of, who wants to hear of theirs, and when each was last told. Only whoever asked to be told can see it | They change it, or either account is deleted. Leaving a server does not remove it |
| Badges that a server gave them, with what for, by whom and when, and whether they want to show them. Others see one only after the person agreed | They leave the server, someone deletes the badge, or their account is deleted. For one that they refused or lost, only that they were given it stays until then. If whoever gave it deletes their account, it stays without the name |
| If they joined in the [stats of a group](security-model.md#stats-of-a-group): that they did, their hours in calls for each month, and their name on the longest calls. Only they see their own hours. Others who joined in and can see the channel see the names on a call | They leave the stats or the server, or their account is deleted. Otherwise a year after the month |
| Which games they played this month, if they joined in the stats and also show their games. It has no hours, and nobody in the app sees it | The month ends, they leave the stats or the server, or their account is deleted. Only a total for each game, of everyone together, stays for a year |
| That they saved a copy of a channel, and when. Everyone who can read the channel sees it | The channel or their account is deleted |
| Which messages they pinned, and when | The message is unpinned or deleted, or their account is deleted. The pin itself then stays without their name |
| A message of the day that they wrote | Its last day, someone with permission replaces or removes it, or their account is deleted |
| Which message of the day they saw last, and whether they still have to see the welcome page. Never how they answered it, only the roles that they picked | Leaving that server |
| What others typed that they said, for the [quote book](server-api.md#quotes). It shows there only after their yes, and they can turn it off for a server | They, whoever typed it or a moderator take it out, they turn off being quoted, they leave the server, or their account is deleted. Without a yes, the words go once they say no, and after 30 days at the latest |
| Whom they asked about a quote, and when, so that nobody is asked too often | 30 days, or one of the two accounts is deleted |
| Which quotes they saved, and when. A quote from a message keeps no copy of it | The quote is taken out, its message is deleted, or their account is deleted. A quote of someone else then stays without their name |
| Which of their messages they took out of the quote book, so that nobody saves them again | The message or their account is deleted |
| Which messages they marked as decisions, when, and the line they wrote about each | They or a moderator take the mark off, or the channel or their account is deleted. After their account is deleted, the decision stays without their name and line. A line with words from a message goes with that message |
| Tasks in text channels: the titles they wrote, which ones they made or have, and the last 100 changes of each | The channel or their account is deleted. A title with words from a message goes with that message. Leaving the server only frees the tasks that they have not done |
| When [something broke](server-api.md#something-broke): that they opened it, were in charge, took over, ended it or opened it again, with the time. Lines they typed into its timeline, and which messages they added. Whoever can see the channel can see it | The channel is deleted. Their account is deleted: the entries stay without them, and their lines are emptied. They or a moderator take out what they added. The line that says what is wrong becomes the name and topic of the channel, and stays with it |
| That they were told that something broke and have not seen it | They see it, it is over, they leave the server, or the channel or their account is deleted |
| That they were the last to change a [counter](server-api.md#counters), without the time | Someone else changes it, the counter or channel is deleted, or their account is deleted |
| [Shared costs](server-api.md#shared-costs) they said yes to: who paid what, when and for whom, what was paid back, and what they wrote. Also that someone asked them. Only the people on the list can see it, and whoever runs the server | They leave the list or the server, or are taken off, or the list, the channel or their account is deleted. For each other person, one sum then stays, without a name, a day or anything that says whose it was. What they wrote about costs that others paid, and the name they gave the list, stays when they leave, and goes with their account |
| [Game clubs](server-api.md#game-clubs) that they play along in, which parts they have finished, and which closed talks they opened. Others see which parts only if the person shares them. Otherwise a bar can show how far the people who don't share are together | They leave the club or the server, the club ends, or their account is deleted. An opened talk of a club that ended stays stored until they close it, leave the server or delete their account |
| Titles and part names of game clubs that they typed | They or a moderator change them or end the club, the channel is deleted, or their account is deleted. After a club ended, its title and names stay until a moderator deletes the messages that start its talks |
| That they asked [the host's own AI](own-ai.md) something, the answers, and which messages each answer was given | The question, the answer or one of those messages is deleted, or the account of whoever wrote one is |
| That they allowed the AI in a channel or turned it off there | The channel or their account is deleted. The line in the channel then stays without their name |
| That they put themselves on the list of [who picks next](server-api.md#who-picks-next) in a voice channel, their place on it, the day of their last turn and what they chose then. Only the last turn is kept, and whoever can see the channel can see it | They take themselves off or leave the server, a moderator takes them off, or the channel or their account is deleted |
| Which files they cleared to save space, and when | 7 days, or their account is deleted |
| Which messages mention them | The message or their account is deleted. Leaving a server does not remove it |
| Tournaments they made, with the title and the names of teams that they typed | They or a moderator delete it, or the channel or their account is deleted |
| Tournaments they play in: that they are in it, for which team, and the results. Whoever can see the channel can see it, and other people can add them | They take themselves out or leave the server, the tournament goes, or their account is deleted. The results stay without them. A name that someone else typed stays too |
| What they wrote that they can help with on a server, and whether they don't want to be asked for now. It is optional. Other members of that server can see the words, unless the person doesn't want to be asked | They take it out, they leave the server, or their account is deleted. What a moderator took off stays only for them to see, until they have read that |
| Days of the year that they want [celebrated](server-api.md#celebrations), with up to 60 characters of their own, and whether their years as a member count. It is optional, and off at first. The server never asks for a year or what the day is, and refuses a year. Nobody else sees the list, but on the day everyone who can see the server's channel for it reads the entry | They remove it, which takes it out of earlier messages too, they leave that server, or their account is deleted |
| Memberships, roles, notification settings and whether others may quote them | Leaving that server |
| How they set up the app, such as its look and which channel groups they closed, so that [all their devices are alike](security-model.md#settings-on-all-devices). Only they can see it | Their account is deleted. Turning it off on a device leaves what is there |
| How far they have read in each channel, which threads they follow, and how far they had read before they marked something as unread | They stop following the thread, or the account, channel or thread is deleted. Leaving a server does not remove it |
| What they ticked off in the list of what they missed | 30 days after the tick. Sooner if the message or their account is deleted, or if they stop following the thread. "All seen" is also forgotten when they leave the server |
| Which messages they keep [for later](server-api.md#for-later), and in which order. Only they can see it | They take the message off, leave the server, or the message, its channel or the account is deleted. If they can't see the channel any more, or the talk of a game club that it is in closed again, it goes when they next load the list, or when it is full and they keep another message. How many went by themselves stays until they were told |
| Channel permissions denied to them | Someone with permission removes them, or the channel or account is deleted. Leaving does not lift them |
| That they are the [stand-in](stepping-in.md) of a server's owner or were asked to be, or that they picked one: who, how long to wait, how far it is, and how many hours the server ran since the owner was last there. Never a date or time. Only the owner can see the count | Either of them ends it or leaves the server, nobody answers for 14 days, the server gets another owner, or either account is deleted |
| That they owned a server before or after someone else, if a stand-in stepped in or the host gave it away. Everyone on that server can see it | 30 days in which the server ran, the server gets another owner, or either account is deleted. If a stand-in stepped in, it also goes when the old owner leaves |
| Bans, timeouts and voice limits, with any reason given | A moderator lifts them, or a timeout ends |
| That they [ask to be let in](server-api.md#checks-for-new-members) to a server: when, with whose invite, and what they answered to its question. Only people there who may let others in can see it, with their name and picture | They are let in, refused or banned, they take it back, 14 days pass, or their account is deleted. A lockdown doesn't count towards the 14 days |
| That they used an invite of a server that asks something first, with whose invite, before they ask to be let in. Nobody there can see it | They ask or get in, they are banned, they give up, a day passes, or their account is deleted. A lockdown doesn't count towards the day |
| That a server didn't let them in, without what they wrote | 7 days, or their account is deleted |
| When they accepted a server's rules, until when they could only read there at first, and for a day that a moderator let them in | They leave the server, or their account is deleted |
| Which team they were put into when a call was split, and who asked them to move | The channel of the team is deleted, 5 minutes after the last person left the teams, or soon after everyone was brought back. It ends sooner if their account is deleted |
| Which timer they started in a voice channel, its name, and who stopped it | A minute after it ends, 10 seconds after someone stops it, or 30 seconds after everyone left. It ends sooner if the account of the person who started it is deleted |
| That they started a lockdown | It ends, or the account is deleted |
| When they last wrote in a channel with slow mode | About 6 hours, or the account or channel is deleted |
| Which temporary channels they made | The channel is deleted, 5 minutes after the last person leaves, or their account is deleted |
| What they drew and wrote on a [whiteboard](security-model.md#whiteboards), the picture they put under it, and which boards they opened | They or a moderator take it away, or the board is deleted: 10 minutes after the call is empty, or by hand if someone kept it. Deleting their account removes it from every board |
| The log of moderation and settings. It also says when someone joined and with whose invite, when they left, which roles they had then, and which roles they picked or dropped themselves. For a deleted message it has the time it was sent and the number of files, and for many at once their ids and numbers. It never has what they said. Moderators who rank above someone can read that person's timeouts, and with further permissions the removals, bans and reports, [in one list](server-api.md#the-history-of-a-person) | 90 days. If the account is deleted sooner, the entries stay without the person and without the reasons given about them |
| Reports that they sent, with what they wrote | The report is erased: 90 days after it was closed, or after a year if nobody closed it. If their account is deleted sooner, their name goes at once, and so do their words, except in a report to whoever runs the server |
| Reports about them, with a copy of what was reported and a moderator's note | The same. If their account is deleted sooner, everything about them goes at once |
| Reports to whoever runs the server, about harm to a child, intimate images or the server's owner, with copies, the username and who looked at them | One year, or the end date that the host chose. Deleting the account does **not** erase them, because the law may ask the host to keep them |
| The name that a [guest](guests.md) typed, the pass they used, and a hash of their token | The pass ends, for whatever reason. The server deletes them within a minute. The log keeps for 90 days that a pass was made and used, without the name |
| Internet addresses, and who was in which call, on which device and when, in the logs of the server's parts | Newer entries replace them, once a log reaches its size limit. There is no fixed time: on a quiet server it can take months |

If the host connects [their own AI](own-ai.md) and allows it in a channel, questions and the thread around
them go to a model that the host runs, without names. The Null9 server passes it nothing else about a
person. But people can write anything into a message, and what that program keeps or passes on is up to the
host. If it runs at a company, the host gives that company what children write, which can bring duties of its
own. It starts turned off, on the machine and in every channel, and each channel says that it is allowed.

The server does not record calls. A [voice message](security-model.md#voice-messages) in a channel
is different: it is a recording that the host keeps and can listen to, until someone deletes it.
COPPA counts a recording of a child's voice as personal information. The app says who can listen
each time someone records one. Backups hold copies of everything in the database, for as long as
the host keeps them. [Nightly backups](self-hosting.md#back-up-every-night), if the host turned them on, are
deleted after up to 4 weeks, unless the host chose another time. People's own devices keep what they saved, and a host cannot delete that. Someone
with the permission for it can [save a copy of a whole channel](server-api.md#saving-a-copy), with the
names, messages and files of everyone in it. The channel and the log say who did that and when. What
someone deletes later stays in that copy, and the app says so before it saves.

## Rules for every feature

- **Never ask for an age or a birth date.** Null9 would hold more about children, and
  knowing that someone is a child brings duties of its own. The app will state the
  server's youngest age instead ([#169](https://github.com/Sinoffate/null9/issues/169)).
  It starts at 16, chosen by the project owner on 2026-12-26, and hosts can change it.
  Changing this rule takes the project owner's agreement and legal advice.
- **No ads or tracking**, no guessing what someone is like from what they do, and no feed that picks what people see.
- **No public list of servers or people.** Joining takes an invite.
- **Store as little as possible.** A feature that stores something new about a person says
  what, why and until when. Deleting the account must delete it too. The one exception is a
  report to whoever runs the server, which has an end date instead.
- **Safe settings first.** Whatever shares more about a person starts turned off. One
  exception, chosen by the project owner on 2026-12-27: people who can see a channel also see
  who is typing there, unless that person turns it off. The server keeps nothing of it.
  Another, asked for by the project owner on 2026-12-30: the owner and administrators of a
  server see the [ping and packet loss](server-api.md#connections) of people in its calls, to
  find out why someone sounds bad. The numbers are rounded, and come without a network address.
  The app says so where it shows people their own numbers. The server holds them in memory
  during the call, and never stores or logs them.
  The [app's debug log](debug-logs.md) also starts turned on, agreed with `security-engineer`,
  because a fault rarely waits until someone turns a log on. It shares nothing: it stays on the
  device, holds no names or messages, and its page says that it is on and how to turn it off.
  [Which game someone plays](security-model.md#which-game-someone-plays) follows the rule: it
  starts turned off, each game has to be picked, and the server keeps nothing of it unless the
  person also joined in the [stats of a group](security-model.md#stats-of-a-group). Those start turned off too,
  for each person and server. So does
  [being shown as away](security-model.md#a-status) when someone uses none of their devices.
- **Direct messages** let people choose who may write to them and block someone, from the first
  version. At the start, others have to ask, and only people who share a server can. Someone can
  send 3 messages and no file before the other person accepts.

## If you run a server

For a private server among people you know:

- Invite only people you know, and keep each invite to one use.
- Decide the youngest age you allow, and tell people before they join.
- If you learn that someone is younger than you allow, or a parent asks you to remove
  their child, [delete the account](self-hosting.md#delete-an-account) at once. That signs
  out every device and erases what they wrote on every server on the machine, but not in your
  backups, so delete old ones too, also in `deploy/nightly` and the second folder. Then make a new one with
  `./backups.sh now`. Then delete any invite they could use to come back.
- If the reason is sexual abuse of a child, delete nothing yet. Follow the last point of
  this page's next list first, because the law may say what to keep.
- Never write an age, or that someone is a child, as the reason for a ban or a timeout. It
  is stored, and the log keeps it for 90 days.

Before you open a server to strangers, also:

- [Say who you are](self-hosting.md#say-who-runs-it), how to reach you and the youngest age you allow, in
  the server's settings.
- Wait for [#170](https://github.com/Sinoffate/null9/issues/170),
  [#171](https://github.com/Sinoffate/null9/issues/171) and
  [#172](https://github.com/Sinoffate/null9/issues/172), which let you hand over a person's
  data, let people report something in the app, and limit how long messages stay.
- Read [the reports that only you can read](self-hosting.md#reports-that-only-you-can-read) often.
- Write a privacy notice: who you are, how to reach you, what the server holds, why, and
  for how long. The table above is a starting point.
- Ask a lawyer which laws apply where you and your members live. In the United Kingdom,
  the [Online Safety Act](https://www.ofcom.org.uk/online-safety) can ask for a written
  assessment of whether children are likely to use the server.
- Know what to do if you learn of sexual abuse of a child, for example from
  [a report](self-hosting.md#reports-that-only-you-can-read). Do not copy or pass on the
  material. In the United States, providers must report it to the
  [CyberTipline](https://report.cybertip.org/) and preserve the report. Elsewhere, contact the
  police or your national hotline.

## Where the rules come from

- [COPPA Rule](https://www.govinfo.gov/link/cfr/16/312) and the
  [FTC's answers about it](https://www.ftc.gov/business-guidance/resources/complying-coppa-frequently-asked-questions)
- [GDPR, article 8](https://www.legislation.gov.uk/eur/2016/679/article/8), on a child's
  consent
- [Reporting duty for providers](https://uscode.house.gov/us/usc/t18/s2258A/) in the
  United States

Last checked on 2026-12-26. `planner` checks them again before each release that strangers
can install, and `security-engineer` reviews every change to this page.
