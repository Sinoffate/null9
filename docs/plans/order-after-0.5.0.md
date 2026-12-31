# The order after 0.5.0

The project owner picked 78 features on 30 December 2026 and added one. This is their order, around
the five releases of game nights that were planned before. All five releases still come before the
developer tools of 0.6.0.

- **The owner chose the order of the first 38** the same day, with the small daily ones right after
  0.5.1, and can change it.
- **The newest 23 have a plus.** The owner agreed to their places the same day.
- **The owner chose the features of all these plans,** and agreed to the plans M, S, N, C and H.
  The owner also asked for work on several features at once, so the order says what is reviewed and
  shipped first, not what may start.

These plans say what each feature does:

- **G:** [game nights](https://github.com/Sinoffate/null9/pull/549), the five releases
- **M:** [more for game nights](more-game-nights.md)
- **S:** [shared saves, looks and extensions](saves-looks-and-extensions.md)
- **N:** [club nights and backgrounds](club-nights-and-backgrounds.md)
- **C:** [calls and streams](https://github.com/Sinoffate/null9/pull/561)
- **H:** [chat and hosting](https://github.com/Sinoffate/null9/pull/560)

| | Group | What is new in it | Why here |
| --- | --- | --- | --- |
| 1 | **Game night** (0.5.1, G) | Ready check, spin the wheel (M). + Who plays what (N) | Two small ones that suit the evening it is made for |
| 2 | **Every day** | Quick switcher, times in everyone's own time zone, files and links of a channel, catch up (H). Even out voices, raise your hand, microphone trouble alerts, knock on a channel (C). Favorites at the top, spoilers (H). Be right back (C). + What are we doing right now, sleep timer (C), your own names for people, works with a screen reader (H) | Mostly small, used daily, and most need nothing else first |
| 3 | **Home server** (0.5.2, G) | Game shelf (M), health of the host's machine (H). Shared save games (S). + Patch day (N) | The shelf decides who sees which game server, so it comes with the server panel |
| 4 | **Memories** (0.5.3, G) | A pet for the channel (M). Shared counters, game night recap (S). + Game club (N) | It counts game nights, like the group stats |
| 5 | **The table** (0.5.4, G) | Small games, secret roles (M). + Friendly predictions, also on streams (N) | Draw and guess needs the whiteboard |
| 6 | **Sound** (0.5.5, G) | Nothing | |
| 7 | **Make it yours** | Sound packs, settings for each game, rearrange the whole app (M). Themes that follow the day, name effects, frames and banners (S). + A background for each channel, a starship bridge and an arcade hall (N) | Needs nothing else, so it can move up |
| 8 | **More ways to talk** | Type to talk, take the call with you, step aside (C). Quiet hours, read messages to me (H). + Voices here and other sounds there, jam mode (C) | Taking the call with you and stepping aside both change who hears the microphone, so they come one after the other |
| 9 | **Livelier streams** | Reactions on a stream, pause card, your camera in your stream, rewind (C). Instant clips (M). Tell me when they go live, a lighter picture for slow connections (C). + Shared run timer (N), zoom in for everyone (C) | Clips and rewind share one buffer, which needs a new build of the media library |
| 10 | **New people and a safe home** | Move in from TeamSpeak, guest pass, a spare server that takes over with one button (H). Welcome page, invite with a picture code, what takes up space (H). + Restart notice, backups that test themselves, your own login system (H) | Guests and a second machine each need a security design |
| 11 | **Work together** (with 0.6.0) | Turn a message into a task, screenshot and mark up, send huge files directly, share a terminal (H). Something broke (H). + Diagrams and formulas, news in a channel, your own AI, look at a pull request together (H) | They suit the developer tools |
| 12 | **Phone and couch** | Your phone as a control pad, big screen mode, casting a stream to a TV (C). Pass the controller (M). + Null9 on your home screen (C) | Needs trials on real devices. Casting needs the new media library of group 9. Windows has no good way yet to pass a controller |
| 13 | **Later** | A spare server that takes over by itself, an iPhone version (H). Link two servers (H), extensions (S). + Host an evening from your computer (H) | They need a third machine, a paid Apple account, several addresses at once, or a careful security design |

- **Group 2 comes between two of the five releases.** They stay in the order that the owner chose.
- **Designs and trials can start earlier,** next to other work, because they decide what is
  possible: guest pass, spare server, clips, step aside, extensions and
  pass the controller.
- **Groups 7, 8 and 10 can change places freely.** Group 9 can too, but its cameras need
  [cameras in calls](https://github.com/Sinoffate/null9/pull/535).
- **Version numbers** are given when a group's turn comes. Issues are opened as soon as work can start.
- **Three more ideas** got "Maybe later" and are not in here: live captions, check-in questions, and
  quieter games while people talk.
