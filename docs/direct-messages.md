# Direct messages

How people write to each other so that only they can read it. This is the design for
[#470](https://github.com/Sinoffate/null9/issues/470), planned for release 0.5.0. What is built
so far is under [In the code](#in-the-code). The choices that are hard to reverse are in
[decision 0016](decisions/0016-direct-messages-with-mls.md), and the exact messages in
[direct-message-interface.md](direct-message-interface.md).

The project owner decided on 2026-12-26 that a direct message is private: only the people in it
can read it, not whoever runs the server. That covers text, files, voice messages, reactions, the
name of a group, and calls.

On 2026-12-30 the owner added that calls, messages and files between two people go directly from device to device
where possible. [Direct connections](direct-connections.md) describes that. Where the two pages disagree, that one wins.

## The idea

- A **conversation** is between two people (a **pair**) or up to 10 people (a **group**).
- Each conversation has an MLS group, as [calls](call-keys.md) do. Its members are **devices**, so
  someone with a phone and a computer is in it twice.
- The server keeps one numbered **line** for each conversation. It passes everything on in that
  order, and can read none of the messages.
- Everyone's own devices have an MLS group too, the **own group**. It is how a new device gets
  into someone's conversations, and how a hidden one is noticed.

| Part | Holds | Never holds |
| --- | --- | --- |
| App | Device key, group states, history | |
| Null9 server | Who is in a conversation, the public member lists, sealed messages that some device still needs, sealed files | Any key, text, file name or group name |

## Does MLS work for people who are offline?

Yes. It was made for this, and a trial with OpenMLS 0.10.0 did what this page needs
([How it was tried](#how-it-was-tried)). Two things make it work.

**Key packages on the server.** Each device leaves 50 of them there, each used once, and refills
them when fewer than 20 are left, and whenever it comes online. The server deletes a package in the same step in
which it hands it out, so nobody else ever gets it. Anyone allowed to write to that person can then add the device
while it is off. The app that adds it checks the package's signature and that its name is that person's. One more, the **last resort**, is handed out when the others are used up, and can
be used again. A welcome made with it is less well protected if someone later takes over the
device, so the device replaces it once a week, and makes a key change in each conversation that
it joined that way.

**One line for everything.** In a call, everyone is there and can agree within seconds. Here,
someone may read a change days later. So the server puts proposals, commits and messages of a
conversation into one line, and every device goes through it in order.

- The server takes a commit or a message only if it was made for the epoch that the line is in.
  The first commit wins. An app that was too late reads on, and then encrypts its message
  again.
- So nobody ever needs the keys of an earlier epoch, and each app deletes them at once.
- **The server only keeps order.** Each app checks the signature, the confirmation tag and the history of each
  commit itself, and refuses one that doesn't follow from its own epoch. So a dishonest server can hold
  things up, but it can't make a commit or bring someone in unseen.
- If the server shows two people different lines, their groups part, and neither can read what
  comes after.

## The rules for a group

The settings are those of calls: the same cipher suite, the server as the only outsider that may
propose something (here only [removals of dead devices](#who-is-taken-out-and-by-whom)), and commits and proposals in the plain format, so that the server can check
them. Messages are always encrypted, and filled up to a multiple of 256 bytes.

A commit may hold:

| What | Who may do it |
| --- | --- |
| Every proposal that is open: someone's own leaving, or a dead device | Any device. It **must** hold all of them |
| Adding devices of someone who is in the conversation already | Their own devices, or others in the two cases under [A new device](#a-new-device) |
| Adding someone new, with all their devices | Any device in a group. **Never in a pair.** Bringing in a third person makes a new conversation, which starts empty |
| Removing one's own other devices | That person's devices |
| Taking someone else out, with all their devices | Any device in a group, never in a pair. The server allows it only to whoever [runs the group](#who-is-taken-out-and-by-whom) |
| Only a key change | Any device, for itself |

Everything else is refused, by the server and by each app: other kinds of proposals, a member
listed twice, a changed name or device key, and commits from outside. An app that still gets
such a commit stops, says that the conversation is not private, and sends nothing more there. As
in calls, an honest server would not have passed it on.

- **A removal comes before the next message.** While one is open, the server takes no message, and
  OpenMLS makes none. So whoever writes next makes the removal first, and the person who left can't
  read that message.
- The app says in the conversation who added or took out whom. Whose device did it comes from the
  signed commit, not from the server.
- **Fresh keys.** A device makes a key change when it first writes after joining, and then with
  the first message after 7 days. So someone who copied its keys can't read on for ever.

### Who is taken out, and by whom

People decide who is in a conversation, and the server can't take their place:

- **Leaving:** the app proposes to remove itself, signed with its own key, after removing the person's other devices.
  The next app that is there makes the commit, because MLS lets nobody commit their own removal.
- **Signing out, or ending the sign-in of another device:** the same, by the person's own device.
- **Taking someone out of a group:** a commit by whoever made the group, checked and signed like any
  other. When that person leaves, the one who joined next takes this over. Only the server knows whose turn
  it is, so a dishonest server and a member together could take someone out. Everyone would see which
  member did it.
- **Dead devices:** when a sign-in ran out, an account was deleted, or a device asked to be put back,
  there may be nobody left to sign. Only for these does the server propose the removal. The app then says
  "The server ended the sign-in of a device of Tess's", and never that Tess left. A dishonest
  server could do this to anyone. That gives it nothing that it couldn't have by not
  passing messages on.

Whoever is taken out keeps what they already received, and can read nothing new.

### When something goes wrong

- **A device can't use an entry**, or missed some: it stops, and asks to be put back. The server
  proposes to remove it, and the next app that is there makes one commit that removes it and adds
  it again. What was sent in between can't be read on that device, and the app says so.
- **An app was set back**, for example by restoring a disk: the line then has entries of this
  device that it doesn't know. It must not go on, because it would use keys a second time. It asks
  to be put back.
- **The group is lost**, because the server was restored from a backup or more than half of the
  devices ask to be put back from the same entry: the server says that the conversation needs a new group, and the
  first app that is there makes one. It takes only people who were in its last group and are
  still in the server's list. Devices whose key everyone knows cause no sign. The same happens when no working device is left in the group.

## Your own devices

### A new device

Someone signs in on a laptop, and has a phone that is in their conversations already.

1. The laptop says that it waits. The phone asks: "A new device signed in: Laptop. Is it yours?"
2. After Yes, the phone adds the laptop to the own group. Both show the same code, made like the
   [person code](call-keys.md#the-person-code) with a label of its own.
3. The person compares the codes and confirms **on both**. The phone has to know that this is the
   laptop and no device of the server's. The laptop has to know the same about the phone, or it
   could be led into a false own group.
4. The phone tells the own group that the laptop is approved, with its device key, and adds it to every
   conversation. If the phone goes offline halfway, it goes on later, or another approved device
   does.
5. "Not mine" ends that sign-in, and offers to change the password.

Until step 4, the own group is used for nothing else, because an unknown device could read along.

- **Only approved devices may make commits in the own group.** A waiting one could otherwise take the
  real ones out. An app treats such a commit as a broken rule.
- **The new device learns which of the others are approved** from the one that approved it, because it can't
  read what was said before. It believes this only after its person confirmed the code on it too.

**There are only two cases in which someone else may add a device of yours:**

- **You have none of your devices at hand.** You choose this on the new device, with your
  password and second step. It is called **starting over**. Your new device starts empty, and everyone you
  write with sees: "Tess is on a new device that none of their devices vouched for." Your other
  devices, if there are any, get a loud notice, and can end the new sign-in.
- **A device is put back** after a fault, with the device key that everyone knew. Nobody sees
  anything. With another key, or a revoked one, it counts as starting over.

Who can see that: each app checks who made the commit. The server can't claim that a device was
vouched for.

### What stops the server from adding a device

| What it tries | What happens |
| --- | --- |
| Add a device of its own to a running conversation, under your name | Only your devices can do that without a sign. Otherwise everyone gets the notice above, and **your own app warns you**: "A device that you don't know can read this conversation", with Remove |
| Give out a device of its own when someone first writes to you | The same warning in your app, because it compares each conversation with your own group |
| Stand between two people from the very start, with a group on each side | Nothing shows that by itself. Comparing the person code does |

**Both warnings stop sending,** and are as loud as those of a call. A notice alone would come too late.

Those who were there when the conversation began count as "Code not compared", as in a call. A device of
someone else that is added later is in one of three states. The app never turns one into another by itself:

| State | What it means for sending |
| --- | --- |
| **Verified:** this person compared codes with that very device | Nothing in the way |
| **Confirmed by their other device:** a device of the same person added it | Sent quietly, with a line in the conversation. It is not "Verified", because someone who stole a verified device could have added it |
| **Nobody vouched for it** | Each app holds back everything it would send there, calls too, until its person decides. If they had verified that person before, only comparing codes opens it. Otherwise there is also "Send anyway" |

- **How a device is vouched for:** a device of the same person added it, or says so in a message to the
  conversation. Apps send that message when they come into a conversation or a new group where another device of their person
  stands that they know from the own group. If you verified that person, it counts only from a device that is
  verified or confirmed itself. The app remembers confirmed devices for all conversations.
- **If you verified someone,** the third row holds from the first message on: in a new conversation, a device of
  theirs that you never saw holds back sending, until it is vouched for or you compared codes.
- **After a gap,** such as being put back or a new group, an app can't know who added whom meanwhile. A device that
  it doesn't know, of someone who was there before, then counts as the third row until it is vouched for. A server
  could otherwise take a device out, bring in its own, and put the first one back.
- What says whose a device is (`device_approved`, `my_devices` and `device_revoked`) goes out even while sending is held back,
  because that is what the others wait for. They hold only keys and ids that everyone there sees in the member list anyway. A
  key change or a removal that has to come first may go too. Everything else waits: text, files, reactions and calls.
- While sending is held back, an app doesn't add its person's other devices there. They wouldn't know
  about the warning, and would send.
- With an unknown device under your own name, your app sends nothing in that conversation until you
  removed it, or compared codes with it. There is no plain "It is mine".
- For everything else, the [rules of calls](call-keys.md#what-the-app-shows) hold.
- The list of who can read is in every conversation, and comes from the group. People compare
  person codes there as in a call, with the label `null9 direct person code v1`.
- A device that comes back with the key that it had before, such as after 30 days without use, is
  let in without a code and without a sign, unless [its key was revoked](#a-lost-device).

### A lost device

When you end its sign-in from another device, that one takes it out of every conversation. The server also refuses
it at once. From the next message on, the lost
device can't read anything. What was on it stays on it, sealed with a key in its key store. The app
says so, and that a screen lock is what protects it.

**Its key is then revoked,** because whoever has the device may have the key too:

- The device that ended the sign-in says so in the own group and in every conversation. It does the same for "Not mine", if
  the key was approved before. The list of devices also offers it for one whose sign-in has ended already, and the
  app points there after a change of password.
- Everyone's app forgets that it knew or verified that key, for calls too. If it comes back, it counts as "Nobody vouched
  for it", also when it was put back or in a new group. In the own group it needs the code again, like a new device.
- The word of any device of that person is enough for this, even one that nobody vouched for. It can only make apps more careful.
- Only a fresh look makes the key good again: comparing person codes, or one of the person's other devices that adds
  or vouches for it after its person compared the code there.
- A sign-in that ran out, or that the server ended, revokes nothing.
- **The order matters among your own devices.** They go by what stands in the own conversation, behind everything that the
  lost device still did rightly. The app ends the sign-in, reads that line to its end, and then revokes. If the server doesn't
  let it get there, it revokes anyway, and a change by that device that turns up later counts as wrong.
- **What the lost device approved:** someone who has it may have approved a device of their own before. The app names those that only
  the lost one had approved, and asks whether to revoke them too.
- An app that comes into a conversation only later, and finds the revoked device there, says it there too.

### History on a new device

A device can read only what was sent after it was added. The keys for older messages are gone, and that
is on purpose.

- **Copying from your other device.** After step 4, the phone asks "Copy your messages to Laptop?" It packs
  the history into a sealed file, and sends the key through the own group. The new device deletes the
  file from the server once it has everything, and the server does so after 7 days at the latest. Only messages go along, never keys of groups.
  Files don't. Those that the server has no more can come from [another device](direct-connections.md#messages-between-two-people).
- **All of it or nothing.** The new device takes the file in as one change. If it is damaged, cut short or gone, everything
  stays as it was, and the person can copy again.
- **What the old device didn't have itself** is still missing on the new one, and the conversation says where.
- **Nobody else gets it.** The phone packs a copy only for a device that its person approved, and holds the key back while
  any other device is in the own group. The new device takes one only from a device that its person approved and hasn't
  revoked. Both forget the key as soon as it was used.
- A copy says nothing about whose a device is. Each device goes on by what it saw itself.
- **It says who left a group,** and so does the locked backup. So the new device keeps out [whoever left](#in-the-code) too. What it
  saw itself counts more than the copy.
- The server never fills in history, and couldn't.
- **Without another device,** the [locked backup](#the-locked-backup) brings older messages back. Without that too, they are
  gone. The app says this before signing out of the last device.

The app does this in `app/lib/direct/history_copies.dart`. The new device reads every line first, so that a welcome
from before the copy isn't passed over. A conversation that ended before the new device was there is only in
the copy. The app shows it as closed, with the people who wrote in it.

### The locked backup

The project owner chose on 2026-12-30 that the server also keeps a sealed copy that only a **recovery code** opens.
It is a part of its own too ([#496](https://github.com/Sinoffate/null9/issues/496)).

- **Everyone chooses it for themselves.** It is off until then, because it only helps someone who keeps the code. The app offers
  it once, after someone's first private messages, and always in the settings.
- **The code** is 160 random bits from the app, never chosen by a person: eight groups of four letters and digits. The app shows it
  once, and turns the backup on only after the person typed one of the groups again. The code never leaves the device, and
  isn't stored.
- **Nobody can help without the code,** not the server and not its host. The app says so when it shows it. It isn't one of the
  recovery codes for signing in, and has another name in the app: "backup code".
- **What is in it:** the messages, with the keys of their files, as in the copy for a new device. No keys of groups or
  devices, and not whom the person verified or revoked. The files stay sealed where they are, so
  one that its sender deleted is gone.
- **Every approved device adds to it,** at most once an hour. They get the key made from the code through the own group. So
  after losing the only device, what came since the last time is missing.
- **Getting it back:** someone without another device [starts over](#a-new-device), and types the code. The code proves nothing
  to others: they still see a new device that nobody vouched for. An approved device can also bring back what is in the backup
  without the code, because it has the key.
- **A code that was typed only opens.** The lost device had its key, so after getting everything back the app offers a new code,
  and never goes on with the old one.
- **An app never replaces a backup that it can't open** by itself. It asks: "There is a backup from 12 December. Enter its
  code, or delete it for good."
- **Deleted messages** leave the backup too: the next device to add something packs that part again without them. Only the text goes. That there was a message stays in the index.
- **A new code** makes a new backup from what the device has, and the server deletes the old one. The app asks for this after a
  device was [revoked](#a-lost-device), because that device had the key. Until then it adds nothing.

What it costs, which the app says in two sentences before turning it on:

- Someone who gets both the code and the sealed copy can read everything in it, also what the
  devices forgot the keys for. MLS alone would not allow that.
- It holds what others wrote too. They aren't asked and don't see it, just as they can't see whether someone takes
  photographs of the screen.

**How the app does it,** in `app/lib/direct/locked_backup.dart`:

- It goes by the key that the own group named last, and adds to the backup right after starting and then once an hour, if there is
  something new. Before it puts a new index in place, it reads the own conversation again, so that it adds nothing after another
  device turned the backup off.
- With a new code, it first uploads a whole new backup. The old one and its code work until that is complete, also if the app is
  closed halfway. Until then the settings say that the new code opens nothing yet.
- Turning it off first tells the other devices, and then deletes the backup. If the connection breaks between the two, the app
  deletes it later, unless there is a newer one by then.
- Each part comes back by itself. If one is damaged, the parts before it stay, and the conversations say what is missing.
- Codes are tried on the device only, so the server can't count wrong ones. It doesn't need to: nobody guesses 160 random bits.
- Each device offers the backup once. The person's other devices don't hear that someone said "Not now".

A dishonest server can delete the backup or give out an older one. It can't read it or put anything in. The app shows
the time of the newest message that came back, so the person can notice.

## What the server learns

| It knows | It does not know |
| --- | --- |
| Who is in a conversation with whom, since when, and who left | What a group is called |
| Which device sent something and when, and about how long it was, to 256 bytes | What it says, and whether it is an answer |
| That something makes no notification, such as a reaction or a correction | Which reaction, and to which message |
| The size of a file, and who fetched it when | Its name, its kind and what is in it |
| How far someone has read, for their other devices and phone notices. It tells nobody else | |
| Who has a locked backup, about how large it is, and when it changed | The code, and what is in it |
| Who blocked whom, and who may write to someone | |
| Who called whom, when and for how long, as in channels. It keeps only missed calls, until each device has stored them and for 30 days at most | What was said |

**Private means the content, not who writes to whom.** The person who runs the server can see all of the left side. The app says so where a
conversation starts, in one sentence, and in full one press away. The guide for hosts says it too.

**How long the server keeps it:**

- **Messages:** until each device in the conversation has stored them, and for 30 days at most.
  That is also when an unused sign-in ends, so such a device has to come back as a new one anyway.
- **Files:** until each device in the conversation has stored them, and for 30 days at most, or until whoever sent them
  deletes them. Apps keep files on the device, as in [direct connections](direct-connections.md#messages-between-two-people).
  The server holds a file sealed, and the key is only in the history of the people in the conversation.
- **The locked backup:** until its owner turns it off or deletes the account.
- **The list of people** in a conversation: until all of them have left or deleted their account.
- Nothing of this is in any log: no text, no keys, no ids of conversations, and not who wrote to whom.

## What is in a message

A message is a small JSON text inside the encrypted part, described in
[the interface](direct-message-interface.md#inside-a-message). Rules for every app:

- **Who wrote it comes from the group,** never from the text or the server.
- Only the author can correct or delete a message. Everyone else's app ignores such a try.
- Each device counts its messages in a conversation. If a number is missing, the app says "A message
  from Tess may be missing". So a server can hold something back, but not unnoticed once
  the next message arrives.
- The order and the time come from the server. If the sender's clock says something that is more than an
  hour off, the app shows both.
- Everything in it is untrusted, as in channels. Text gets the same formatting and the same limits.
- **Deleting** takes a message away from every device that gets the request, and its files from the
  server. A changed app can keep it.
- The server makes no link previews for direct messages, because it would have to be told the
  link. An app doesn't fetch one by itself either.

**Files and voice messages** are sealed on the device before they are uploaded:

- Each file has a random key of 32 bytes that is used for this file only, and once. Sending it again takes a new key. It travels in the
  message, with the name, the kind and the size.
- The app seals pieces of 64 KB with AES-256-GCM, in the STREAM construction from the `aead-stream`
  library. A piece that is changed, missing, or in another place makes the file unreadable.
- The app opens nothing before the piece that it is in was checked. It then treats the file like
  one from a channel: a picture is checked before it is decoded, and nothing is run.

## On the device

- **One file for each account,** next to the app's own data. It holds the states of the groups, the
  messages, what waits to be sent, and the word list for search. All of it is sealed by SQLCipher
  with a random key of 32 bytes in the system's key store.
- **One step for reading.** MLS forgets the key of a message as soon as it was used. So the app
  stores the new state and the message together, in one transaction, and only then tells the server
  that it has it. After a crash it simply reads the entry again.
- **One step for writing.** The new state, the sealed message and its place in the outbox are stored
  together before anything is sent. After a crash the app sends the same bytes again, with the same
  number, and the server takes it once.
- **One program at a time** opens the file. On Android, the background service that waits for
  notices doesn't.
- **Search** happens in this file, whole words as in channels. The server hears nothing of it.
- Deleted rows are overwritten in the file. On a flash disk, old copies can last longer, still sealed.
- The file is never in a backup of the system, and never copied.
- **Without a key store,** there is nowhere safe for the key. That device then has no direct messages, and the
  app says why and what to install.

| What happens | The history on this device |
| --- | --- |
| The person signs out, or deletes the account in the app | Deleted: first its key, then the file |
| The server ends the sign-in, also from another device or after 30 days | Closed. It opens again when the same account signs in here. The app also offers to delete it |
| The key store lost the key | Can't be read any more. The app says so, deletes it, and starts as a new device |

A server can't make the app delete history, for the reason that it can't make it
[forget its key](call-keys.md): it could do that to everyone.

## Notifications

- **On a computer,** the app has opened the message itself, so it shows what it shows for a channel.
- **On a phone with the app in the background,** the server has no text to send. The notice has the
  sender's name and says "New private message". It never holds the text, and
  the app doesn't pretend to have one. It shows no group name, because the server doesn't know
  it: "Tess wrote in a group".
- **On a locked phone** there is no name either, unless the person chose to show them.
- A request from someone new shows only "Someone wants to write to you".
- Do not disturb, and turning one conversation off, work as for channels.

Opening messages in the background so that the text can be shown is left out for now. Two parts of
the app would then use one set of keys, which can break it.

## Who may write to you

Both are there from the first version, as [children's privacy](childrens-privacy.md) asks.

| Choice | Meaning |
| --- | --- |
| **People I accept** (at the start) | Others on a server with you can send a request. You see who it is and which servers you share. The text stays covered until you accept or choose to show it. Until you accept, they can send 3 messages, no files, and can't call you. In a group, others may have accepted, so messages and files go on, but you get no notice of them and they stay covered |
| Everyone who shares a server with me | Their messages arrive at once |
| Nobody new | Only friends, and people you already write with |

- Accepting a request, or answering, lets that person write. Deleting a request ends it for good. **For whoever sent it, that looks
  like a request that nobody has opened,** down to the third message, which the server takes and throws away.
- **Friends** write to each other without a request, and can add each other to groups, whatever they chose
  here. Both agreed to be friends, and the app says what that means before they do. Becoming friends also answers a
  request to write that was waiting or had been deleted. When a friendship ends, a conversation they
  already have goes on, as with anyone whose request was accepted. A block closes it.
- No sign of arrival, reading or typing exists in direct messages, because its absence would tell something.
- Someone can be added to a group only by a person who may write to them. Otherwise it is a request too.
- A pair needs a server that both are on. When there is none any more, the conversation is closed:
  both keep what they have, and nobody can write.

**Blocking** uses one list for everything: direct messages, pokes and whispers.

- It is the list that whispers have already and pokes use too. Everyone on it stays on it. Someone who was
  blocked only for whispers or pokes is then blocked for direct messages as well, and the app says so
  once. That errs on the safe side, and the person can take someone off.
- **One refusal for everything:** "You can't write to Priya now. People choose who may write to them." It is the same for a
  block, for "Nobody new", for no server in common, and for an account that is gone or never was. The server answers with the same
  bytes and after the same work, before it stores or passes on anything.
- **What this can't hide:** "Nobody new" lets people go on who write with each other already. So someone who was
  refused after that can guess a block. The app doesn't promise that nobody will notice.
- **Nor this:** someone's own list of blocked people no longer has an account that is gone. That tells whether the account
  exists, but never that it blocked them.
- In a pair, neither can write or call any more. Nothing new is stored or passed on.
- In a group that both are in, the app folds away what the blocked person writes. They
  can still read the group, so the app says that and offers to leave. A blocked person can't add
  you to a group.

## Reporting a private message

No moderator is in a private conversation, and the server can't check what is reported. So a
report ([#171](https://github.com/Sinoffate/null9/issues/171)) works like showing someone your screen:

- The person picks the messages. The app shows exactly what will be sent and who will read it, and
  only then sends a readable copy.
- It goes to the person who runs the Null9 server, not to the moderators of one community, because
  the conversation belongs to none.
- **It is a claim and no proof.** Someone who changed their app can make up a message. The report says
  that it can't be checked. The server adds what it does know: whether the two write with each
  other, and when something was sent.
- Files go along only if the person ticks them. Reports about harm to a child follow the
  rules in #171, and ask to not pass the material on.

Proving who wrote a private message would need cryptography that we would have to design ourselves.
We don't.

## Deleting an account, and backups

**Deleting an account** erases its key packages, settings, blocks, requests, files, locked backup, and all of its messages
that still wait on the server. The devices are taken out of every conversation. Until the others'
apps have made and fetched that change, its user id stands in the member list, and no longer than 30 days.
A pair closes at once, and the server erases everything about it. The others keep what is on their
devices, and the app says so before deleting.

**A backup of the server** holds who is in which conversation, the settings, blocks, sealed files and locked backups. It
leaves out groups, key packages and waiting messages, like calls. An old group could let someone
back in who has left since. After restoring:

- Everyone signs in again anyway. Their apps still have the device keys and the history.
- Own groups and conversations get new groups. Devices that knew each other need no code.
- Messages and files that were waiting for someone are lost for that person. Whoever left a group after the
  backup is in the server's list again, but no app adds them, because it goes by its last group. If they make the
  new group themselves, [the others' apps hold back everything](#in-the-code) until someone decides.

## Giving away a key

Someone can [give away a game key](server-api.md#giving-away-a-key) in a channel. The server draws who wins, and the giver's app sends them
the key as a private message. A key is worth money and works once, so it has rules of its own:

- **The keys stay on the giver's device,** in the sealed file, from before the card is sent. They are in no card,
  notification, preview, log or search, and no other device of the giver has them.
- **It goes by itself only to verified devices.** Every device that the winner has in the conversation must be one that the
  giver compared codes with, or that such a device [vouches for](#your-own-devices). For any other, the app asks the
  giver, who can compare codes, send it all the same, or draw someone else. Saying yes counts for the devices that are
  there at that moment. If another one comes in before the key left, the app asks again.
- **The library checks this, not the screen.** It looks at the devices in the group each time that it seals the
  message. If one is neither verified nor agreed to, nothing is sealed and the key waits. Other messages go on.
- **The key is deleted from the giver's device** only once the winner's device says, in the same conversation, that it has it.
  The server can't say so in its place. The giver's history holds the message without the key, and so do its copies and the locked backup.
- **A winner who didn't accept the conversation yet** gets the key with the request. Their app answers only once they
  accept, because an answer accepts. Until then the giver's app keeps the key and shows that it is on its way.
- **If the server turns it down,** because the winner takes no messages or blocked the giver, it does not go later by itself. The giver is not told why, and
  can draw again or hand it over in their own way.
- **A key that may have left can't go to someone else.** Only one that the server turned down, or that was never sealed, can be taken back.
- **The winner's app covers the key,** all but its last three signs, until they ask to see it. Copying it uses the same way as the backup code, which
  keeps it out of the clipboard history where the system allows that.
- If it is called off, its card is deleted or nobody wins, the key stays with the giver, who can look at it or delete it.
  Signing out deletes it with the sealed file, and the app says so before.

What this doesn't stop: whoever runs the server can name the winner, and someone who wins can say that a key didn't work.
Null9 can't check a key.

## Calls in a conversation

For the build in [#484](https://github.com/Sinoffate/null9/issues/484), reviewed again by
`network-engineer` and `security-engineer` then.

- A call has its own MLS group and media keys, exactly as in [call-keys.md](call-keys.md). The keys of
  the conversation are never used for sound or pictures.
- **Who may join:** the devices in the conversation, and nobody else. The server checks it, and
  **each app does too**: a device whose name and key are not in the group of the conversation gets no keys.
  If one is in the call's group anyway, the app stops and says that the call is not private. In a
  channel, an app can't check that. Here it can.
- Everyone in the conversation may speak, share a screen and turn on a camera. There are no roles, and
  nobody can mute or remove someone else. Leaving the conversation, or a block in a pair, ends that person's
  part in the call.
- Sharing, watching, cameras and the sign for recording work as in a channel. Where their rules ask
  for a permission in the channel, being in the conversation takes its place.
- **Ringing:** 45 seconds, on every device of everyone else in the conversation. It stops everywhere when someone
  answers, on their own devices when someone declines, and when the caller gives up. After that, the server stores that a
  call was missed, until the devices have fetched it.
- **These don't ring:** "Do not disturb", a muted conversation, a request that is not accepted yet, and a call from
  someone blocked in a group. The caller sees "No answer". The last two aren't stored as missed either.
- On a phone in the background, the call comes over the quiet connection at once, without the
  usual 3 seconds. A locked phone shows "Incoming call" without a name, unless names were allowed.

## Limits

| What | Limit |
| --- | --- |
| People in a conversation | 10 |
| Approved devices of one person | 10 |
| Conversations of one person | 1,000 |
| New conversations by one person | 20, then 1 every 5 minutes |
| Requests that are not answered yet, by one person | 20 |
| Text of a message | 8,000 characters, as in channels |
| Entries waiting in one conversation | 10,000, or 50 MB. After that, the device that is furthest behind has to be put back |

Files count towards the sender's space, as in channels.

## What this does not stop

- **Whoever runs the server** sees everything on the left side of
  [What the server learns](#what-the-server-learns), and can hold back, delay or reorder messages.
- **A dishonest server can hold back a removal.** Then whoever left or was taken out can still read what is sent until then. They stay in
  the list of who can read until they are really out.
- **Someone with an unlocked device** can read everything on it and approve further devices.
- **Someone who stole a password** and the second step can start over as that person. They see
  nothing old without the backup code, but can delete the locked backup. Everyone they write with gets the notice.
- **People in the conversation** can copy, photograph or pass on everything.
- **Large quantum computers.** Someone who stores the traffic today could read it if they arrive.
  This matters more for messages than for calls. The standard against it for MLS is close: draft 09 of
  23 December 2026 waits for its last votes. A conversation can move to a new cipher suite with a new group, so the server and the
  apps must not take the suite for granted.

## How it was tried

A throwaway program, on one Linux machine, with OpenMLS 0.10.0, its SQLite storage 0.4.0 and
SQLCipher 4.19.0:

| Question | Result |
| --- | --- |
| Can someone offline be added with a last resort package? | Yes. Both sides get the same confirmation tag |
| Can one group have commits that the server follows and messages that it can't? | Yes |
| Does a crash between reading and storing lose the message? | No. After the transaction was dropped, it could be read again. After it was stored, a second time was refused |
| Can one commit hold the server's removal and an addition by a member? | Yes, and the server's side follows it |
| Can someone propose their own leaving, and another take out a third in the same commit? | Yes, and the one who left sees that they are out |
| What does an app do that loses the race? | It drops its commit and follows the other one |
| Is a message refused while a removal is open? | Yes, by OpenMLS itself |
| How large is it? | Key package 274 bytes. A message of 5 bytes: 318. Adding 99 devices at once: commit 35 KB, welcome 40 KB. A key change with 100 devices: 9 KB |
| How fast is it? | Sending 1.7 ms, reading 0.1 ms for each message in a batch of 500, with storing |
| Does search work in the sealed file? | Yes |
| Does the locked backup open with another code, for another account, as another part, or when changed or cut? | No, each was refused. With the right code it opens, at all sizes around the edge of a piece |
| Are cut or swapped pieces of a file refused? | Yes. 100 MB were sealed in 0.07 seconds |

Not tried: Windows and Android, slow phones, many conversations, and anything over a network.
SQLCipher with its copy of OpenSSL added 4.6 MB to the program.

## How it is tested

Each with real groups and a real database. The first eight are for the server and the library, the
rest for the app.

1. Two people with two devices each write to each other, while any of the four are offline in turn. Everyone
   ends up with the same messages in the same order.
2. A changed app sends each kind of forbidden commit from [the rules](#the-rules-for-a-group). The server
   refuses it. With the server's check off, the other apps do.
3. Two apps commit, and a third writes, at the same moment. One commit wins, and the message arrives once.
4. Someone leaves a group, is taken out, or signs a device out. That device can't read the next message,
   also if it gets all the bytes. A changed server can't make it look as if a person did this.
5. After a week of use by several people, a search through the whole database, the files and the logs
   of the server finds none of the texts, file names, group names or keys.
6. Someone who is blocked, someone who may not write, no server in common, a deleted account, and an id that never was: the answers
   are alike to the last byte, and take equally long. A request that was deleted looks like one that nobody opened.
7. Deleting an account leaves nothing of it after the last device has caught up. The test for new columns
   covers these tables.
8. The database is restored from a backup in the middle of several conversations. They go on, and
   nobody who left comes back.
9. A changed server adds a device of its own: to a running conversation, to a new one, to the own
   group, and by swapping the key package while a device is approved. Each time, the right person sees the
   right sign and their app sends nothing, or the codes differ.
10. The app is killed at every step of reading and writing. No message is lost or doubled.
11. The app's file is put back to an older copy. The app notices, and sends nothing with old keys.
12. A server that holds back a message, sends one twice, or changes the order: the app says so or refuses it.
13. The app's file and its memory dump settings: no text or key is readable in any file outside the key store.
14. An app of 0.4 stays connected while its owner gets direct messages on another device. It shows nothing wrong.
15. A device whose key was revoked comes back with the same key, by being put back, in a new group and in the own group. Each
    time it counts as nobody's until codes were compared.
16. After losing the only device, the code brings back the history, and others still see a device that nobody vouched for.
    With a wrong code nothing is lost or replaced. No request, log or row on the server ever holds the code or a key made from it.
17. In a call, a changed server lets in a device that isn't in the conversation. No app gives it keys.

## In the code

| Where | What |
| --- | --- |
| `call-keys/src/direct.rs` | The rules for key packages, proposals and commits. The app and the server use the same ones |
| `server/src/direct.rs` and `server/src/direct/` | The server's side, apart from calls |
| `call-keys/messages/` | The app's side: the sealed file, joining, reading and writing the line, whose device is whose, the history with search, copying it to another device, sealing files, and the locked backup. It talks to no server |
| `call-keys/bridge/src/messages.rs` | Lets the app use it |
| `app/lib/direct/` | The screens, and what goes between them, the library and the server: `synced_direct.dart`, `synced_chat.dart`, and `line_sync.dart` for the line of one conversation |
| `app/lib/direct/message_file.dart` | Makes the key of the sealed file, keeps it in the system's key store only, and deletes both |
| `app/lib/direct/sealed_files.dart` and `direct_files.dart` | Keeps files on the device, sealed as they travel, and brings them there from the other devices or the server |

What the library decides where this page leaves it open:

- **The word of a device** counts as follows. If the person verified someone, it has to go back to a device that they verified
  themselves, over any number of steps. Otherwise a device that was there from the start is enough. One that nobody vouched for,
  or that the person only chose to "send anyway" to, vouches for nobody.
- **What a device vouched for before it was revoked** stays confirmed. Otherwise losing a phone would put the laptop that it
  approved in doubt everywhere.
- **Someone who was in the conversation before** is known there for good. If they come back with a device that this app never saw
  there, nobody vouched for it.
- **A key package may have run out** once an app reads the commit that used it, or joins later. Only the app that adds a
  device checks that. Otherwise nobody could join a group in which someone never wrote.
- **An entry that breaks a rule** ends the conversation on this device until the person wants to go on. It then
  asks to be put back. Any other entry that it can't use leads there at once.
- **What a device adds to the locked backup** is every entry that it had and could use. It doesn't add what it says is missing, what the server
  erased before it came, or what the person emptied there, so another device still can. Conversations that a device forgot stay in the
  backup until there is a new code.
- **The history keeps each message as it came.** What corrections and reactions do to a message is worked out when it is shown, so they
  can come before it. A deletion takes the text away for good, with every correction of it.
- **A device that nobody vouched for changes nothing older.** Its messages show, but its corrections, deletions, reactions and names count only
  once somebody vouches for it. A dishonest server could otherwise bring in a device and delete what someone wrote.
- **Someone who left stays out.** A server that was restored from a backup may list them again and offer their devices. A new
  group leaves them out, the app doesn't list them, and it adds them only if the person does so. Someone whose last device
  only the server took out has not left, so the app lets their next device in as usual.
- **Nor can they bring themselves back.** An app that was taken out of a group never makes a new one for it. It keeps the id of
  the group for that, also when the person deletes the rest. Another app of theirs could do it all the same. So a device that comes
  into a new group looks for people who had left before. If it finds one, it holds back everything, even if their device is
  verified, until its person takes them out or lets them stay. It doesn't take them out by itself, because after a gap it can't know
  whether a member added them again. Until then, another new group leaves them out too. A device that learns from a copy or the
  backup that someone in the group had left does the same. If its person let them stay on the other device, it asks once more,
  because a copy doesn't bring such answers along.
- **A refused message** gives its number in the count back. If that is no longer possible, `nothing` goes out in its place, so that it doesn't
  look as if the server held something back.
- **A file is sealed as a whole** before any of it is uploaded, so nothing is read twice under one key. Trying again after an error
  seals it once more. Sealing always makes a new key, and there is no way to choose one.
- **What the line brings replaces what a copy said** about the same entry. A copy may hold entries that this device still has
  to read, or a conversation that it isn't in yet.
- **A correction or deletion that didn't count on the old device,** because nobody vouched for the device it is from, doesn't
  count on the new one either, until somebody does.
- **The file** is locked while the app runs. Before the first message after a start, the app has to read
  each line to its end, so that an older copy of the file shows itself before anything is sent.
