# Security model

These are the protections Null9 is being designed for. The first version of the Null9
server covers passwords, permissions and stored text. Call encryption is not built yet.

| Data | Protection | Can the server read it? |
| --- | --- | --- |
| Voice, cameras, screen sharing | End-to-end encrypted | No |
| Text messages and files in channels | Encrypted in transit, stored on your server | Yes, so that search works |
| [Words in pictures](server-api.md#words-in-pictures) in channels, which the sender's device reads. They go with the picture | Encrypted in transit, stored on your server | Yes, so that search works |
| [Decisions](server-api.md#decisions) in channels, with the line that someone wrote about them | Encrypted in transit, stored on your server. Deleting the message takes its words out of them | Yes |
| [Tasks](server-api.md#tasks) in channels, with their history | Encrypted in transit, stored on your server. Deleting a message takes its words out of them | Yes |
| The timeline of [something broken](server-api.md#something-broke) | Encrypted in transit, stored on your server. It links to messages and holds no copies. Whoever can see the channel can see it | Yes |
| [Voice messages](#voice-messages) in channels | Encrypted in transit, stored on your server | Yes. Whoever runs it can listen to them |
| [Whiteboards](#whiteboards) in voice channels, with their pictures | Encrypted in transit, stored on your server while they are open, or until someone deletes one that was kept | Yes. The app says so the whole time a board is open |
| Where someone points on a whiteboard, and what they have not finished drawing | Encrypted in transit, never stored or logged | Yes, as it passes through |
| Direct messages, with their files and voice messages (the server's part is built, the app's comes with step 5 of the [roadmap](roadmap.md)) | End-to-end encrypted, as in [direct messages](direct-messages.md) | No, but it knows who writes to whom, and when |
| Calls, messages and files between two people who [connect directly](direct-connections.md) (messages are built, files and calls come with step 5) | End-to-end encrypted, and not sent through the server while both are there. Each sees the other's internet address | No, but it knows who calls and writes to whom, and when |
| Questions to [the host's own AI](#the-hosts-own-ai) and its answers | Like text messages. The question and its thread also go to the host's model, without names | Yes, and so can the program that runs the model |
| Passwords | Stored only as a slow, salted hash (Argon2id) | Only while signing in |
| Sign-in tokens | Stored only as a hash. One for each device, and each can be revoked | Only while in use |
| Public keys of security keys, for [two-factor sign-in](#security-keys) | As they are. They can only check a signature | Yes |
| Public keys of certificates, for [two-factor sign-in](#certificates-on-smart-cards) | As they are. They can only check a signature | Yes |
| What the sessions of someone who signs in with [the host's own login service](#the-hosts-own-login-service) are renewed with | Encrypted, with the same secret that is not in the database. Never sent to an app or logged | Yes, to ask that service once an hour |
| Keys of authenticator apps, for [two-factor sign-in](#two-factor-sign-in) | Encrypted, with a secret that is not in the database | Yes, to check a code |
| Recovery codes | Stored only as a hash. Each works once | Only while in use |
| Who is in a call, who speaks, who has a camera on, and when | Encrypted in transit | Yes |
| How many game nights a voice channel with a [pet](server-api.md#pets) had, and when the last one counted | Encrypted in transit, stored on your server without who was there. Apps get only the number | Yes |
| Who is typing, and in which channel | Encrypted in transit, never stored or logged | Yes, but never the text before it is sent |
| Reactions to a stream, and who sends them | Encrypted in transit, never stored or logged | Yes. Other people only see how many there were |
| The ping and packet loss of people in a call, rounded | Encrypted in transit, never stored or logged. Only the owner and administrators of the server get them | Yes, during the call |
| Which YouTube video people [watch together](watch-together.md), and where it is | Encrypted in transit, stored until the video ends | Yes. It never contacts YouTube |
| Who watches it with them | Encrypted in transit, never stored or logged. Everyone who can see the channel can find out | Yes, while they watch |
| Who pokes whom, and the message with it | Encrypted in transit, never stored or logged | Yes, as it passes through |
| Who is asked in a [ready check](server-api.md#rounds), and who is ready | Encrypted in transit, never stored or logged. Only people with an account in the call get it | Yes, for up to 2 minutes |
| [Predictions](server-api.md#predictions): the question, who guessed what, and the points of an evening | Encrypted in transit, never stored or logged. Only people in the call or watching the stream get the question. Each person gets their own guess, and the sums without names once it closed. After the result, those who took part get the names of all who guessed in that channel that evening, with what they won or lost there | Yes, until the next morning at the latest |
| What is on a [wheel](server-api.md#rounds), who spun it and what it chose | Encrypted in transit, never stored or logged. Only people with an account in the call get it | Yes, until 10 minutes after the last spin. The server chooses |
| The pieces of [four in a row](server-api.md#four-in-a-row), and the questions, answers and points of a [quiz](server-api.md#quiz) | Encrypted in transit, never stored or logged. Only people with an account in the call get them, and the right answer only once the time is up | Yes, while the game goes on |
| Who asks, presses first and has which points in a [quiz with a buzzer](server-api.md#quiz-with-a-buzzer), its teams, and a question that whoever asks shows to everyone | Encrypted in transit, never stored or logged. Only people with an account in the call get them. The other questions, and all answers, stay on the device of whoever asks | Yes, while the quiz goes on |
| The names, teams and choices of [pick and ban](server-api.md#pick-and-ban) | Encrypted in transit, never stored or logged. Only people with an account in the call get them. Which name someone is about to choose goes only to their own team | Yes, until the last step |
| Who plays a game with [secret roles](server-api.md#secret-roles), their roles and what they pick at night | Encrypted in transit, never stored or logged. Each person gets their own role and what their group knows. Only whoever leads gets all of it, and at the end everyone who played gets the roles | Yes, during the game. The server deals the roles, and the app has to say so before someone joins |
| [Bingo](server-api.md#bingo): the list, the cards and what is marked | Encrypted in transit, never stored or logged. Only people with an account in the call or watching the stream get anything. Each person gets their own card, and of the others only how many marked a thing. People who only watch are named once they call bingo | Yes, until 10 minutes after the last mark. The server shuffles the cards |
| [Dice and turns](server-api.md#dice-and-turns) in a call | Encrypted in transit, never stored or logged. Only people in the call get them, and a hidden roll only the game master who made it | Yes, during the call. The server rolls the dice |
| The [waiting list](server-api.md#waiting-list-for-a-full-team) of a full team: who plays, who waits and who pressed last | Encrypted in transit, never stored or logged. Whoever can see the channel can see it. Nothing says who was on a list that is over | Yes, until 10 minutes after the call is empty at the latest |
| Who is friends with whom, and who asked | Encrypted in transit, stored on your server. Only the two people are told | Yes |
| What someone ticked off in the list of what they missed | Encrypted in transit, stored on your server for 30 days. Nobody else is told | Yes |
| Tournaments in a channel, with who plays and the results | Encrypted in transit, stored on your server. Whoever can see the channel can see them | Yes |
| Whose streams someone wants to hear of, and when they were last told | Encrypted in transit, stored on your server. Only that person is shown it | Yes |
| [Counters](server-api.md#counters) in a channel: the name, the number and who changed it last | Encrypted in transit, stored on your server without any history. What taking back a change needs is only in memory. A text file for OBS is written only on the device of whoever turns it on, and its name has only letters and numbers of the counter's name | Yes |
| [Shared costs](server-api.md#shared-costs): who paid what for whom, and what was paid back. The server never touches money | Encrypted in transit, stored on your server. Only the people on a list can see it or learn that there is one. Administrators of the server can't, and no log has it | Yes |
| [Who picks next](server-api.md#who-picks-next) in a voice channel: the names of people who put themselves on the list, their order, the day of each one's last turn and what they chose then | Encrypted in transit, stored on your server without any history. Whoever can see the channel can see it. Who passed is only in memory | Yes |
| Badges that a server gave someone, with what for, and whether they show them | Encrypted in transit, stored on your server. Whoever gave one is not told whether the person refused, hid or did not answer. What someone wrote for another person's badge stays after they delete their account, without their name | Yes |
| What members wrote that they [can help with](server-api.md#who-can-help-with-what) on a server | Encrypted in transit, stored on your server. Only members of that server can see it, and only the person while they don't want to be asked | Yes |
| Quotes that someone typed, and questions about them | Encrypted in transit, stored on your server. Until the person quoted says yes, only they get the words | Yes |
| Which game someone plays, if they turned that on | Encrypted in transit, never logged. Stored only if they also joined in the [stats of a group](#stats-of-a-group) | Yes, while they play |
| [Stats of a group](#stats-of-a-group), for people who joined in | Encrypted in transit, stored on your server for up to a year after the month. Only those who joined in see them, and the hours of others only rounded | Yes |
| [Game clubs](server-api.md#game-clubs): their parts, who plays along, which parts each person has finished and which closed talks they opened | Encrypted in transit, stored until the club ends or the person leaves it. Opened talks of a club that ended stay stored until the person closes them or leaves the server. Others get which parts someone finished only if they share it. A bar in ten steps can show how far the people who don't share are together, in a small club exactly. The server takes the content out of messages in a talk that is closed for the reader | Yes |
| [Asking for players](server-api.md#asking-for-players) and [spots](server-api.md#spots): who is in, who plays what, who stands by, and the spots that someone saved for a game | Encrypted in transit, stored on your server. Whoever can see the message or the event can see them. Saved spots are for everyone who may ask for players there | Yes |
| [Votes on a game night](server-api.md#votes-on-a-game-night), with who chose what | Encrypted in transit, stored on your server. Whoever can see the text channel can see them, also what won. The voice channel and the event are only for people who can see that channel | Yes |
| The games that someone shares to find one to play, if they turned that on | Encrypted in transit, stored on your server until they take them out. People who share a server with them, and share their own, see which games they have in common | Yes |
| The [settings that all devices of a person share](#settings-on-all-devices), such as their look | Encrypted in transit, stored on your server. Only the person gets them | Yes |
| [Events](server-api.md#events) that people plan, and who comes | Encrypted in transit, stored until a day after the event. Only people who can see its voice channel get any of it | Yes |
| Previews of links in messages: the title, a few words and a small picture | Encrypted in transit, stored on your server with the message | Yes |
| The status that someone set, with their own words | Encrypted in transit, stored until it ends or they remove it | Yes |
| That someone uses none of their devices, if they turned that on | Encrypted in transit, never stored or logged | Yes, but not for how long |

## Who we defend against

- Someone watching the network.
- Someone who takes over the media server and tries to listen to calls.
- A member trying to go beyond their permissions.
- An outsider flooding or probing a public server.
- A harmful or vulnerable third-party library.

## Private messages

[direct-messages.md](direct-messages.md) has the design, and what an app must check itself. What the
server does:

- **It holds sealed messages only until every device has them,** for 30 days at most. It never has a
  key that opens one, and logs neither what was sent nor which conversation or people it was about.
- **It follows the public side of each group,** and refuses every change that breaks a rule. An
  app must check the same again, because it does not trust the server.
- **It can only ask for a device to be removed,** when the sign-in has ended, the person has left, or the
  device itself asked for it or sent a new key. A member's app makes the change, and shows
  that the server asked. The server can add nobody.
- **A key package is deleted when it is given out,** so nobody else gets the same one. Someone who
  asks too often gets only the last resort one, and can't use up the others.
- **A refusal never says why.** A block, a setting, no server in common, an account that is gone and one
  that never was all get the same answer.
- **It helps two devices to connect directly,** only if both people accepted each other and turned that on. What it
  passes on for that holds internet addresses, and is neither stored nor logged. The sender can't tell whether it was passed on. A message that then goes directly leaves only its
  size and SHA-256 on the server.
- **It deletes a sealed file once every device has it,** and after 30 days at the latest.
- **A [locked backup](direct-messages.md#the-locked-backup) is only kept, never opened.** The server gets neither the backup code
  nor anything made from it, so nobody can try codes there. Only the person's approved devices can load, replace or delete it.
- **What it still knows:** who is in which conversation, on how many devices, who sends when and
  roughly how much, and who has blocked whom.
- **A member can hold up a conversation** with a changed app: part of a commit can be checked only by
  members. When most devices report the same entry as broken, the server drops the group and the
  next app makes a new one.

## The first account

Strangers can reach a new server before its owner opens the app, and anyone can see that it
has no accounts yet. So the first account, which can create servers, needs a random setup
code that `setup.sh` makes. The code stays in a private file on the machine, is never logged,
and does nothing once there is an account. Tries are limited for each address.

## Two-factor sign-in

People can turn on a second step for their own account: a code from an authenticator app, a
[security key](#security-keys), or a [certificate on a smart card](#certificates-on-smart-cards).
Then a stolen password is not enough to sign in.
[Decision 0010](decisions/0010-second-step-at-sign-in.md) says how the keys are kept.

- The server asks for a code only after the right password. A wrong password gets the same
  answer whether or not the account has a second step.
- A code works once, and for at most 90 seconds. Wrong ones count for the account from every
  address together: 10 at once, then one every 5 minutes. Someone who has the password gets the
  right one with a chance of about 1 in 1,000 for each day of trying.
- That person can use up those tries, and then the owner's codes are refused too. Recovery codes
  still work then, because they are too long to guess and are limited only for each address.
- Turning it off, or making new recovery codes, takes the password and a code. So does
  [giving a server away](server-api.md#giving-a-server-away) or
  [deleting it](server-api.md#deleting-a-server), because neither can be undone. An answer from a
  key or a card counts for that one server and step only.
- For everything else, it does not protect a device that is already signed in. Turning it on offers
  to sign out the others.
- The app draws the QR code itself. The key goes to nobody else, and neither it nor a code is
  logged. After setup, nobody can see the key or the recovery codes again.
- Someone who controls the server can turn it off for anyone.

### Security keys

A security key, such as a YubiKey, signs a random challenge when someone touches it.
[Decision 0013](decisions/0013-security-keys-at-sign-in.md) has the choices behind this.

- **Fake servers:** the key signs the name of the server that it is for, so an answer is good
  nowhere else. In a browser, the browser fills in that name. In Null9 the app does, from the
  address that it is connected to over HTTPS, and never from what a server says. A code from an
  authenticator app has no such protection: someone can be tricked into typing it elsewhere.
- **The weakest kind counts.** Someone with both a key and an authenticator app can still be
  tricked out of a code. They can remove the app and keep only keys.
- The server keeps the public key, a counter, a name and two dates for each. None of them is
  secret. It does not ask which make or model a key is.
- A challenge is given out only after the right password, for one account and one purpose. It
  works once, for at most 5 minutes.
- A counter that goes back is refused, because it can mean that a key was copied. Some keys do
  not count, and then nothing can be said about that.
- Adding or removing a key takes the password, and a second step if there is one already.

### Certificates on smart cards

The key of a certificate on a smart card, or on the PIV side of a YubiKey, signs a message for each
sign-in. [Decision 0014](decisions/0014-certificates-at-sign-in.md) has the choices behind this.

- **Fake servers:** the message has the server's name, and the app fills that in as it does for
  security keys. It also has the account, the public key and what the signature is for. The server
  makes the message again from what it knows itself.
- **Other uses of the same card,** such as signing mail or signing in to a computer: the message
  starts with a label of Null9's, so a signature from one can't be used for the other.
- **Copies:** a signature has no counter. The challenge in it works once, for at most 5 minutes.
- **Only the public key counts, for that one account.** The server does not check who issued the
  certificate, when it ends, or whether it was revoked. Someone who loses a card has to remove its
  certificate here themselves.
- **The server can't tell that a key is on a card.** The app offers only those that say so. Someone
  who changes their app could add a key from a file, but only to their own account.
- The server keeps the public key, a name and two dates. It never gets the certificate, which often
  has the person's real name.

## The host's own login service

A host can let people sign in with the login service that they have for everything. In the app it is behind the switch
"Try what comes after 0.5.0", which only test versions have. [Signing in with your own login service](own-login.md) has the whole design.

- **Whoever runs that service can sign in as anyone who is tied to it.** So can someone who breaks into it. A second step in Null9 is asked all the same.
- **Only the host can set it up,** on the machine itself. It stays off until a test showed that the service keeps out someone who was disabled.
- **A link can't open someone else's account.** The sign-in goes back through the person's own browser to the app that started it, and counts only
  together with a secret that this app kept.
- **A server can't have the app open just anything.** The app opens only `https`, only at the login service that it named before, and only in the
  system's browser. On a computer it waits for the answer at `127.0.0.1`, for 10 minutes at most.
- **Null9 never sees that password,** and keeps only a fixed id, no name and no email address.
- **Someone who is removed there** is out within an hour, or at once if the service says so. With Authelia it can take a day. To be sure, remove them in Null9 too.
- **If the service is down,** people stay in for a day. One account that can host always keeps a password.
- **For serious steps,** such as deleting the account, the person has to prove at the service anew that it is them.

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

## Name effects, frames and banners

- **Effects and frames are words from a fixed list,** and the app has the drawings. The server
  refuses any other word, so nobody can send a color or a drawing of their own. None on the list
  may look like a warning, a sign for encryption or a moderator.
- **A banner is a picture from someone else,** so it follows the rules for the picture in a
  [shared theme](#shared-themes): one narrow kind of still PNG, whose outline the server checks
  without decoding it. The app has to check it again before decoding it.
- Only people who share a server with someone can load their banner. A moderator can turn it off on
  their server, and that holds for the next one too.
- Like a picture, none of this proves who someone is. The screens that compare codes have to leave
  it out.
- Deleting the account deletes all of it.

## Emoji of a server

Everyone who reads a channel loads the emoji in it, so they follow the rules for profile
pictures.

- The app draws the file that someone picks again as a small PNG, still or moving. The server
  takes only that kind, checks its outline and never decodes it. The app checks what it
  receives in the same way before decoding it.
- Only members of a server can load its emoji. A message or a reaction can name only those of
  its own server, so nobody can learn what another server has.
- Adding, renaming and removing them takes a permission of its own, and goes in the log.
- Removing one erases its picture at once. Its name stays in old messages and reactions, and
  a new emoji with the same name does not take its place there.
- The host sets how much space they take, so nobody with the permission can fill the disk.
- Deleting an account erases the emoji that the person added, as it does the themes they
  shared.
- They hold still for people who turned off moving pictures, or whose system asks for less
  motion.

## GIFs of a server

- The app takes notes, and anything else that is not part of the picture, out of a GIF before it
  sends it to the server. The server checks what is left against a short list of parts, with
  limits for its size and frames, and never decodes it.
- Apps treat one in a message like any file from others: they check the format and the size before
  decoding, and only show GIFs up to the limits for pictures.
- Only members of a server can load its GIFs. Sending one makes a file in one channel, and only
  people who can see that channel can load that.
- The same permission as for emoji covers adding, renaming and removing them. The log says who did
  it, without the name of the GIF.
- Removing one erases it, also from messages. So does deleting the account that added it. Only a
  report of a message with it keeps a copy, as with other files.
- In a private message, a GIF is sealed like any other file, and others get it from there, not from
  the server's collection. The server can still guess which GIF it was, because the app loads it
  right before, and from the size of the sealed file. Pick a file of your own if that matters.
- Null9 has no search for GIFs on the internet, because each search would go to another company.

## Game shelf

A group can keep the addresses and passwords of its game servers here, for some roles only.

- **What someone may not see leaves no trace.** They get no title, number, date or gap, and the
  answer is the same as for something that does not exist. Search, files, pictures, the log and
  live updates follow the same rule. A change to something hidden has no number in the line of
  events, because the gap would show.
- People with `edit_shelf` read all of it, or a section could end up with nobody who can repair
  it. The permission has a name of its own, is in no ready-made role, and an app from before it can't
  give it by accident.
- A section with an address or a password starts closed, and an open one can't get a
  new or changed one without a choice of who sees it. Deleting a role opens nothing.
- Earlier versions are only for people who can edit, also when the section is open now. If an
  older text counts again because someone deleted their account, the section is closed.
- Addresses, passwords and texts are never in a log. Search does not look through addresses
  and passwords.
- **The host can read all of it.** It is stored as it is, unlike private messages, and it is in
  backups. So it is a place for the password of a game server, not for one that protects more.
- Someone who could read a password may have kept it. After taking a role away, change it.
- On the page of a game and in earlier versions, the app covers addresses and passwords until the person asks for one, and covers them again when they leave the page
  or streamer mode comes on, each time. Whoever edits a section sees them, but not in streamer mode. What it copies stays out of the clipboard history of Windows and the preview of Android.
- A text that someone did not save stays in the system's key store on their device, with the roles chosen for it, but
  never with an address, a password or a file. Signing out erases it, and so does leaving the server or losing the
  permission, once the app hears of it. A timeout does not, because the permission comes back. An address that someone
  types into the text itself is kept with it.
- What is asked about is what is saved: nobody can change who can read a section while it saves. If someone else
  opened the section to more people while a text for it was written, the app says so before it saves the text.
- While the app runs, a section that someone writes stays in memory with its addresses and passwords, so that a look at
  a channel loses nothing. Saving it, giving it up, and all that erases the text also end that.
- Before an address or a password goes into a section that everyone can read, or a section or game with one opens to
  everyone, the app asks. It shows how many
  people can read a section, as the server counts them.
- Other parts of the server that link to a section ask `shelf::seen` each time, and say
  nothing about one that the person may not see.

## Join sounds

People hear each other's join sounds without asking for them.

- The app reads the WAV file that someone picks for themselves, and sends only its samples.
  Titles and anything else in the file stay behind.
- What the server keeps and hands out is bare samples, with no format around them. Any bytes
  of a valid length are a sound, so there is nothing to decode that could be harmful. The
  server and the app both check the length.
- A sound that is too loud is made quieter by the app that plays it, which does not trust the
  one that sent it. Each person can turn all of them down or off, and a moderator can turn off
  someone's on their server.
- They are not part of a call. The server can read them, like a profile picture, and the app
  never sends anything it hears in a call that way.
- A join sound is no proof of who joined.

## Shared themes

People use themes from others, in a chat or from a server's list. A theme must not be able to
run anything or contact anyone.

- A theme file holds a few named values, and nothing that could be an address. The server and
  the app both refuse a file with any part they do not know.
- The server takes a picture in a theme only as one narrow kind of still PNG inside the file.
  It checks which parts the picture has, their order and the size in pixels, and never
  decodes it.
- Only members of a server can load its themes, and a browser would save one and not open it.

## Backgrounds of channels

Whoever manages a text channel chooses what stands behind its messages, and everyone who opens it
sees that.

- **A drawing is a word from a fixed list,** and the app has the drawings.
- **A picture is from someone else,** so it follows the rules for the picture in a
  [shared theme](#shared-themes): one narrow kind of still PNG, whose outline the server checks
  without decoding it. The app has to check it again before decoding it.
- Only people who can see the channel can load it, and a browser would save it and not open it.
- Each change is in the server's log, with who made it.
- A picture can show anything, also something that looks like a sign of the app. So the app has to
  keep signs and warnings above it, on solid ground of their own, and text readable.
- A picture is erased with the account of whoever chose it. The server never learns who turned
  backgrounds off.

## Settings on all devices

A person's look, themes, short commands, closed channel groups and similar choices go through the server to their other
devices. The server can read them, like a shared theme, but nobody else gets them. A
dishonest server could also change them. So the app has a fixed list of what it sends and
takes, and ignores everything else that a server says.

- **Never on the list:** keys, sign-ins, the people someone verified, the microphone and how it
  opens, hotkeys, updates and folders. The same goes for whatever a server could use against someone by
  changing it, such as whether others see their game or that they are typing, whether photos
  lose their details, the sound of a share, and streamer mode.
- **About other people:** how loud someone hears each person, and the groups they whisper to, stay
  on the device, because the host could learn from them what someone thinks of others.
- Themes go through the same strict check as [shared themes](#shared-themes). Their pictures stay on
  the device.
- [Short commands](#short-commands) have to fit the rules of the app too: a word that it allows, a text no longer
  than a message, and 50 at most. Any others that arrive stay on the server.
- A server hears only of the closed channel groups on itself. The device remembers which account the
  settings are from as a hash, so its settings file does not name the server.
- Each device can stay out of this, under "Account" in the settings of the app.

## Reports

A report holds something that hurt someone, and says who can't be trusted. So it must reach only
those who should act on it.

- Moderators never see who reported something or how many did. The answers, live messages and log
  hold no id of theirs. What someone writes, or a private message that only two people have,
  can still give it away. The app has to say that before sending.
- One rule in the server decides who may know about a report, and the list, every action, the live
  messages, the log and the [history of a person](server-api.md#the-history-of-a-person) all use it. Nobody reads a report about themselves or about someone who
  doesn't rank below them, or from a channel they can't see. For anything else the answer is
  the same as for a report that doesn't exist. Codes are random and don't count up.
- Harm to a child, intimate images and reports about a server's owner reach only whoever runs
  the machine, through a command on it. There is no request for them, so no stolen account can
  read them. The server's output only says that one is waiting.
- The server keeps its own copy of what was reported, so deleting it doesn't destroy the
  evidence. Nobody can download that copy. Only the command on the machine opens it, and each
  time is noted. The note is a memory aid: whoever runs the machine can change the database.
- Files that only a report keeps don't count for the person who shared them, because that would
  tell them of the report. So that nobody can fill the server by reporting and deleting, reports
  can keep at most half of the space for files, and those for moderators half of that. Each
  person has a limit too. Beyond it, a file goes with its message, and the report says so. Someone
  with a helper could use up their own limit on purpose. The text, name and size stay even then.
- What a report shows from private messages is a claim. Their encryption stays as it is, and
  the server can't check the text.
- When a moderator hides a message, the log says that they deleted it, as for any other. Only those who may
  know of the report see that there was one.
- When the host hides a message with the command, the log says nothing, because that entry could
  only come from a report to the host. A moderator who notices the gap could guess it. We accept that,
  because the message has to go at once.

[Decision 0018](decisions/0018-reports-copy-and-serious-ones-to-the-host.md) has the reasons.

## Deleting many messages at once

The server can't tell a stolen moderator's account from its owner. So it limits what one can
destroy, and keeps a record.

- The account must rank above the author and have the permission, both in each channel. It is told how
  many it can see but not delete, and nothing about channels that it can't see.
- One account can delete 20,000 messages in a day this way, on each server. The count is in the
  database, so a restart doesn't reset it. Deleting messages one at a time is not counted. The
  usual limit for requests holds there.
- The log gets who, whose, the channel and the numbers, in the same transaction. The server also
  notes the ids of the messages for as long as the entry, but never what they said. Only whoever
  runs the machine can read that list.
- What was copied from a message goes with it, in tasks and decisions. So do its poll and answers.
- The copies that [reports](#reports) keep stay as they are. A message that a report hid can't be shown
  again afterwards.
- What keeps an account from being stolen is the second step at sign-in, and signing out a lost
  device.

## Sound packs

A sound pack holds the app's own sounds, such as those for muting and joining. People use packs
from others, so a pack must not be able to run anything, hurt anyone's ears or hide what the app
has to say.

- A pack holds only bare samples under fixed names, at most 3 seconds each. There is no audio
  format to decode. The server and the app both refuse a file with any part they do not know.
- The sound that says someone records and those of whispers can't be in a pack.
- The app makes a sound quieter if it is louder than speech in a call. It does that itself,
  whatever the server or the app that made the pack did.
- The app refuses a pack if its sound for muting, unmuting, deafening, undeafening or "Still
  there?" is almost silent, or so low or high that hardly anyone would hear it. It can't tell
  whether a sound suits its name, so people should listen to a pack before they use it.
- Only members of a server can load its packs, and a browser would save one and not open it.

## Shared saves

In the app, only the unpacking is built, and nothing uses it yet. A save is a zip file that another member
made, so the app treats it like any stranger's file:

- **Nothing lands outside the folder.** Names that lead elsewhere, links and special files are
  refused. Before each file, the app checks where its folder really is, and it never writes over
  a file.
- **All of it or nothing.** The app looks at every name and size first, then unpacks into a new folder,
  and only then puts it in the place of the old one. What was there is put aside next to it. The
  last 3 stay.
- **Limits:** 20,000 files and folders, 1 GB for a file and 2 GB for all of them, and 4 MB for the list of
  names. A save over 64 MB may be
  at most 100 times as large as its zip file. The app stops where a file says it ends, whatever is
  packed in it.
- **One way to read it.** The app takes only plain zip files, without gaps, comments, passwords or
  extra fields. The list and the files have to say the same. Each file is checked against its checksum.
- **Names** that Windows changes or takes for a device are refused on every system, and so are two names
  that differ only in capital letters, and signs that turn text around.
- **Shortcuts, and files that Windows or Linux acts on by itself,** such as `.lnk`, `.url`, `.desktop`
  and `desktop.ini`, are refused with the whole save. The app has to say which file it was. Whatever sends
  a save has to leave them out.
- **Null9 never opens or starts anything from it.** No file gets the right to run on Linux. On Windows
  each gets the mark for files from the internet.
- **Whole drives, home folders, and folders of the system** can't be used, nor can folders with keys such
  as `.ssh`, or Null9's own. The app also checks where links lead, and
  asks Windows where someone moved Documents and the like. The list can't know every such folder.
- **If the power goes while a save takes its place,** the old one can be left next to where it was, with
  nothing in its place. The app can find it there.
- **Not promised:** that the game reads a save safely. A bad one could still harm the game, and the app
  has to say so and name who made it.

The app reads the zip file with its own Dart code. Dart's own library unpacks the content.

The server has [its part](server-api.md#shared-worlds):

- **Nobody overwrites anyone.** Only whoever has the world can give back a save, and only on the save
  that they took. All of it is checked again while nobody else can change the world.
- **It checks a save too,** before it goes into a world: the names, kinds and sizes in the list of the zip file, by the
  same rules. It never unpacks one. What only shows in front of each file and in the content is left to the app.
- **It can't see which folder someone picked.** So it refuses a save with names that are only in a home folder or
  on a whole drive, such as `.ssh` or `NTUSER.DAT`. That catches an app with a mistake. It can't
  know every such name.
- **The checksum** of a save comes before the upload. Nothing else is taken, and the next person's app
  can check it too.
- **Who can't see a world** gets no name, size or count of it, no change and no file. Whoever loses the role while
  they have a world loses sight of it too, and an editor can free it.
- **Everyone who sees a world can load all of its saves,** and so can people with `edit_shelf`. The app has to say how many that are
  before it sends one.
- **Nobody alone can push out what the others made.** The last 5 saves stay, and if all are from one person, the newest
  one from someone else too. Two people together could still do it.
- **Saves are stored as they are,** so the host can read them, and they are in backups.

## Lists of mods

Only the reading is built, for Minecraft, Factorio, Terraria and Valheim. Nothing in the app uses it yet. Mods come from strangers, so the
app treats each one as a hostile file:

- **It only reads,** and only small files with facts about a mod, and the game's list of those that are on. It never runs or writes anything.
  Everything is unpacked in memory.
- **A reader of its own.** The one for shared saves takes only zip files that Null9 made. Most
  mods are written by Java or other programs, which it refuses. This one goes by the list at the end of the zip
  file, and refuses a name that is there twice, passwords, and a file that is not where the
  list says. It never looks into a zip file inside of another.
- **Limits:** 1,000 files and mods, 1 MB for a file with facts, 16 MB for the list of one zip file, and
  512 MB for everything that is read and unpacked. In Steam's workshop and in the folder for
  Valheim, it looks into 10,000 folders, and never in circles. Over a limit, or if a folder can't be read, the list says that it is not complete.
- **Links are followed,** because people and mod managers keep mods in other places with them. Only
  names and versions of mods come out of such a place.
- **Every name and version is cleaned** like the names when moving in, and cut. So are the names of files
  that could not be read.
- **Mods for Valheim are programs.** The app reads the tables in them that describe a program for .NET, and
  takes only what the mod tells BepInEx about itself. It never runs or loads one.
- **A broken file is skipped** and named, and the others are still read.
- **Checksums are not checked.** A damaged file can show a wrong name, and nothing else follows from it.

## Deleting an account

Deleting an account erases what its server holds about the person, in the database and on
the disk. A test fails when a new column in the database is not accounted for. These remain:

- What other people wrote, even about the person.
- A report about them to whoever runs the machine, with its copies and their username, until its
  end date. Otherwise someone could erase the evidence of a crime.
- Backups that the owner of the server made before, until they delete them. If the
  [nightly backups](self-hosting.md#back-up-every-night) are on, they hold deleted things for up to
  4 weeks, or as long as the owner set. That goes for deleted messages and files too.
- The server's own log files, with random ids and network addresses, until newer lines
  replace them.
- What other people's devices saved or remember.

[Decision 0007](decisions/0007-deleted-accounts-leave-no-stand-in.md) says why messages lose
their author.

## Voice messages

A voice message in a channel is a file, unlike a call. Whoever runs the server can listen to it,
and so can everyone who can read the channel. The app says so each time someone records one.

- The microphone opens only when someone presses the button, and only while the app shows that it
  records. It closes when they stop, send, leave the channel or join a call, and on a phone when
  the app is out of sight.
- What was recorded stays in memory until it is sent. Nothing of it is written to the disk, so
  throwing it away or closing the app leaves nothing.
- It goes through no call and no media server. To record, the app opens a connection to itself,
  which only knows this device's own addresses and drops what it gets. The app sends the message
  as [any other file](server-api.md#files), with the same limits, and the permission to attach
  files covers it.
- What others send can be anything. The app loads at most 6 MB of it, and only when someone
  presses play. It plays only a file that has exactly the form that Null9 records: Opus in Ogg,
  one voice, at most ten minutes. It reads the container with safe Rust, checks every packet
  before Opus gets it, and refuses a file that asks to be played louder.
- Playing goes to the person's own speaker and never into a call. During a call with
  loudspeakers, the microphone can still pick it up, as it does any sound in the room.
- **The file says only its length and what was said,** not the device or the system. Its name has
  the length, so that an older app shows it too.

## Saved copies of channels

Someone with the permission can [save a text channel](server-api.md#saving-a-copy) as pages on their
device. The pages hold words, names and files from many people, and a browser opens them, so they
must never do anything.

- **Told first.** The channel and the log are told before the app saves anything. This is a promise of
  the app: someone who can read a channel can always copy it another way.
- **One way into a page.** Only the code in `app/lib/channel_copy/page_text.dart` can make a part of a
  page. It writes all text escaped, and has a short list of elements. None of them runs or loads
  something from elsewhere. Links lead only to `http` and `https`, show their address, and don't tell
  where they were clicked.
- **A rule for the browser.** Each page tells the browser to run nothing and to load nothing from outside.
  This is the second barrier. Chrome and Edge keep to it fully. Firefox does not when a page is opened from a
  folder: a page could still run a script file beside it, or load a picture through `srcset`.
  [Our trial](../tests/saved-pages/README.md) has the details. Our pages contain neither.
- **Files.** Pictures, sound and video that the app knows by their content keep an ending that opens
  them. Everything else, web pages and drawings too, gets `.saved` at the end, so a double click opens
  nothing. Names can't lead to another folder, have none that Windows reserves, and have no signs that turn text
  around. On Windows, files keep the mark that they came from someone else.
- **What it can't do.** A copy is not locked, and nobody can take it back. What is deleted in the channel later
  stays in it. The app says both before it saves. Because people can take themselves out of a message about
  [their days](server-api.md#celebrations) at any time, a copy only says that there was one. A picture or sound can still attack a weakness in the
  program that opens it.
- **On the device.** Until a copy is done, the app keeps its state in its own folder: the channel, the folder and the names of the files,
  but no messages. It is deleted when the copy is done or thrown away.

## The photo wall

People can put pictures from the channels of a server on its photo wall.

- **Nobody sees more than before.** A picture stays in its message. The server shows it on the wall
  only to people who can see that channel now, and leaves no gap for the others. A picture from a
  private message can't go there.
- **The server goes by the name of a file,** and never looks into it. The app checks a picture before
  it draws it, as in a channel.
- **The person who posted it is told,** and can take it off. Nobody else can put it back then.
- **Anyone who can see a picture can say that it shows them,** which takes it off for good. Nobody has
  to prove it, so each person can do it for 20 pictures, then 20 a day. The server keeps who it was in memory
  for 15 seconds, so that they can undo it. The server's log says that it happened, and not who it was.
- A moderator who takes off a picture of someone else is in the server's log.

## Trouble with the microphone

The app tells someone when they are hard to hear or distorted, as
[voice settings](voice-settings.md#trouble-with-the-microphone) describes. For that it listens to their
own microphone, on their device.

- It hears nothing of a closed or muted microphone. The microphone's own track starts and stops
  it, so no part of the app can open one without the other knowing.
- Only three counts leave the part that listens. They are not sent, saved or logged, and nobody
  else learns of the hint.
- It never opens the microphone or changes how loud it is.
- The [check for bad sound](#hearing-oneself-back) uses it too, only while it records the sentence. It
  does so also when the hint is switched off, because the person started the check.

## Night voice

[Night voice](voice-settings.md#night-voice) makes a soft voice louder on the person's own device, before
it is encrypted.

- It never opens the microphone. Who is muted stays muted, and a talk key still has to be held.
- It notices nothing about a closed or muted microphone, and lifts nothing of it. The microphone's own
  track tells it, as for the [hint above](#trouble-with-the-microphone). Opening the microphone by talking
  measures how loud a microphone is that is not muted, with night voice as without.
- Two numbers and a yes or no leave the part that lifts: whether it runs, by how much it lifts now, and
  whether the room is loud. They are not sent, saved or logged. Neither the server nor anyone else is told.
- It opens the microphone at a quieter sound, so others can hear more of the room. The switch says so when
  the room is loud.
- It ends when the person leaves the call, so that nobody is heard from further away the next day without
  knowing.

## Text files

The app shows the start of every text file that people share, and all of it when someone presses it.
What is in it can be anything.

- **It is only text.** Nothing in it is a link, has formatting or runs. A sign that hides something or
  turns text around shows as a mark with its number, such as `[U+202E, turns text]`. That goes for
  characters that a terminal acts on, too. The marks have a color that a file can't give to its own
  words. After 5,000 of them the app shows only a plain sign, so that a file can't make it slow.
- **The app loads at most 1 MB of it,** and none by itself for people who turned off "Load pictures by
  themselves". A larger file shows its start. In a private conversation, a larger one shows only its
  name, because all of a file has to be there before the app can tell that nobody changed it.
- **"Copy" leaves out the characters that a terminal acts on,** and the last line break, so that
  pasting the text presses no keys. The same goes for copying one line. "Save" gives the file as it was sent.
- **A link to a line** has the server's address and the ids of the message and the file, and for a
  private conversation its id. It has no name and no text, and gives nobody access: the server answers only
  people who can see the message, and a private one opens only on a device that has it. Only the app's own
  messages open such a link. The app leaves it alone when another program or a page opens it.
- **A long paste becomes a file on the device.** It is sent like any other file, and encrypted in a
  private conversation. Nothing of it is written to the disk before.

## Invites as links

An invite can be a link to a page of the server it is for, `https://voice.example.org/invite#code`. A
picture code holds the same link.

- **The code stands behind the `#`,** which browsers never send. So it is in no log of the server or
  of a web proxy before it. A test opens the page in a real browser and reads all that was sent.
- **The page loads nothing** and sends nothing. The browser allows only the one script and style that
  belong to it. It shows a code only if it looks like one that a server made.
- **The browser may remember the link** in its history, and share that between a person's devices. A code
  that was used up or has ended lets nobody in.
- **Whoever runs the server** can change the page, like everything else on it.
- **The page opens the app** with a link of its own, `null9://voice.example.org/invite#code`. Any page or
  program can open such a link, so the app ignores everything that is not exactly one. It then shows
  the server's address, or in streamer mode that it is another one, and contacts nobody before the
  person says yes.
- **On a computer,** the system starts the app with the link, so for a moment other programs of
  the same computer can see it in the list of running programs. A copy that runs already gets it
  over the session's own bus on Linux. On Windows, it goes only to a window of the same program file.
- **On Android,** another app can say that it opens these links too. Android then asks which one to use.
- **The app draws the picture code itself,** and asks nobody for it. The code goes away once the invite is
  used up or has ended, and streamer mode covers it.

## Guests

A [guest](guests.md) joins one call with a pass and has no account.

- **The server opens only a short list of addresses to them,** and a live connection of their own kind. Everything
  else answers as if nobody were signed in.
- **The link of a pass** works as [that of an invite](#invites-as-links), at `/guest#code`. The app shows the address and
  contacts nobody before the person says yes.
- **The device key is made for this pass alone.** It and the token stand in the system's key store, apart from those of the
  person's own account, and are deleted when the pass ends or the guest leaves, also if the server can't be reached.
- **The app draws the mark "Guest of Ann"** from what the server says, outside of the name, so nobody can type one. A
  dishonest server could still leave it out.
- **Nobody can verify a guest,** because that key is gone afterwards. The call code still shows whether someone listens in.
- **Whoever has the link first can use it.** So a pass works once unless its maker picks more.

## Joining a call at the start

A person can have Null9 join their usual voice channel when they start it. It is off at first.

- **They are always muted,** also if their microphone is usually open. Only they can unmute. A test joins
  with each kind of microphone and checks that it stays closed.
- **Others see them in the channel at once.** The settings say so below the choice.
- **Only a start by the person counts.** A notification, a link, a restart for an update and the start of
  the phone join nothing. On Android, any other app can open Null9 the way the home screen does. That
  leads at most to the chosen call, muted.
- **It never takes a call away.** Null9 first waits until the server says who is in which call. If the
  person is in one on another device, it only shows the channel.
- **It tries once.** If that fails or takes more than 20 seconds, it joins nothing later, because the person may
  have left by then.
- **The choice stays on this device,** with the channel's name, and the server is not told of it. It goes when
  the account is deleted. Signing out keeps it.

## Short commands

The texts that a person saves under a word of their own are among the [settings on all devices](#settings-on-all-devices). So
whoever runs the server can read them, and the file with the settings on each device is not encrypted. The app
says who can read them where they are written, and to keep no passwords there. On a device that stays out of
sharing, they are on that device only. Signing out keeps them, like themes.

- **Choosing one only fills the message box.** Sending takes another press, and the usual rules for
  messages and mentions count then.
- **One that was saved before they were shared stays on its device,** because the app said so then. It has a mark,
  and is shared once the person saves it again.
- **A dishonest server could change a text.** The person sees it in the message box before sending it. Nothing
  else ever uses it.
- **Streamer mode covers them,** on their page and in the list that `/` opens.
- **A private message can't be saved as one** from its menu, because short commands go
  through the server to the person's other devices, and the host could read it there.

## The app's debug log

The app writes down how it is doing, to help find faults, and keeps that for up to 7 days in a file
of its own. The file is not encrypted, and says when this device was in a call. It takes no free text,
so it can't hold messages, names, keys or addresses. The app never sends it. Turning the log off,
signing out or deleting the account deletes it. [Debug logs](debug-logs.md) has the rules.

## What the app contacts

The app talks to the servers a person joins. The one other place that it contacts for everyone is
GitHub, for the list of released versions. It asks when someone presses "Check for updates", and at most
once a day at start if they said yes to that, or once an hour with test versions. The app asks once, sends nothing before the
answer, and has a switch in its settings. GitHub then sees their internet address, as any
website does. The request does not say which version they have or anything about them or
their server.

People who run a server can see its version in the server's settings, and press "Check for
updates" there. That is the same request, from their app, and says nothing about the server.
The server's machine contacts GitHub only if its host turned on
[updates from the app](#updating-a-server-from-the-app) and someone pressed the button, and once when the host
[sets it up with one command](#setting-up-a-server-with-one-command). It tells its version only to accounts that can create servers,
so that strangers can't look for old ones.

It contacts a second place only if the host set up [their own login service](#the-hosts-own-login-service): that one host name, over HTTPS. It
asks it when someone signs in, and once an hour for each device of someone who signed in there. It follows no redirects to other places. In the app, only the
person's browser opens a page there, and the service then sees their internet address and that they use Null9.

It contacts Steam, at `api.steampowered.com`, only if the host turned on [news of games](#news-of-games).

When someone presses Update, the app also downloads the new version from GitHub, which
shows GitHub which version and system that is. The app installs it only if one of the
[update keys](decisions/0006-signed-updates.md) signed it.

Someone who [connects Steam](games-in-common.md#connecting-steam) makes their app ask
`api.steampowered.com` for the list of their games, with a key of their own: when they connect it, when
they press "Sync now", and at most once a day if they turn that on. Steam then sees their internet
address. The key stays in the system's key store, goes to Steam in a header and never in an address,
and follows no redirect. Null9's servers get neither the key nor the Steam account. Without a key store,
the app asks for the key each time.
When they open "Games in common", the app also asks Steam's store which of their own Steam games are for
several people, without the key. That address is not in Steam's documents. The app reads nothing else from the answer.

If a server's host has connected a [Seerr](media-requests.md), its page "Requests on Plex" contacts two more
places, and only for people who use it. Plex gets the sign-in that a person starts there. The Seerr
gets their Plex token, but only after they agreed to its exact address, and then their searches and
requests. Opening the page alone contacts neither.

Someone who [watches a video together](#videos-from-youtube) loads YouTube's player, after they agreed. YouTube and
the other Google addresses that its player uses then see their internet address and which video it is.

When someone sends a link in a channel, their app opens that page once and adds its title, a few words and a
small picture to the message. The site then sees the sender's internet address, as if they had opened it. People who only
read the message contact nobody but the server, and the server never opens a link. People can turn this off in
the settings under Look, and whoever manages a server for everyone there.
[Decision 0029](decisions/0029-the-senders-app-fetches-link-previews.md) says how the app keeps out of private networks. A
preview proves nothing: a changed app can attach any words and picture, so the card names the site from the link itself.

People can choose to get [test versions](decisions/0009-test-versions.md). GitHub signs those by
itself, so whoever takes over our GitHub account could send them a harmful one. A stable app
never gets one unless the person turns that on.

The Updates page also has a button for the list of planned features, a page on claude.ai. The
app itself does not contact that website. The person's browser opens the page after the press,
and claude.ai then sees their internet address. The address holds nothing about them or their
server.

If a server's host has connected [their own AI](own-ai.md), the app still contacts nobody else. The server
passes the question and its thread to the host's model.

If a server's host has turned on [news of games](#news-of-games), the app contacts nobody else either. The
server asks Steam. A person's browser contacts Steam only when they press the link in a post.

## The host's own AI

A host can connect a model that answers questions in the channels where that is allowed. [Asking your own AI](own-ai.md) has the whole design.

- **We take for granted that people can trick the model.** So it can only answer, and only where
  everyone who reads the answer can read all that it was given: one thread of one channel.
- It gets no names, ids or times, nothing from before it was allowed there, and never a private
  message or anything from a call.
- Only the host can say where it is, on the machine itself, and only at a private address. The server checks that
  address again for each question and connects to exactly that one.
- An answer is a message of a kind that nobody can make. The server keeps only letters, digits, signs and
  spaces of it, and nothing that hides or turns text.
- **What the program with the model does with the text is up to the host.** It could pass it on. The app has to say
  that before anyone's first question.

## News of games

A host can let the server post in a channel when a game gets an update. **The server then contacts Steam,**
at `api.steampowered.com`. It is off by default, and only the host can turn it on, on the machine. In the
app this is still behind a switch, "Try what comes after 0.5.0", which only test versions have.

- **What Steam sees:** the internet address of the server, the numbers of the chosen games, and when it asks.
  Never anything about people, the server's name or its version. It asks about each game at most
  every 30 minutes, and only about games that someone chose.
- **Nobody can make the server ask anywhere else.** The address is fixed in the program. No setting changes
  it, no redirect is followed, and only HTTPS with a certificate that counts everywhere is accepted. An
  answer has a largest size and a longest time.
- **What Steam answers was written by strangers.** The server uses the title, as plain text with a limited
  length and without anything that hides or turns text. An answer that doesn't look as it should
  changes nothing.
- A link can only lead to the news at `store.steampowered.com` or `steamcommunity.com`, over HTTPS. Any
  other link from Steam is dropped, and the server puts the address of the game's own news page in its place.
- Games in channels that someone can't see are left out for them everywhere.
- These rules are in one part of the server, `server/src/outside.rs`, for everything that fetches what
  strangers published. A new site needs a security review.

## Updating a server from the app

A host can let the people who run the server update it with a button in the app. It is off by
default. [Decision 0012](decisions/0012-server-updates-from-the-app.md) says how it works.

- Only a separate helper on the machine can install anything. **It is as powerful as root
  there.** The Null9 server can only leave an empty file that means "update now", so someone
  who takes over the server can't choose a version or an address, or give a command.
- The helper installs only a version that is newer and that our keys signed. It checks that
  before it opens the download. An update can't change the helper or its keys.
- It first tries the version on a copy of the database, with no network and none of the server's keys. The copy
  stays on the machine and is deleted afterwards. What goes wrong there is logged without the messages of
  the database, which could hold something that people wrote.
- The button asks for the password again, and for the second step of people with two-factor
  sign-in. So a stolen session is not enough to end everyone's calls.
- After the press, the server's machine contacts GitHub, which sees its internet address.
- **Whoever has our signing key could take over the machine** once someone presses the button.
  The key for stable versions is offline. The one for test versions is at GitHub, so breaking
  into our GitHub account would be enough there. A host has to choose test versions on the
  machine, and is told this.

## Setting up a server with one command

`deploy/install.sh` [sets up a server](self-hosting.md#set-it-up-with-one-command), most often as root.

- **It holds our public keys,** so they never come from the place of the download. It gets minisign in a fixed version, compares its hash, and
  checks the signed list with it, then the package with the list. Nothing of the package is unpacked before that.
- The list has to name the version that it stands for, so an older one can't pass for a new one. Someone who controls our
  releases can still hide the newest versions.
- **Which kind of version it takes is written in the script,** and not decided by what GitHub shows. Until the first stable version
  that is the test version, and breaking into our GitHub account is enough to sign a harmful one. The script and the guide say so.
- **The script itself is the weak point.** It comes from the repository, as the guide with its hash does, so whoever can change `main` can
  change both. The hash finds a download that is broken or not the one of the guide. This is the same trust as in building from the source.
- It opens nothing to the internet by itself but the server, and never changes a firewall, other containers or a server that is there.

## Game servers

A host can let a server show the group's own game servers, and let people restart them. Both are off by
default. [Decision 0020](decisions/0020-restart-game-servers-from-the-app.md) says how it works.

- **The Null9 server contacts no game server.** A program of its own asks those that the host listed in a
  file on the machine. Nobody can add an address in the app, so a stolen account can't use this to
  search the host's network.
- That program reads what strangers may send. So it has no secret, no database and no control over
  Docker, and can't reach what listens only for the machine itself. It can reach the host's network
  and the internet, as any program in Docker can.
- That program and the Null9 server both cut and clean the words that a game server sends. A game server can still lie about
  itself.
- **Names of players** stay out unless the host turns them on for that game server. What was asked
  is replaced twice a minute, and is not logged or stored in the database.
- The address to join is visible to all members of a server that shows it. The address where the
  program asks is not.
- **Restarting is a second program, with Docker's socket,** so it is as powerful as root. It has no
  network. The Null9 server can only leave it an empty file with the id of a game server.
- It goes through the host's own list, restarts only a container that runs and is listed, and never one
  of Null9's own. **Someone who took over the Null9 server can restart the listed game servers, each
  once in 10 minutes, and nothing else.** That program keeps those times where the Null9 server can't write.
- It takes the permission `restart_game_servers`, which only the owner and administrators have at first.
  The server's log says who did it, and members who see the game server see who was last.
- **The app checks an address before it hands it on.** Only a host and a port get through, and nothing that leads back to the
  person's own device. Steam gets a numeric address. A name is looked up only when the person presses "Join",
  so that opening the page tells nobody who looked.

## Cameras

The picture of a camera is encrypted with [a key of its own](call-keys.md#cameras), which only
the people in the call have. Nobody who runs a server can see it.

- **What the server can see:** who has a camera on and when, in which sizes and how fast it is
  sent, how much data that takes, and whose app receives it. How much data a picture needs says
  something about how much moves in it.
- **Only the person can turn their camera on.** They see their own picture first, and nothing of
  it is sent until they say so. No server and no moderator can turn it on, or on again. The
  server can end it, and does when they lose the permission.
- **What is behind a person is hidden on their own computer,** if they choose that, before the picture
  is encrypted. If that fails or is late, [no picture leaves](cameras.md#what-is-behind-a-person). It is
  no promise of privacy: in a trial, a clear piece of the room showed in 16 % of the pictures. The app
  says so at the choice. The server can't see the choice, but that the track is muted for a while.
- **Everyone in the call who receives a picture can keep it,** with any program that films a
  screen. The app promises nothing about that.

## Choosing what to share

While the window for sharing a screen is open, and once in a
[check for bad sound](#hearing-oneself-back), the app tests how fast
it can send to the Null9 server. The person who runs the server can see that person's upload
speed and that they opened the window or ran a check. The test holds only random filler, which the server
throws away, and nothing from the screen. The result stays in the app's memory until the
window closes. It is not saved, logged or sent anywhere.

On Android, the system asks before every share and shows its own sign while it runs. The
pictures go through the same keys and the same gate as those of a computer. In a call, or while
viewers hear the person, a share also keeps the microphone working beside other apps. Muting and
the voice's own keys stay as they are. A share ends when the screen turns off. Notifications and
passwords being typed can show in the picture, and the window for sharing says so.

### The pause card

A person can cover what they share or stream with a card, and the app says when viewers see nothing of the screen any more.

- **It is not at once.** Pictures already on their way still arrive, and the app shows "Covering your screen" until the share part has
  confirmed it. So it is for something private that comes next, not for taking back what was seen.
- **The card goes out like any picture,** encrypted with the same key. The server isn't told that there is a card. Where the
  app captures the screen itself, the picture stops instead, and the media server and viewers learn that the share is paused.
- **The sound of the computer is silent meanwhile,** unless the person chose to keep it. The microphone never changes.
- **A new share or stream starts without the card.** The button, the key and a program with the switch for it take it away.
- **Words, color and picture** stay in the app's settings on this device. Viewers get them only as the card.
- **It can't undo a recording** or what a changed app of a viewer keeps.
- **The last seconds that a viewer's app could keep** go away at once when the share is paused. Nothing in the app keeps any
  yet. The card of the share part looks like any other picture to a viewer, so before something keeps them, viewers need a
  sign that it is on.

### A part of a screen

A person can share [only a part of a screen](../app/share_part/README.md#a-part-of-the-screen). The rest never leaves the share part.

- **Each picture is cut before it is scaled, encoded or encrypted.** Without a frame, or if the app isn't sure where it is, nothing goes out, and never the
  whole screen. Where the share part can't cut, the share fails.
- **The person draws the frame on a picture of their whole screen.** That goes from the share part to the app only. It is made only while the page
  with the frame or, under Wayland, the preview of one's own share is open. It is in no log and no file.
- **While the frame moves, viewers see the pause card.** If the screen changes its size, the share part stops by itself at once, and the app
  puts the card up until the person has looked at the frame. No key and no other program takes the card away before that.
- **It doesn't protect from what moves into the frame,** such as a notification or another window. The app says so beside the frame.
- **Viewers aren't told** that it is a part. The size of the picture can give it away, because it is not that of an ordinary screen.
- **Sound isn't cut.** Viewers hear what the whole computer plays, if the person shares sound.

### Apps that cover a shared screen

On Windows, a person can choose [apps that cover their screen](../app/share_part/README.md#apps-that-cover-the-screen). While a window of one is open
on a whole screen that they share, viewers see the pause card.

- **A picture goes out only after a check that came after it,** and that found no such window. After the last sign of one, nothing goes out for a second.
- **If a check fails, the picture stops** until the person asks for another one. If the share part doesn't run, a whole screen isn't shared at all while
  there is a list.
- **The share part decides, not the app.** The app only puts the card up. An app that is slow or wrong leaves viewers with the last picture from before.
- **No key and no other program takes the card away** while the window is open.
- **It is a help, and no promise.** It doesn't see a page in a browser, a notification, the taskbar, or an app that another program shows, and it knows
  an app only by the name of its file. It doesn't stop the sound of one that has no window open. The app says so beside the list, always.
- **The list stays in the settings of this device.** It tells which bank or password manager someone uses, so it isn't synced, logged or sent, and viewers
  and the server see only a card like any other. Streamer mode hides its names in Null9's own windows until a press. Other programs of the same person can read the file, like all settings.
- **Adding an app looks at the open windows** and the names of their programs, only while that window of Null9 is open. It reads no title, and keeps
  nothing but what the person chooses.
- **Where it can't work, Null9 says so:** under Wayland and for a stream from OBS.

## Watching a share

An app that asks to watch says which picture formats it can play besides H.264 and VP8, H.265
and AV1. Every app for Windows and Linux plays AV1, so that says no more than the kind of device.
H.265 says that this is a Windows computer whose graphics card decodes it, which most from the
last ten years do, and that the person left "Decode streams on the graphics card" on and tries
what comes after 0.5.0. The server passes it on to the app of the person who shares and to nobody
else. It keeps it in memory only until that person's app has let the viewer in, and never writes
it down. It passes on only names that it knows, and refuses a list of more than 8.

## Videos from YouTube

[Watching together](watch-together.md) shows YouTube's own player, which runs YouTube's code.

- **Nothing of YouTube loads before the person agreed,** after they read that YouTube sees their internet
  address. Another member can't cause it.
- **The system's web view runs that code in programs of its own,** without the app's keys, files,
  microphone or camera. Under Linux the app opens it only if WebKit's sandbox works.
- **Only YouTube's script and player load in it.** A link opens in the browser, after a press and only if
  it leads to YouTube.
- **YouTube's code can lie to the app.** The app takes a state, a position and a few fixed words from it, and
  uses them only to keep this player in step. Nothing of it goes to the server or other members.
- **Members and the server send 11 characters,** never an address. The server and the app both check them.

A share can go out [in two sizes](watch-keys.md#two-sizes), sharp and light, both encrypted for the same people. The media
server learns which one each viewer gets, and so roughly how large the picture stands on their screen and whether their
connection is slow. Nobody else learns it, and the sharer's app doesn't show it.

## Hearing oneself back

The server can open a private room in which someone hears their own voice come back from it, as
[server API](server-api.md#hearing-oneself-back) describes. The app uses it to find
out why a call sounds bad, once the person presses "Start".

- **The server can't listen.** The app makes a key for each check, gives it only to its own two
  connections, and never sends, saves or logs it. There is no call key in it.
- **Nobody else gets in.** The two ways in go only to the device that asked, one only sends and the
  other only receives, and the media server refuses a third connection. The app stops sending when it sees
  anyone else, in case the server doesn't keep to this.
- **The call can't hear it.** The server closes the person's microphone for the call before the
  check starts, so a mistake in the app can't let the test into the call.
- **It ends by itself.** The server closes the room after a minute at the latest, also if the
  app crashed or the server started anew.
- **If it breaks off, the person stays muted.** That is so after a crash, a lost connection or when
  someone else got in. When it ends as it should, the microphone is as before, unless the person or
  a moderator muted it meanwhile.
- **No whisper goes out meanwhile.** The server closes only the microphone of the call and the one
  for viewers, so the app keeps the connections for whispers silent.
- **Nothing is kept.** The sentence stays in memory until the check ends. The result stays on the
  device until the window closes. Copied, it has no names, addresses or names of devices.
- **What the server can see:** who runs a check, when, and how the connection does.

## Speech

`app/packages/speech/` turns text into sound for [reading messages out
loud](https://github.com/Sinoffate/null9/issues/611), and for
[typed lines in calls](#typed-lines-in-calls).

- **On the device.** Windows does it with its own voices, inside the app's process. On Android,
  the app only lists and uses voices that say that they need no network. We can't check what
  Windows or the speech service of a phone does with the text beyond that.
- **The voice on Linux is built in.** It is Flite, C code from Carnegie Mellon University that
  has not changed since 2022, and it runs inside the app's process. The text can come from other
  people, and tests showed that Flite reads outside its memory on some numbers. So it only gets
  plain letters, spaces and the signs `. , ! ? ; : ' -`, in pieces of at most 300 letters. Our
  Rust code turns numbers and other signs into words first. With such text, memory checks found
  nothing wrong. Flite's code for the network and sound cards is not in the app.
- **Nothing is kept.** The text goes into no log, error or command line. Android wants a file for
  the sound. It lies in the app's private folder, without a name from the moment that the phone
  has it open, and is gone when the phone is done.
- **It plays nothing.** Whoever asked gets the sound, and decides where it goes.

`app/lib/read_aloud/` reads new messages to a person who turned that on, in the channels that they
picked:

- **Only they hear it.** The sound goes to their speaker, like the app's other sounds, and never to
  a microphone track, share, stream or recording. `app/integration_test/read_aloud_test.dart`
  checks that in a real call. With loudspeakers, their microphone can still pick it up, and the
  settings say so.
- **Left out:** what is between `||` and `||`, which is how a spoiler will be written, code and
  addresses.
- **Private messages** are read only if the person turns that on too, and never in
  [streamer mode](#streamer-mode), also when it lets notifications through. Requests, blocked
  people and conversations without notifications are left out.

### Typed lines in calls

`app/lib/type_to_talk/` lets a person type a line that a computer's voice reads out to everyone in
their call.

- **The text stays on their device.** It is in memory until it was read or the call ends, and in no
  file, log or error. A line that failed goes back into their own box.
- **The sound goes out like one from the soundboard**, on the same encrypted track, with the same
  key and the same limits. It needs the permission to speak, a moderator's mute stops it and drops
  the lines that wait, and the microphone stays as it was.
- **The media server can see that it is a typed line**, how long it lasts and when, but not what it
  says. The track's stream has the name `reads-out`, so that others see "Reads out" next to the
  name. The track starts again whenever a line follows a sound, or a sound a line.
- **That mark is only the word of the sender's app and the media server.** A line is as loud as the
  listener set that person, and the volume for soundboards does not count. So a changed app or
  server can get a sound past that volume by marking it as a line. It gets no louder than the
  person's voice could be, and turning the person down or off works on it.
- **A computer's voice says nothing about who typed.** It is as sure as the voice of that person:
  the key belongs to their device, but no one hears that it is them.

## Buttons on headsets

Pressing the button on a headset can mute, unmute or leave a call. It does nothing until the
person chooses that, and only during a call.

- **It can open the microphone in a pocket.** So a sound always says whether the microphone is
  open or muted, also for someone who turned such sounds off. On Android, the notification of a
  call says it on the locked phone too.
- **It does only what the button on the screen does.** Someone muted by a moderator stays muted.
- **The system can say "unmute" without a press.** Windows does so when a call begins. The app
  drops that, and anything that asks for what is so already.
- **The system learns that there is a call,** as with a phone call. It gets no names, neither of
  people nor of a channel. On Android the call is not in the list of calls.
- **While the phone rings or is in use,** the button belongs to the phone.
- **During a call, a service on Android keeps the microphone** while other apps are in front or the
  screen is off. Its notification shows all that time. It has no names, because everyone can read
  it on a locked phone.
- Trying the button in the settings changes nothing in a call.

## Pictures that nobody can see

A viewer's app doesn't ask for a picture that is off the screen: scrolled out of sight, on another page,
on a phone with its screen off or another app in front, or in a minimized window on a computer.

- **The media server can tell when someone stops looking,** and when they look again. So it can guess when a phone
  lies dark or a window is minimized. If nobody else watches, the app of the person who shares may notice it
  too. Nobody is told.
- **The keys, the group and the list of viewers stay as they are.** Someone who doesn't look still counts as a
  viewer, and their sound goes on.
- **The checks of the encryption go on** as often as before, also in the dark.

## Making way for a phone call

When an Android phone rings during a call, Null9 closes the microphone and plays nothing of the call
until the phone is free again. It is on at first, and can be turned off.

- **The microphone stays closed afterwards,** until the person presses "Unmute". Somebody may still
  be talking to people in the room.
- **One switch is an exception, and it is off at first.** With it on, the app opens the microphone
  again, after a sound that says so. It opens only one that this phone call closed. It stays closed
  if the person or a moderator had closed it, or if anything about it changed meanwhile: another
  microphone, a mute, a lost right to speak, a call that was joined while the phone rang. The text
  beside the switch says it.
- **The camera goes off, and a shared screen turns black.** Both stay so until the person turns them
  on again. The phone says that it rings only once it does, so viewers can see the first moment, such
  as who calls. The app says so where a share starts.
- **The app learns only that the phone rings or is in use.** Android tells that to every app without a
  permission, and not who calls. Nothing of it is kept, logged or sent. Others see the usual signs for
  muted and deafened.
- **A phone that rings silently** may count only once the person answers. Until then the call goes on
  as before, and so does a shared screen.
- **The notification on a locked phone** can't open the microphone after a phone call. It only opens
  the app.
- **Calls in other apps** don't count, because Android doesn't tell them apart from ours.

## Words in pictures

The app can read the words in a picture that someone is about to send, so that people find it
later ([#909](https://github.com/Sinoffate/null9/issues/909)). A picture can come from a
stranger, and what reads it is C and C++ code. So:

- **On the device.** The server never reads a picture. On Android nothing does yet.
- **The app opens the picture itself,** with the same checks as for every other one, and makes it
  smaller if it has more than 16.7 million pixels. Only grey pixels go on, never the file. On
  Windows, Flutter asks the system's own decoder about a picture that its decoder refuses, here and
  everywhere else in the app. So a damaged picture can open there, and its words are read.
- **A program of its own reads them,** [null9-words](../app/words_part/README.md). It is new for
  each picture and locked in before it gets a pixel: no files, no network, no other programs, no
  new machine code, and at most 384 MB of memory. On Linux it may only use nine calls to the
  system. On Windows it is in an AppContainer without any permission. Where the lock fails, nothing
  is read.
- **After 3 seconds** it is ended from outside, whatever it does.
- **All or nothing.** An error, a crash or too little time gives no words, never some of them.
- **Its answer is text from a stranger.** It is checked for size and for characters that nobody
  can see. It must only ever be shown as plain text, and go into no file, log or command.
- **Only what is sent is read,** the very same bytes. A picture that was changed or covered first is read
  again, so nothing covered is in its words.
- **The sender decides.** They can see the words and take them out before sending, and take them out
  later. A setting under "Files" turns reading off. Words that aren't there 3 seconds after pressing "Send" are
  left out.
- **In channels only.** Words in private messages belong inside what is sealed. Until the app can
  do that, it doesn't read pictures there.
- **Nothing is kept.** The picture, the words and errors go into no log, file or command line. A
  crash leaves no copy of the memory.

What the lock does not stop: on Windows, a picture that takes over Tesseract can still try the
kernel itself, and services that let such a container in. Wrong words can't be ruled out either,
so a search result always shows the picture.

## Streamer mode

While a device shares or streams a screen through Null9, the app there hides what a viewer
could misuse, and shows no notifications of messages or [events](server-api.md#events), no pokes,
no warnings about the [host's machine](#how-the-hosts-machine-does) and not that
[someone went live](server-api.md#following-someones-streams). A person can also keep this on,
for streaming with another program, or turn it off.

- **Hidden:** the addresses of the server and its Seerr, the host's contact, the person's own username in their
  account and profile, invites, the QR code and key of an authenticator app, recovery codes,
  addresses and passwords on the [game shelf](#game-shelf), and the names in a certificate. Copying still works, and "Show anyway" shows one of them.
- **In messages and statuses,** the app takes out invites and the address of this server. That is
  a help and no guarantee: a picture, a file, the title of a stream or an address written in
  another way still shows. So does what the person types.
- **Knocks on a call** are held back too, with their notification, their sound and their card. A
  switch lets the app say that someone knocks. It names nobody, and only the page of the call says who it is.
- **Never hidden:** warnings about encryption, recording and the microphone, and who watches.
  Someone who asks to watch, and a call that the app ended, still make a notification. Those
  name nobody.
- **People going live** can be turned on for streamer mode. It then says "Someone you follow is
  live", never who, where or what. This also holds for someone who shows messages there.
- **The sign-in screen** hides only passwords, because people have to see which server they
  type in.
- It changes nothing for anyone else, and the server is not told.

## How a stream went

After a stream, the app shows the person [how it went](streams.md#how-a-stream-went). All of it is counted on
their device, and neither the server nor anyone else is told.

- **No viewer is kept.** Their ids are in memory while the stream runs, and only two numbers are left at the end.
- The last ten are in the app's settings on the device, with the title and the id of the channel. They are
  deleted when the sign-in ends, and another account never gets them.
- Nothing about it is logged. The line about it waits while [streamer mode](#streamer-mode) is on.

## How the host's machine does

The server keeps [numbers about its machine](server-api.md#health-of-the-machine) for 7 days, to warn the host
before something runs full. Only accounts that can host see them, and they go nowhere else.

- One of them is how many people were in calls, every 10 minutes. It never says who or in which channel. On a small server
  it still shows when calls took place. The host can also find that in the [logs](childrens-privacy.md) of
  the server's parts.
- The app keeps the ids of the warnings that it showed, so that none comes twice. They say nothing about the
  machine.
- The server reads only what any program on the machine can. It has no control over Docker.

## Which game someone plays

People can let others on their servers see which game they play. It is off on each device until
they turn it on. While it is off, the app opens nothing, and looks at no programs unless the
person turned on [settings for each game](#settings-for-each-game). Then they pick the games.
Every game that the app finds starts turned off, also one installed later, and nobody sees
anything of it until the person picks it. One switch picks all the games found so far, or none.
A game that they add by hand counts as picked.

- The app compares the paths of running programs with the folders of the games that Steam and
  the Epic launcher installed, and with programs that the person added. It asks for nothing
  else of a program, and all of that stays on the computer.
- It sends the game's name, when it started, and what the game says about itself: up to two
  lines and the size of the party. Never a path, a process or what else is installed.
- Games say this over the local connection that they use for Discord's app. The app answers
  there only while a game is picked and no other program has that name. It is closed to other computers and to other
  people who use this one.
- Someone who chooses a game for the news in a channel gets a list of the Steam games on their computer, whether
  they share what they play or not. The app reads Steam's own files for it when that window opens. The
  server learns only the game that they choose.
- What a game says counts only if the system says that it comes from a process of a game that the
  app found by itself. The name never comes from the game. Pictures, links, buttons and the
  secrets for joining a match are thrown away, so nothing is loaded from anywhere. No game learns
  who the person is.
- This text is cleaned like a display name, and shown as plain text. A changed app can claim any
  game, as it can any display name, so it proves nothing about anyone.
- The server keeps it in memory for as long as that device is connected. If the person joined in the
  [stats of a group](#stats-of-a-group), it also counts the game there.

## Stats of a group

People can join in the stats of a server: hours together in calls, the games played most and the longest
calls. Nothing is counted or stored about anyone who did not. No app offers it yet
([#715](https://github.com/Sinoffate/null9/issues/715)).

- **What counts:** the time while at least two people who joined in are in the same call, from then on. The
  channel for people who are away does not count, nor does a game that the person does not
  [show](#which-game-someone-plays).
- **What the server stores:**
  - Who joined in, without when.
  - For each of them, one number of seconds for each month.
  - For each game and month, one total of everyone together, and how many people played it. Never a row
    for each person with hours, also not without a name.
  - Who played which game this month, without hours, only to count them. The server never sends it to
    anyone, and deletes it when the month is over.
  - The ten longest calls of each voice channel, with the month and those of the people in it who joined in.
  - No time of day or date other than the month.
- **Ten calls for each channel, not for the server,** because with one list, a missing entry would tell
  people about a call in a channel that is closed to them.
- **Hours of others** go out only if at least three people were counted in that month, and those of a
  game only if at least three of them played it. The server rounds them to tens, and also sorts games by the rounded
  number. Fewer than three gets the same answer as nobody.
- **Someone who leaves and joins in again** is not counted as another player. The number of players is the most
  that the list held at once.
- **Leaving** deletes at once the person's own totals, their name on the calls, and what they played this
  month. A call with fewer than two names left goes too. Leaving the server or deleting the
  account does the same. The totals of games stay, because nobody can tell whose they were.
- **A call names nobody for time from before they joined in.** When someone who joined in during it is counted, a new
  call begins in the list. One also begins when fewer than two of those who were in it are left in the stats, so a
  deleted call can't come back.
- **What others can still work out:** someone who asks for the page again and again sees when a rounded number
  changes, and then knows the exact sum at that moment. Two of three people who put their own hours
  together can then work out those of the third. The hours of a month are also the sum of those who are in the stats
  now. When someone leaves, that rounded sum gets smaller, also for past months. Someone who looked before
  and after can guess roughly how much that person had.
- **After a year,** the server deletes the totals of a month and its calls. A game that fewer than three
  people played goes when its month is over, because nobody can get to see it.
- **Nobody is told who joined in,** not the owner either: it is not in the log and makes no event. Only the others who
  joined in can see it, from the names on calls. Whoever runs the machine can read
  all of it in the database.

## Programs that control Null9

People can let scripts and button boxes press a few buttons of the app. [The guide](control-from-programs.md)
lists the commands. This part comes after 0.5.0.

- **It is no protection from a bad program.** Whatever runs as the person can press keys, read the screen and use the
  app as they do. The keys are there so that the person sees what each program did, gives each only what it needs, and
  takes out one alone. The app says so above the list, always.
- **Nothing listens** until the person turns it on and adds a program. Then it is a named pipe on Windows and a socket
  in the person's own folder on Linux. Only the same user of the computer can open it. It is no network address, not
  even one of this computer alone, so no web page can reach it.
- **A key is 140 random bits.** The app shows it once and keeps only its SHA-256 hash. The `null9` command reads it
  from a file or from its input, and never takes it as an argument, because every user of a Linux computer can read those.
  On Linux it refuses a file that others can open. On Windows it doesn't check: there the person's own folder keeps
  others out, and a file elsewhere needs its permissions set by hand. The command sends
  the key only after the system has confirmed that the same user runs the other end.
- **The list of commands is short.** None starts a share or a camera, reads or writes messages, changes settings, or does
  anything to other people. Unmuting, joining with an open microphone, playing sounds and taking the pause card away are off for each program until the
  person allows them. A mute by a moderator stays.
- **A program learns only** whether the person is in a call, muted, and covers what they share with the pause card. Every refusal says the same. A refused channel
  also takes at least a second, whether it is unknown, hidden or full. A server that answers more slowly than that could
  still give away that there was a channel to ask for, which the person can join anyway.
- **Too many commands** stop a program until the person lets it go on. All of this runs apart from the app and its calls.
- **On Windows, scripts start the app in any folder.** So the app tells Windows first of all to look for no DLLs in
  the folder that it was started in. Its own stand next to it, and Windows looks there first.
- **The link of an invite is never a command,** because a web page chooses what stands in it.
- **This device keeps** the programs with their names and switches, and the last thing that each did, such as the name of
  a channel it joined. Nothing of it goes to the server or into a log.

## Settings for each game

People can give a game a talk key, a way to open the microphone and volumes of its own. Null9 uses
them while the game runs, and the normal ones again once it ends.

- **It has its own switch,** which is off on each device until the person turns it on. It does not turn
  on showing others which game someone plays, or the other way round.
- While it is on and a game has settings, the app compares the paths of running programs with the
  places of just those games. It asks for nothing else of a program. While it is off, or no game has
  settings, it does not look.
- What Steam and the Epic launcher installed is read only when the person opens the window to add a
  game. While this is on, the page with the list also looks whether the games in it are still there.
- It tells neither the server nor anyone else. These settings stay on the device. The volumes of
  people in them are erased with the account.
- **A switch never opens the microphone.** If the person had to hold a key before and their voice
  would open it now, the app mutes them first, and
  says why until they unmute. If muting fails, it does not switch.
  After a switch outside a call, the next call starts muted, until the person unmutes themselves.
  A restart of the app forgets that, and calls then start as the settings say. A
  talk key that is down already counts only from the next press.
- The switch waits while the person holds a key to talk or whisper, is deafened, or joins a call.
- A talk key that is also a hotkey is left out, so that one press never does two things.
- **On Wayland,** only volumes switch, because the desktop would ask about the keys each time.

## Where someone hears others from

People can place the voices of a call to their left and right. The app changes the sound after
decryption, and keeps the places on the device.

- Neither the server nor the others learn who was placed or where. The app asks the media server for two
  channels for all voices of a call or for none, so its question says nothing about anyone.
  The media server can see from it that someone's app has this feature.
- The places are erased with the account.

## A status

People can say that they are away or do not want to be disturbed, and add a few words. Only people
who share a server with them see it.

- The server stores only the newest one. It keeps no history, and the log does not mention it.
- Words with an end are shown to nobody from that moment, and the server then erases them. The app
  does not have to run. Until a backup is deleted, they are still in there.
- The words are cleaned like a display name and shown as plain text, without links or mentions.
- "Do not disturb" chosen in the menu tells others. The switch under "Notifications" does not.
- **Being away by itself** is off on each device until the person turns it on. While it is off, the
  app does not read whether the device is used. While it is on, it asks the system how long nobody
  used the computer, or how long the phone's screen has been off. It never sees keys, clicks or
  what is on the screen.
- The app sends only "used" or "not used for 10 minutes". Others see "away" once every connected
  device says so, but not since when. The server keeps it in memory for as long as the device is
  connected, and never stores or logs it.
- The server can note such times all the same if its host changes it, as with who is online.
- There is no way to seem offline while connected, because calls and typing would show it anyway.

## Whiteboards

A whiteboard is opened in a call, but it is not protected like one. **The server can read it,** because
it puts what everyone draws in one order and gives the whole board to people who come later.

- The app says so beside the board's name the whole time it is open, and never calls a board encrypted.
- Only people who can see the channel get a board or its picture. The server checks again
  whenever permissions change, and ends the connection of someone who lost the channel.
- Drawing takes the permission to write in the channel and to join its calls. The server decides who drew
  a shape, whatever an app says. People take away only their own, except for whoever opened the
  board and people who may delete messages.
- The server takes only kinds of shapes that it knows, within fixed sizes, and limits how much a
  board holds and how fast each person can draw. Words are cleaned like a display name and shown as plain
  text.
- A board that nobody kept is deleted with its picture 10 minutes after the call is empty. A kept one
  stays until someone deletes it, its channel or its server. Backups can still hold either.
- What is on a board, and what it is called, never reaches a log.

## Forms

- Everyone who can see a channel reads the answers, as with any message there. The window says so and asks for no
  passwords in it.
- What someone typed and has not sent yet is kept unencrypted in the app's settings file, so that closing the window
  loses nothing. Whoever can read that person's files can read it. Sending the form or signing out erases it.
- Files added to a form are not kept there. They stay in memory until the app closes.

## Notifications

No other company passes notifications on, so none can see them, or that there are any.

- On Android, the app keeps its own encrypted connection to the Null9 server. The network
  that the phone uses can see which server that is and when something is sent, but not what.
  The person who runs the server can see when the phone is connected, and its internet
  address.
- The server checks what a person may see each time it sends a notification. Signing out, or
  ending the session from another device, closes the connection and clears the
  notifications.
- A locked phone shows that there is a new message, that someone they follow is live, or news
  about an event, a game or a game night, without names or text. The person can choose to show
  them. The title of a stream never shows there. The buttons of a notification about an event, a
  game or a vote, such as "Not coming", are not there then. Where the text shows on a locked phone,
  Android 12 and newer ask to unlock it before a button does anything.
- The text is never written to a log or a file by the app. Android and Windows can keep a
  history of notifications of their own, if the person turned that on.
- The sleep timer of a call runs on the device alone, and tells the server nothing but that the
  person left. To know who has been quiet, it uses only what the call already tells the app about
  the person's own voice: it opens no microphone, and hears nothing from one that is off. Its
  notification names nobody and no channel. So a locked phone shows it whole, and anyone who holds
  the phone can press "Stay" or "Leave now" there.

### Voice channels on the home screen

On Android, a widget can show who is in up to 4 voice channels that the person chose. Others can
read a home screen, so there is a choice to show numbers in place of names. Streamer mode always shows
numbers.

- The phone asks the server over the connection above, at most once a minute, and only while the phone
  is unlocked with its screen on. The server learns which channels are on the home screen, and when the
  phone was in use. It stores and logs neither.
- The server checks each answer against what the person may see then. A hidden channel looks like an
  empty one.
- The app keeps the names in memory only, and the widget drops them after 30 minutes without news and after
  signing out. The names of the chosen channels and their server are in a file that other apps can't read.
- From Android 16 on, the widget stays off the lock screen. If a phone shows it there all the same, it has
  numbers only.
- Any app can open Null9's screen. A secret that only the widget has keeps them from making it join a call.

## Gamepads

In [big screen mode](design/big-screen-and-control-pad.md#big-screen-mode), a gamepad can mute, deafen and
hold the microphone open.

- **Null9 opens gamepads only while that mode is chosen and its window is in front.** Linux would let it
  read them all the time. While the system hasn't said whether the window is in front, they stay closed.
- **Whoever holds a button to talk is cut off** when they let go, when the gamepad is gone, and when
  another program comes to the front. What is held when Null9 comes back doesn't count. With a mouse or a
  finger it also ends when the call has to reconnect, or when something opens over the button.
- **What appears by itself takes no press for a second,** so a press meant for a list can't let anyone in.
- **On a TV nobody is heard.** While the big screen is chosen there, Null9 neither asks for the microphone nor
  opens it, also for a voice message or to test it. Choosing the big screen in a call closes it at once. Someone who then chooses the normal view in a call stays muted until they unmute.
- Which gamepad it is stays on the device. Null9 looks only at its maker and model number, for the signs on the
  buttons.

## Planned, not built

These have a security design. Nothing of them is built yet, except where it says so:

- [Linked servers](linked-servers.md), where two groups share a channel
- [A spare server](spare-server.md), which holds a copy of everything the server can read
- [Sharing a terminal](shared-terminal.md) in a call, as text that nobody else can type into. It is built, and
  test versions can turn it on
- [Asking your own AI](own-ai.md), which can only answer, and only reads the thread it is asked in
- [Hosting an evening](host-an-evening.md) from a PC, trusted by a fingerprint in the invite
- [Moving a server](move-server.md) to another machine, in a file that only that machine can open
- [Looking around in a copy](look-around.md) before an update, which only the real server can reach
- [Stepping in](stepping-in.md) for an owner who is away for months, with 30 days to take the server back. The server part is built, the app is not

## What we do not promise

- Protection on a device that is already compromised.
- Hiding messages in channels from the person who runs the server.
- Hiding who talked to whom from the person who runs the server.
- A sign for every recording of a call. The app shows who [records](call-keys.md#recording-a-call),
  but a changed app or another program can record without it.

## Hidden listeners

The Null9 server introduces people to each other, so a dishonest server could try to
add a hidden listener. [Call keys](call-keys.md) describes how the design makes that
visible: the app shows the encryption group's own member list, and people can compare a
call code.
