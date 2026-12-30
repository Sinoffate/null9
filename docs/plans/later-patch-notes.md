# Patch notes for after 0.5.0

What is built for the releases after 0.5.0, in the words that people will read in the app. Each
pull request adds its lines here, under a heading for its group of features. `app/CHANGELOG.md`
takes them over with the release that they come out in. Until then, the app shows none of it
without the switch "Try what comes after 0.5.0", which
[only test versions have](step-5-social.md#keeping-it-out-of-040).

## New people

- **Invites as links.** The page of an invite opens Null9 with the invite filled in. Null9 says
  which server it is for, and asks before it contacts it. You can also paste the whole address
  of that page.
- **Invites as picture codes.** A new invite shows a code for a phone's camera, next to its link. The
  code goes away once the invite is used up or has ended. New invites work for one person and for a
  day unless you pick something else. Streamer mode hides the code and the link.

## At the table

- **Dice in a call.** "Activities" has "Dice and turns". Type dice such as `2d6+3 climbing`, or press them
  together, and everyone in the call sees what falls. The server rolls, so nobody can cheat with
  a changed app.
- **A list of turns.** Put everyone in the call on it, or add any name. The call shows whose turn it is, and
  tells you when it is yours, also on other pages.
- **A game master.** One person can keep the turns and roll dice that only they see. Everyone reads who it is.
- **Dice in text channels.** `/roll 2d6+3` sends what fell as a message.
