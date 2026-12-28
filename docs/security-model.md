# Security model

These are the protections Null9 is being designed for. The first version of the Null9
server covers passwords, permissions and stored text. Call encryption is not built yet.

| Data | Protection | Can the server read it? |
| --- | --- | --- |
| Voice, video, screen sharing | End-to-end encrypted | No |
| Text messages and files in channels | Encrypted in transit, stored on your server | Yes, so that search works |
| Direct messages, with their files and voice messages (planned for step 5 of the [roadmap](roadmap.md)) | End-to-end encrypted | No |
| Passwords | Stored only as a slow, salted hash (Argon2id) | Only while signing in |
| Sign-in tokens | Stored only as a hash. One for each device, and each can be revoked | Only while in use |
| Who is in a call, who speaks, and when | Encrypted in transit | Yes |
| Who is typing, and in which channel | Encrypted in transit, never stored or logged | Yes, but never the text before it is sent |
| Which game someone plays, if they turned that on | Encrypted in transit, never stored or logged | Yes, while they play |

## Who we defend against

- Someone watching the network.
- Someone who takes over the media server and tries to listen to calls.
- A member trying to go beyond their permissions.
- An outsider flooding or probing a public server.
- A harmful or vulnerable third-party library.

## The first account

Strangers can reach a new server before its owner opens the app, and anyone can see that it
has no accounts yet. So the first account, which can create servers, needs a random setup
code that `setup.sh` makes. The code stays in a private file on the machine, is never logged,
and does nothing once there is an account. Tries are limited for each address.

## Profile pictures

People see each other's pictures without asking for them, so a harmful one would reach
everyone. That is why there is only one narrow kind.

- The app decodes the file that someone picks for themselves, and sends a new, small PNG
  drawn from its pixels. Places, camera names and anything else in the file stay behind.
- The server checks the outline of every picture: which parts it has, their order, the size
  in pixels, and how many frames. It refuses the rest and never decodes one.
- The app does the same check on what it receives before decoding it, because it does not
  trust the server with this either.
- Only people who share a server with someone can load their picture or profile.
- A picture is no proof of who someone is. The screens that compare devices leave them out,
  and warnings about people depend only on keys.

## Shared themes

People use themes from others, in a chat or from a server's list. A theme must not be able to
run anything or contact anyone.

- A theme file holds a few named values, and nothing that could be an address. The server and
  the app both refuse a file with any part they do not know.
- The server takes a picture in a theme only as one narrow kind of still PNG inside the file.
  It checks which parts the picture has, their order and the size in pixels, and never
  decodes it.
- Only members of a server can load its themes, and a browser would save one and not open it.

## Deleting an account

Deleting an account erases what its server holds about the person, in the database and on
the disk. A test fails when a new column in the database is not accounted for. These remain:

- What other people wrote, even about the person.
- Backups that the owner of the server made before, until they delete them.
- The server's own log files, with random ids and network addresses, until newer lines
  replace them.
- What other people's devices saved or remember.

[Decision 0007](decisions/0007-deleted-accounts-leave-no-stand-in.md) says why messages lose
their author.

## What the app contacts

The app talks to the servers a person joins. The one other place is GitHub, for the
list of released versions. It asks when someone presses "Check for updates", and at most
once a day at start if they said yes to that, or once an hour with test versions. The app asks once, sends nothing before the
answer, and has a switch in its settings. GitHub then sees their internet address, as any
website does. The request does not say which version they have or anything about them or
their server.

People who run a server can see its version in the server's settings, and press "Check for
updates" there. That is the same request, from their app, and says nothing about the server.
The server itself never asks. It tells its version only to accounts that can create servers,
so that strangers can't look for old ones.

When someone presses Update, the app also downloads the new version from GitHub, which
shows GitHub which version and system that is. The app installs it only if one of the
[update keys](decisions/0006-signed-updates.md) signed it.

People can choose to get [test versions](decisions/0009-test-versions.md). GitHub signs those by
itself, so whoever takes over our GitHub account could send them a harmful one. A stable app
never gets one unless the person turns that on.

## Choosing what to share

While the window for sharing a screen is open, and at no other time, the app tests how fast
it can send to the Null9 server. The person who runs the server can see that person's upload
speed and that they opened the window. The test holds only random filler, which the server
throws away, and nothing from the screen. The result stays in the app's memory until the
window closes. It is not saved, logged or sent anywhere.

## Which game someone plays

People can let others on their servers see which game they play. It is off on each device until
they turn it on. While it is off, the app looks at no programs and opens nothing.

- The app compares the paths of running programs with the folders of the games that Steam and
  the Epic launcher installed, and with programs that the person added. It asks for nothing
  else of a program, and all of that stays on the computer.
- It sends the game's name, when it started, and what the game says about itself: up to two
  lines and the size of the party. Never a path, a process or what else is installed.
- Games say this over the local connection that they use for Discord's app. The app answers
  there only while no other program has that name. It is closed to other computers and to other
  people who use this one.
- What a game says counts only if the system says that it comes from a process of a game that the
  app found by itself. The name never comes from the game. Pictures, links, buttons and the
  secrets for joining a match are thrown away, so nothing is loaded from anywhere. No game learns
  who the person is.
- This text is cleaned like a display name, and shown as plain text. A changed app can claim any
  game, as it can any display name, so it proves nothing about anyone.
- The server keeps it in memory for as long as that device is connected.

## Notifications

No other company passes notifications on, so none can see them, or that there are any.

- On Android, the app keeps its own encrypted connection to the Null9 server. The network
  that the phone uses can see which server that is and when something is sent, but not what.
  The person who runs the server can see when the phone is connected, and its internet
  address.
- The server checks what a person may see each time it sends a notification. Signing out, or
  ending the session from another device, closes the connection and clears the
  notifications.
- A locked phone shows that there is a new message, without names or text. The person can
  choose to show them.
- The text is never written to a log or a file by the app. Android and Windows can keep a
  history of notifications of their own, if the person turned that on.

## What we do not promise

- Protection on a device that is already compromised.
- Hiding messages in channels from the person who runs the server.
- Hiding who talked to whom from the person who runs the server.

## Hidden listeners

The Null9 server introduces people to each other, so a dishonest server could try to
add a hidden listener. [Call keys](call-keys.md) describes how the design makes that
visible: the app shows the encryption group's own member list, and people can compare a
call code.
