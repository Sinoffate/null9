# Patch notes for after 0.5.0

What is built for the releases after 0.5.0, in the words that people will read in the app. Each
pull request adds its lines here, under a heading for its group of features. `app/CHANGELOG.md`
takes them over with the release that they come out in. Until then, the app shows none of it
without the switch "Try what comes after 0.5.0", which
[only test versions have](step-5-social.md#keeping-it-out-of-040).

## Calls

- **A sleep timer.** Under "More" in a call, you can let Null9 leave the call for you: after a while,
  at a time of the day, or once you have been quiet. Streams that you watch stop too. A minute before,
  Null9 asks without a sound, and one press on "Stay" keeps you there. It holds for one call. Your
  computer or phone stays on.
- Mute, unmute or leave a call with the button on your headset, on Windows and Android. Choose in
  Null9 settings, under Voice and sound, what it does. There you can also try what your headset
  sends. It does nothing until you choose.

## Chat

- A voice can read new messages to you while you play. Turn on "Read messages to me" under
  Notifications in the settings, and pick the channels. Only you hear it, the voice is made on your
  device, and it waits while someone in your call talks. Keys to skip a message and to turn it off
  and on are under Hotkeys. They work during a call. Private messages are read only if you turn that
  on too, and never in streamer mode.

- **Long pastes become a file.** Paste more than 25 lines or 2,000 characters, and they go with your
  message as a text file. "Keep it as text" undoes that, if the text fits into a message. Type over
  the name to give the file another one.
- **Text files show their first ten lines** with numbers. Open one to see all of it, search in it and
  copy it. Press a line number to copy a link that leads others to that line. Long lines go on to the
  side, or below each other with "Break long lines". Ctrl+G goes to a line by its number.
- **Keep what you decided.** Choose "Keep" and "Mark as decided" in the menu of a message, and say in
  one line what was decided. The channel lists its decisions behind the pin at its top, and each one
  leads back to the talk before it. A new decision can replace an older one, which is then crossed out.
- **Tasks.** Turn a message into a task, or add one from the plus. Give it to someone and pick a day if you
  like. The open ones are under "Kept here" at the top of the channel.
- Whoever gets a task is told once, and can hand it back. Ticking one off can be undone, and what is done
  can be looked up.
- When the message behind a task is deleted, its words go from the task too.
- **Forms.** A text channel can have up to 3 forms, so that a bug report always says what is needed. "Fill in the
  form" stands above the message box, and what you wrote shows as a list that people answer in its thread.
- Close a form halfway and go on later: it stays on your device until you send it or sign out. Added files stay
  only while Null9 runs. Everyone who can see the channel reads what you send, so put no passwords in it.
- Make a form in the settings of a channel. A bug report and a request are ready to use, and "Only with the
  form" lets nothing else start there. Threads stay free. Whoever runs the server has to update it first.

## Game nights

- **Plan events.** "Events", below "Threads", shows what people on a server plan to do together,
  in your own time zone. Say "I'm coming" with one press, and take it back with another.
- Null9 reminds you 15 minutes before an event that you come to, and tells you when it gets a new
  time or is called off. You can turn the reminder off for one event, or for all of them in the
  settings under "Notifications".
- "Tell people in" shows an event in a text channel too, between the messages. Only people who can
  see its voice channel see it there.
- While an event runs, "Join voice" takes you to where people meet.
- A role can have the new permission "Plan events". At first only the owner, administrators and
  the ready-made role Moderator have it.
- Only people who can see the voice channel of an event see the event.
- **Find a time that suits everyone.** "Find a time", in the plus beside the message box, asks a
  channel when people are free, on up to 14 days. Everyone marks their hours, in their own time
  zone, and Null9 shows which times suit most. "Plan it" makes an event with whoever is free.
- Everyone who can see the channel sees who is free when. The answers are deleted a week after
  the last day, and you can delete yours at any time.
- **Tournaments.** On the same page, behind a tab of their own: plan one for 2 to 32 people or
  teams, and Null9 works out who plays whom. The loser is out, or everyone plays everyone.
- Everyone who can see the channel of a tournament sees who plays next and every result. Whoever
  planned it enters the results, and can let the players enter their own.
- Null9 tells you when you can play, and against whom.

## New people

- **Invites as links.** The page of an invite opens Null9 with the invite filled in. Null9 says
  which server it is for, and asks before it contacts it. You can also paste the whole address
  of that page.
- **Invites as picture codes.** A new invite shows a code for a phone's camera, next to its link. The
  code goes away once the invite is used up or has ended. New invites work for one person and for a
  day unless you pick something else. Streamer mode hides the code and the link.
- Move in from Discord or TeamSpeak. Null9 copies the channels, their order and topics, and the
  roles with what they may do. You see all of it first and untick what you don't want. Then all
  of it is made at once, or nothing. Find it under "Add a server", or in the settings of a server
  on the page "Server". Nobody becomes an administrator by moving in.

- **Sign in with your own login.** If your server has a login service, such as Authentik, Keycloak or
  Authelia, you can sign in there instead of with a Null9 password. Null9 opens your browser for it and
  never sees that password. An account that you have already can be tied to your login, under "Account"
  in the settings. Its Null9 password ends with that, and all its other sign-ins.

## Streams

- **Hear when someone goes live.** Choose "Tell me when they go live" under "Only for you" in the
  menu of a person. They are not told. A click on the notification opens their stream. Nothing comes during do not
  disturb, for a channel that you muted or set to nothing, or twice within 10 minutes.
- **You choose who hears of your stream.** "Tell people who follow me" is on when you start a stream, and off
  when you share your screen in a call. Null9 never says whether anyone follows you.
- **Plan a stream.** Say on the Streams page what you will stream and when. It stands there for two weeks before,
  in each person's own time, for people who can see the channel. You can plan five, and change them or
  call them off.
- **"Remind me"** under a planned stream tells you 15 minutes before it starts, and once more when it is live,
  also if that is early. Others see that you want to watch.
- **Streamer mode holds this back too.** You can turn it on there, and it then never says who it is.
- This needs an update of the server.
- **Reactions on streams.** Press the new button at a stream that you watch and pick an emoji, also one of the server's
  own. It floats up over the picture for everyone who watches. Whoever streams sees it in the panel of
  their stream and over their preview. You can turn reactions off for yourself. The person who runs
  the server has to update it first.

## Make it yours

- Share the sounds of the app as a sound pack: post it in a channel, keep it on your server for
  everyone, or save it as a file. "Voice and sound" has it all in one place.
- Listen to a pack before you use it. "Undo" brings back the sounds that you had.
- **Easier reading.** The page "Look" now begins with more space between letters, words and lines, in three
  steps, and a second font, OpenDyslexic. Choose them for messages only or for the whole app. It is
  yours alone: no theme changes it, and it is not shared with one.
- **Start Null9 where you want.** It can open a channel, or join your usual voice channel. You always
  join muted, and people see you there as soon as Null9 starts. If it can't join, it says why once. The
  choice is under "Start and window" in the settings, on a phone under "Start", and stays on this device.
  A notification, a link or an update joins nothing.

## For hosts

- If you run a Null9 server, the app tells you before its disk, its memory or its line runs full. Each
  warning comes once, on your computer or your phone.
- "Health" in the server's settings shows how the machine does now and how it did in the last 7 days.
- The same page shows how the nightly backups do. The app tells you when a backup or its weekly test fails, and
  when there was no good backup for 3 days.
- An update from the app first tries the new version on a copy of your database. If it does not
  start there, nobody is sent away. Update by hand and turn the update helper on once more to get this.
- People can sign in with the login that your group has for everything. Set it up on the machine, as
  the guide for self-hosting says. "Accounts" in the server's settings shows who uses it. Someone who
  is removed there is out of Null9 within an hour, with Authelia within a day.
