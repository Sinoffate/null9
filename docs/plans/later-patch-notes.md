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

## Chat

- A voice can read new messages to you while you play. Turn on "Read messages to me" under
  Notifications in the settings, and pick the channels. Only you hear it, the voice is made on your
  device, and it waits while someone in your call talks. Keys to skip a message and to turn it off
  and on are under Hotkeys. They work during a call.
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
- While an event runs, "Join voice" takes you to where people meet.
- A role can have the new permission "Plan events". At first only the owner, administrators and
  the ready-made role Moderator have it.
- Only people who can see the voice channel of an event see the event.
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

## Make it yours

- Share the sounds of the app as a sound pack: post it in a channel, keep it on your server for
  everyone, or save it as a file. "Voice and sound" has it all in one place.
- Listen to a pack before you use it. "Undo" brings back the sounds that you had.

## For hosts

- If you run a Null9 server, the app tells you before its disk, its memory or its line runs full. Each
  warning comes once, on your computer or your phone.
- "Health" in the server's settings shows how the machine does now and how it did in the last 7 days.
- An update from the app first tries the new version on a copy of your database. If it does not
  start there, nobody is sent away. Update by hand and turn the update helper on once more to get this.
