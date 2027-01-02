# Watching videos together

How people in a channel can watch the same video at the same moment. Someone starts it as they
start a [stream](streams.md), and pausing or skipping counts for everyone. The design is
for [#529](https://github.com/Sinoffate/null9/issues/529). **The server's part for YouTube is
built, and so is YouTube in the app.** Plex is not yet. It builds on [streams](streams.md), so read that first.

## What people get

- **"Watch a video"** next to starting a stream. The person picks a video from YouTube or
  Plex, and the voice channel it belongs to.
- **It shows up like a stream:** on the streams page and in the channel, with a title, a list of
  viewers and a chat. Nobody has to be in voice.
- **One set of controls for everyone.** Play, pause and skipping reach all viewers. A line says
  who did it, such as "Ann paused".
- **Someone who comes later** starts at the moment where the others are.

## Everyone plays their own copy

Each viewer's app gets the video from YouTube or from the Plex server itself. The Null9 server
never has the picture. It only keeps the moment, and each app follows it.

| | YouTube | Plex |
| --- | --- | --- |
| What plays it | YouTube's own player | A player in the app |
| What a viewer needs | To agree to load YouTube | Their own Plex account with access to that Plex server |
| What it can cost | Nothing | Away from the Plex server's network, Plex asks for [a pass](https://support.plex.tv/articles/requirements-for-remote-playback-of-personal-media/): the owner's covers everyone, or each viewer has one |
| Whose upload it uses | YouTube's | The Plex server's, once for each viewer |
| Who else learns of it | YouTube sees each viewer's internet address | Plex and the owner of the Plex server see each viewer |

The project owner chose this for Plex on 30 December 2026, over one person playing the film for
everyone as an encrypted share. That way needs no Plex accounts, but is only as sharp as a share
and uses that person's upload.

**The Null9 server could also fetch and send the video.** It would need someone's Plex sign-in,
could see what is watched, and would do heavy work that one ordinary machine may not manage.

## Who may do what

There is no new permission.

| To | Needs in that voice channel |
| --- | --- |
| Start a video | The same as to stream a picture and its sound |
| Watch | `view_channel` and `connect` |
| Control it | To be watching, while the person who started it lets viewers control it |
| End it | To have started it, or to be able to take that person out of the channel |

"Viewers can pause and skip" starts turned on. The person who started the video can turn it
off, and then only they control it. The server checks every request, and limits how often
someone can send one.

## Keeping everyone in step

The server keeps one record for each video: which one, whether it plays, the position, the
server's time at which that was true, and a number that grows with each change.

- **Where it should be** is the position, plus the time since then while it plays.
- **The clock.** An app measures the difference between its clock and the server's with a few
  short messages and trusts the one that came back fastest. So a wrong clock does no harm. It asks
  again every minute and after a lost connection.
- **Two changes at once.** A request names the number of the record it was made from. If that is
  old, the server refuses it, and the app shows the new state. So two people who press pause
  together don't start it again.
- **Falling behind.** An app that is more than 1 second off jumps to the right moment. With
  Plex, a smaller difference is made up by playing slightly faster or slower. YouTube's player
  only has a few fixed speeds, so it is left alone there.
- **Nobody waits for a slow viewer or an advertisement.** That person jumps ahead when their
  picture is back.
- **A position is a number** from 0 to 24 hours. The server and the app both refuse any other.
- The record is in the database, so a restart of the server doesn't lose the moment.
- **A video starts paused,** so that nobody misses the beginning. Each person has one at a time.
- **It ends by itself** once nobody has watched it for a minute, or when the person who started it may
  not stream in that channel any more, such as after a ban or a timeout. The chat stays. The
  server forgets which video it was.

The requests and messages are in [the server's interface](server-api.md#watching-a-video-together).

## YouTube's player

- **Nothing is loaded from YouTube before the person agrees.** The question says that YouTube
  sees their internet address and may show its own advertisements. Someone who says no still has
  the page and the chat.
- **Null9 adds no advertisements, and leaves YouTube's alone.** Its rules forbid changing the
  player.
- YouTube also forbids anything in front of the player. So names, signs and our controls stand
  beside or below it, also in full screen.
- The player starts only while it can be seen, and only one plays at a time. So leaving the page of a
  video stops watching it.
- **The server takes only the 11 characters of a video's id** and never an address. The app makes
  the address itself, so a member can't make others open another page.
- **The page and the app exchange only a few fixed messages:** play, pause, a position and a state.
  The app checks each one and drops the rest.
- The web page runs apart from the app: no sign-in, no call keys, no microphone or camera, no
  files. It keeps no cookies after the video ends. Links open in the browser.
- **The player goes away and pauses while something of the app is in front of it,** such as a menu,
  and while the app is minimized. Then it comes back at the right moment.
- **Pause in the picture itself counts only for that person,** because the system can cause it too, such
  as during a phone call. A button brings them back to the others.
- The app asks once until it is closed, not for each video.
- [How it is in the app's window](../app/native/youtube/README.md) on each system.

## Plex

- **Each viewer signs in to Plex once, in their browser,** and their app gets a token. It stays in
  the system's key store. The Null9 server never gets it.
- **The token of the account goes only to Plex, and never to a Plex server of someone else.** It
  opens the whole account, and the group's Plex server usually belongs to someone else. Plex's
  list of the servers that an account can use has another token for each of them. A server gets
  only its own. If Plex lists the account's token for someone else's server, the app leaves that
  server out. For a server that the person owns, it may use it, because nobody new gets it that
  way.
- **The app takes a server's address only from that list.** It connects only over HTTPS with a
  checked certificate, and follows no redirect. An address with a name or password in it is
  refused, and so is one with a path. The app adds only the paths of Plex's own interface. The
  Null9 server and other members send the id of a Plex server and of a film, never an address.
- **Ids have a fixed form,** because the app puts them into an address that it calls with a token.
  A film's is up to 10 digits, and a server's is 40 characters from `0` to `9` and `a` to `f`. The
  Null9 server and the app both refuse anything else.
- **[Asking for films](media-requests.md#the-plex-sign-in) is the one exception.** It uses the same
  sign-in, and sends the account's token to the group's Seerr after the person agreed to that address.
  Watching together never does, and never needs Seerr.
- **Someone without access** sees which person started the video and that they need access to
  that Plex server. They still have the page and the chat. Null9 never asks Plex to share a
  library.
- The person who starts a video picks it from the Plex servers that they can use.
- **A host can name the group's Plex server** in the Null9 server's settings, by picking it from
  their own. The Null9 server keeps only its id and name. Then its films come first when someone
  starts a video, and people without access read whom to ask. Everything works without this too.
- **A program of its own opens the video,** without any key of a call and without a token, as
  with [streams that people watch](decisions/0011-own-build-of-the-media-library.md). A harmful
  file then can't reach them.
- Each viewer picks subtitles, the language of the sound and the quality for themselves.
- **The title of the film is never filled in without asking,** because the server and everyone
  who can see the channel can read the title.

### When both servers are on one machine

It makes no difference to how this works. The Null9 server does not contact Plex, also not on
the same machine. We looked at linking them more closely:

- **The Null9 server signs in to Plex and passes films on.** Viewers would need no Plex account.
  But whoever broke into the Null9 server would get the owner's Plex too. Everyone would look like
  the owner on their home network, which goes around Plex's accounts and its pass.
- **The Null9 server gives people access to the library.** It would need the owner's sign-in as
  well, to save them a few clicks in Plex that they make once for each person.

Films go from Plex to each viewer, so Plex must be reachable from outside, as it is for Plex's
own apps.

## What this does not hide

- **It is not end-to-end encrypted,** unlike a share, and the app must not say "Encrypted" beside
  it. The server knows which YouTube video runs, as it knows the messages in a channel. For Plex
  it knows the ids of the Plex server and the film, but not the name, unless the title says so.
- YouTube can tell that several addresses watch the same video at the same moment. So can Plex
  and the owner of the Plex server.

## Private calls and messages

Watching together is only in voice channels at first. It needs no call, and never goes over the
connection of one. In a private conversation the server would learn what two people watch, so
that needs a design of its own.

## Not decided yet

- **What decodes films.** A library for it needs a licence check, also for the patents on some
  kinds of video. Asking Plex for a kind that the app can already play may avoid that.
- **Plex's terms.** Someone has to read them before this part is built. Its page about the pass
  names only Plex's own apps. News articles say that other apps need it too, since September 2026.

## In which order it is built

Each part is its own pull request. Everything that people can notice stays behind the switch for
[0.5.0](plans/step-5-social.md#keeping-it-out-of-040).

1. This design, agreed with `security-engineer`.
2. A trial of YouTube's player on Windows, Linux and Android.
3. The server's record, its controls and its tests.
4. YouTube in the app.
5. A trial that signs in to Plex and plays a film on the three systems. It also has to show that the
   token for a shared server doesn't open the account, and what the ids look like. If that token
   does open it, this part needs a new design.
   [It doesn't, and the ids have the form above](../tests/plex/README.md#results). Playing a film on
   the three systems is still to be tried.
6. Plex in the app.

Video files on someone's computer are not part of this, because the others don't have them.
Sharing the window that plays one works today.

## How it is tested

1. Three apps, one with a clock that is a minute off, are within 1 second of each other after
   playing, pausing and skipping, with YouTube and with Plex.
2. Two people press pause at the same moment, and it stays paused.
3. Someone without `connect`, someone who isn't watching, and a viewer while the switch is off
   can't control it.
4. The server and the app refuse ids of another form, such as with `/` or `?`, and positions that
   are no number or too large. The app drops any other message from the web page.
5. The app contacts nothing of YouTube before the person agreed, and nothing of Plex before they
   signed in to it.
6. The server restarts, and the video goes on at the right moment.
7. No Plex token is in a log, a file or a request to the Null9 server. No request to a Plex server
   of someone else has the account's token, and none goes to an address that Plex doesn't list.
8. Someone without access to the Plex server sees why nothing plays.
