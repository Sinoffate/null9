# Watching videos together

How people in a channel can watch the same video at the same moment. Someone starts it as they
start a [stream](streams.md), and pausing or skipping counts for everyone. **This is a
proposal for [#529](https://github.com/Sinoffate/null9/issues/529). Nothing of it is
built.** It builds on [streams](streams.md) and
[watch keys](watch-keys.md), so read those first.

## What people get

- **"Watch a video"** next to starting a stream. The person picks YouTube, Plex or a video file,
  and the voice channel it belongs to.
- **It shows up like a stream:** on the streams page and in the channel, with a title, a list of
  viewers and a chat. Nobody has to be in voice.
- **One set of controls for everyone.** Play, pause and skipping reach all viewers. A line says
  who did it, such as "Ann paused".
- **Someone who comes later** starts at the moment where the others are.

## Two ways for the picture to arrive

One way can't serve both, so there are two. The controls, the page and the chat are the same.

| | YouTube | Plex and video files |
| --- | --- | --- |
| Who plays it | Each viewer's app, in YouTube's own player | The app of the person who started it |
| What travels through the server | Which video, and where it is | The encrypted picture and sound, as for a share |
| How viewers stay together | The server keeps the moment, and each app follows it | They all receive the same picture |
| What a viewer needs | To agree to load YouTube | Nothing |
| Who else learns of it | YouTube sees each viewer's internet address | Plex sees only the person who started it |

We looked at these other ways:

- **YouTube as an encrypted share.** YouTube's
  [rules](https://developers.google.com/youtube/terms/required-minimum-functionality) are for
  its own player, and taking the picture out of it is not something they describe.
- **Every viewer plays their own copy from Plex.** That gives the best picture. But everyone
  needs access to that Plex server, and since September 2026 Plex is reported to ask for a paid
  pass when another app plays from outside the home. It could be added later.
- **The Null9 server fetches and sends the video.** It would need someone's Plex sign-in, could
  see what is watched, and would do heavy work that one ordinary machine may not manage.

## Who may do what

There is no new permission.

| To | Needs in that voice channel |
| --- | --- |
| Start a video | The same as to stream a picture. With Plex or a file, the same as to stream sound too |
| Watch | `view_channel` and `connect` |
| Control it | To be watching, while the person who started it lets viewers control it |
| End it | To have started it, or to be able to take that person out of the channel |

"Viewers can pause and skip" starts turned on. The person who started the video can turn it
off, and then only they control it. The server checks every request, and limits how often
someone can send one.

## Keeping YouTube in step

The server keeps one record for each video: which one, whether it plays, the position, the
server's time at which that was true, and a number that grows with each change.

- **Where it should be** is the position, plus the time since then while it plays.
- **The clock.** An app measures the difference between its clock and the server's with a few
  short messages and trusts the one that came back fastest. So a wrong clock does no harm.
- **Two changes at once.** A request names the number of the record it was made from. If that is
  old, the server refuses it, and the app shows the new state. So two people who press pause
  together don't start it again.
- **Falling behind.** An app that is more than 1 second off jumps to the right moment. YouTube's
  player only has a few fixed speeds, so catching up by playing a little faster is not planned.
- **Nobody waits for a slow viewer or an advertisement.** That person jumps ahead when their
  picture is back.
- The record is in the database, so a restart of the server doesn't lose the moment.

## YouTube's player

- **Nothing is loaded from YouTube before the person agrees.** The question says that YouTube
  sees their internet address and may show its own advertisements. Someone who says no still has
  the page and the chat.
- **Null9 adds no advertisements, and leaves YouTube's alone.** Its rules forbid changing the
  player.
- YouTube also forbids anything in front of the player. So names, signs and our controls stand
  beside or below it, also in full screen.
- The player starts only while it can be seen, and only one plays at a time.
- **The server takes only the 11 characters of a video's id** and never an address. The app makes
  the address itself, so a member can't make others open another page.
- The web page runs apart from the app: no sign-in, no call keys, no microphone or camera, no
  files. It keeps no cookies after the video ends. Links open in the browser.

## Plex and video files

- **The person signs in to Plex in their browser,** and the app gets a token. It stays in the
  system's key store, and goes only to Plex and their Plex server. The Null9 server never gets it.
- **A program of its own opens the video,** without any key, as with [streams that people
  watch](decisions/0011-own-build-of-the-media-library.md). A harmful file then can't reach the
  keys. It gives pictures and sound to the part that encrypts and sends.
- That sound comes straight from the video, not from the speakers. So the call can't be in it.
- The picture and sound use the keys of a share, with nothing new. Everyone who can open them is
  on the viewers list.
- Pausing and skipping by a viewer goes over the server to the person's app, which does it.
- **The title of the film is never filled in without asking,** because the server and everyone
  who can see the channel can read a stream's title.
- Subtitles are drawn into the picture. The person who started it chooses them for everyone.
- It ends when that person's app closes. Their upload and the server's limits on shares decide
  how sharp it is.

## What this does not hide

- The server knows which YouTube video runs, as it knows the messages in a channel. For Plex and
  files it knows that there is a video, its length and the position, but not which one, unless
  the title says so.
- YouTube can tell that several addresses watch the same video at the same moment.

## Not decided yet

- **What shows YouTube's page on each system.** Windows and Android bring a web view. Linux has
  none that every system shares, so a trial has to show what works and how large it is. If
  nothing does, Linux gets a button that opens the video in the browser at the right moment.
- **What decodes films.** A library for it needs a licence check, also for the patents on some
  kinds of video. Asking Plex for a kind that the app can already play may avoid that.
- **Plex's terms.** Someone has to read them before this part is built.
- **Starting a Plex film from Android.** Watching works there from the start.

## In which order it is built

Each part is its own pull request. Everything that people can notice stays behind the switch for
[0.5.0](plans/step-5-social.md#keeping-it-out-of-040).

1. This design, agreed with `security-engineer`.
2. A trial of YouTube's player on Windows, Linux and Android.
3. The server's record, its controls and its tests.
4. YouTube in the app.
5. A trial that plays a file and a Plex film into a share.
6. Plex and files in the app.

## How it is tested

1. Three apps, one with a clock that is a minute off, are within 1 second of each other after
   playing, pausing and skipping.
2. Two people press pause at the same moment, and it stays paused.
3. Someone without `connect`, someone who isn't watching, and a viewer while the switch is off
   can't control it.
4. Anything but a video id is refused, by the server and by the app.
5. The app contacts nothing of YouTube before the person agreed.
6. The server restarts, and the video goes on at the right moment.
7. A viewer hears the film and never the call, unless they are in it.
8. The Plex token is in no log, no file and no request to the Null9 server.
