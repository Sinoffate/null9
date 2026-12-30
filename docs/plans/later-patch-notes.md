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

## Streams

- **Hear when someone goes live.** Choose "Tell me when they go live" under "Only for you" in the
  menu of a person. They are not told. A click on the notification opens their stream. Nothing comes during do not
  disturb, for a channel that you muted or set to nothing, or twice within 10 minutes.
- **You choose who hears of your stream.** "Tell people who follow me" is on when you start a stream, and off
  when you share your screen in a call. Null9 never says whether anyone follows you.
- **Streamer mode holds this back too.** You can turn it on there, and it then never says who it is.
- This needs an update of the server.
