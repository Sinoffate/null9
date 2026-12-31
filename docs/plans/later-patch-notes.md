# Patch notes for after 0.5.0

What is built for the releases after 0.5.0, in the words that people will read in the app. Each
pull request adds its lines here, under a heading for its group of features. `app/CHANGELOG.md`
takes them over with the release that they come out in. Until then, the app shows none of it
without the switch "Try what comes after 0.5.0", which
[only test versions have](step-5-social.md#keeping-it-out-of-040).

## Chat

- A voice can read new messages to you while you play. Turn on "Read messages to me" under
  Notifications in the settings, and pick the channels. Only you hear it, the voice is made on your
  device, and it waits while someone in your call talks. Keys to skip a message and to turn it off
  and on are under Hotkeys. They work during a call.

## New people

- **Invites as links.** The page of an invite opens Null9 with the invite filled in. Null9 says
  which server it is for, and asks before it contacts it. You can also paste the whole address
  of that page.
- **Invites as picture codes.** A new invite shows a code for a phone's camera, next to its link. The
  code goes away once the invite is used up or has ended. New invites work for one person and for a
  day unless you pick something else. Streamer mode hides the code and the link.
- **Guests.** Let a friend into one call without an account. Pick "Invite a guest" in the menu of a voice channel, or "To one
  call, as a guest" when you invite people, and send the link. Your friend opens it in Null9, types a name and is in the call, muted at first.
  Everyone sees "Guest of" and your name next to theirs. The pass ends when you say, after a day at most, or once you end it.
- Guests hear the call and see shares and cameras. They can't see your other channels, messages or members. Making passes is a
  permission of its own, "Invite guests", which only the owner and administrators have at first.

## Make it yours

- Share the sounds of the app as a sound pack: post it in a channel, keep it on your server for
  everyone, or save it as a file. "Voice and sound" has it all in one place.
- Listen to a pack before you use it. "Undo" brings back the sounds that you had.

## For hosts

- If you run a Null9 server, the app tells you before its disk, its memory or its line runs full. Each
  warning comes once, on your computer or your phone.
- "Health" in the server's settings shows how the machine does now and how it did in the last 7 days.
