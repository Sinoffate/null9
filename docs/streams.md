# Streams

How someone can stream their screen without joining the voice channel, where people find
streams, and how a stream gets a chat. This is the design for
[#322](https://github.com/Sinoffate/null9/issues/322). It is
built. It builds on [watch keys](watch-keys.md), so read that first.

## What people get

- **A streams page,** at the top of the list of channels. It shows every stream that the
  person may see, and starts one. Nobody has to be in voice for either.
- **Streaming without voice.** The person hears nobody, nobody hears them, and their
  microphone stays off unless they turn on
  [their voice for viewers](watch-keys.md#the-voice-of-the-sharer). They can join and
  leave voice meanwhile, and the stream goes on.
- **A preview** of their own stream, for whoever streams from the app. It works as [for a
  share in a call](design/watch-screens.md#seeing-what-you-share).
- **A chat for each stream,** next to the picture, also in a window of its own, and on
  phones. It can still be read and written in after the stream has ended.

![The streams page](design/desktop-streams.png)

![Watching a stream, with its chat](design/desktop-stream-chat.png)

![Starting a stream](design/desktop-stream-start.png)

![Streaming without being in voice](design/desktop-streaming.png)

![A stream that has ended](design/desktop-stream-ended.png)

![A stream in a window of its own](design/desktop-stream-window.png)

![Watching on Android](design/android-stream-chat.png)

The project owner asked for this and agreed to the look on 27 December 2026.

## A stream belongs to a voice channel

The person chooses the channel when they start. It decides who may do what:

| To | Needs in that channel |
| --- | --- |
| Stream the picture | `view_channel`, `connect`, `share_screen` and `start_streams` |
| Stream sound with it | `share_sound` too, and `speak`, so that a mute can't be avoided this way |
| Watch | `view_channel` and `connect`, as in [watch keys](watch-keys.md#permissions) |
| See that there is a stream, its title and its chat | `view_channel` |
| Write in the chat | `send_messages`, and `attach_files` for files |
| Delete what others wrote | `manage_messages` |
| Guess in a [prediction](server-api.md#predictions) on the stream | Watching it, and `send_messages` |
| Play [bingo](server-api.md#bingo-beside-a-stream) beside the stream | Watching it, and `send_messages` |
| Show a [counter](server-api.md#counters) of that channel over one's own stream | Being the person who streams |

- **Sound** is off until the person switches it on in the start window. It works like
  [the sound of a share](watch-keys.md#the-sound-of-a-share), with the same keys and
  recorder. Who loses `speak` or `share_sound` streams on without sound, and the app says
  so. The sound does not come back by itself. If the
  [share part](call-keys.md#sharing-from-a-separate-part) captures the picture, it records and
  sends the sound too, over the one connection that a stream has.
- **The server's limits** on shares hold: resolution, frame rate, bitrate, and how many
  devices outside the call may watch. While the voice channel is empty, that last one counts
  every viewer. The default is 25.
- A streamer is **not someone in the call.** They are not listed under the voice channel and
  take no place in a temporary one. A running stream does keep a temporary channel alive.
- A device has at most one share, whether it is in the call or not.
- **A moderator** can take a streamer out of the channel as they can take out someone in the
  call, also when nobody is in voice. Timing out, kicking and banning end the stream too.

We looked at two other places for a stream. **A text channel** has no media room, and
nothing that says who may join one, so every rule above would be needed a second time. A
place **of its own for the whole server** could not keep a stream among a few people.

## What changes in the watch group

A share's group already holds people outside the call. Only its sharer had to be inside.
Now the sharer may be outside too:

- `watch_start` is accepted from a device that is in the call, over the connection that
  speaks for it there, as before. It is also accepted **for a stream that this device started
  in that channel,** in the call or not, if it may share there. Then the connection that sends it speaks for the
  group.
- **Joining or leaving voice changes nothing in the group.** It is the same device with the
  same key. When the call's group changes, both sides compare the two groups as they do for
  a viewer. A device with another key than in the call is refused.
- **Who lets viewers in, the viewers list, the keys and taking someone out** stay as they
  are. For a sharer outside the call, the viewer's app does what the sharer's app does for a
  viewer outside: verified, a warning that asks first, or "Code not compared".
- **The server's public key,** which the group has to name, comes with the answer to making the
  stream. Someone in a call has it from there.
- A streamer outside the call doesn't know the call's group. So a viewer in the call shows as
  "Code not compared" for them, unless they verified that device before.
- The key is still the watch key. A streamer outside the call never gets a key of the call.
- The streamer's token has no right to send a microphone. So a fault in the app can't turn it
  on. [Their voice for viewers](watch-keys.md#the-voice-of-the-sharer) needs another token.

## The connection

The streamer sends over the connection that the separate share part uses today,
`<user id>:<session id>:share`. It can send a screen and nothing else, and receives nothing.

- `POST /channels/{channel}/share` gives the token when the device is in the call, as now,
  **or when it is the sharer of a watch group in that channel.** The answer gains
  `screen_limits`.
- The check every second ends that connection when neither is true, when the person may not
  share there any more, or when it has any other right. It never changes the rights to fit.
- After a restart the server knows no groups. For the first 30 seconds it lets the share of a
  stream that was running before go on, if the permissions are right. The app starts a new
  group in that time. Nobody gets a token this way: that always needs a group.
- When a group ends for any other reason, the connection ends with it, within about a second.
  The app starts a new group first, and then asks for a new token.
- A share started from the call's own button keeps using the call's connection where it does
  today, and ends when the person leaves voice. A stream started from the streams page always
  has the connection of its own, also when the person is in voice.

## Which streams are running

`presence` lists the streams of each channel that can be watched, with who streams and the id
of the watch group. As for shares, it says nothing about who watches.

Each stream, and each share in a call, also has a row on the server. So a share that is
started from the call's own button is on the page too, with a chat but no title, and ends as
a stream when the share does. If the server can't make the row, the share goes on without it.
The row holds the channel, who streams, their session, the title, and when it started and
ended. The app makes it with `POST /channels/{channel}/streams` and ends it with
`POST /streams/{stream}/end`. The server ends one by itself when its device has had no watch
group in that channel for a minute, or when the channel is deleted. The page lists the
running ones, then those that ended.

## The chat

**A stream's chat is a thread.** Making a stream also makes the message that the thread hangs
from, in the voice channel, by the streamer and with the title as its text. Everything that threads
have then works: unread counts, mentions, search, files, reactions, editing, deleting, the
log, and "Threads".

- A voice channel holds only such messages and the replies to them. Anything else is
  refused, as now.
- The message about a new stream does not make a channel unread, and tells nobody but
  [people who asked for it](server-api.md#following-someones-streams), if the streamer allows
  that. Mentions in the chat do, as in every thread.
- The chat stays when the stream ends, like any other message. If the channel is deleted, it
  is gone with it.
- Someone who was taken out of a stream by the person who streams can still read and write
  in the chat. Deleting messages and timeouts are for moderators.

**The server can read the chat,** as it can read every text channel. Only the picture and its
sound are encrypted between the apps. The app must not suggest anything else, because the
two stand side by side:

- The sign "Encrypted" stands with the picture and never with the chat.
- The window that explains encryption says that the chat and the title are not part of it.

## How a stream went

Whoever streamed can look afterwards how it went. A line, "Your stream ended. See how it went.",
stands where the running stream was. It waits while streamer mode is on, and goes with the next stream. Later,
the stream has the same button under "Ended streams". Until the switch "Try what comes after
0.5.0" is gone, nothing is counted without it.

- **It counts** how long the stream was, how many people watched at once and in all, and how long the picture was
  smooth. It names the three longest times in which it was not, with the reason and what helps.
- **Everything is counted on the device that streams.** The server gets no new message, and the app logs
  nothing about it.
- **Who watched is never kept.** The app holds the ids of the viewers in memory while the stream runs, so that someone
  who comes back counts once. At the end only the two numbers are left.
- **The last ten stay on the device,** with their title and their channel. The person can delete each or all. Signing
  out deletes them, and so does everything else that ends the sign-in.
- **It knows only the way to the media server.** It can't know how the picture looked for a viewer, and the page says so.

The app looks every 2 seconds while someone watches. The same numbers as in [the details of a
stream](design/main-screens.md#the-details-of-a-stream) decide: lost packets, a slow connection or a slow device. A long delay does
not count, because the picture is smooth all the same. Trouble shorter than 10 seconds is left out. In the first 10
seconds of a picture it must last 30, because the media library first has to find out how fast the connection is.

Null9 can't always know it all, and says so on the page:

| Stream | What is missing |
| --- | --- |
| From OBS | Everything about the picture, which doesn't go through the app. The rest counts only while Null9 is open |
| Under Wayland, or encoded by a graphics card | Everything about the picture. The program that sends it gives no numbers yet |
| Null9 closes during a stream | The whole page. It is made at the end of the stream |
| A share in a call | The whole page |

## Reactions

Viewers can press an emoji, and it floats up over the picture for everyone who watches. This is for
[#633](https://github.com/Sinoffate/null9/issues/633), and the app shows it only with the switch
"Try what comes after 0.5.0".

![Reactions over a stream](design/desktop-stream-reactions.png)

- **Each app draws them** over the picture, at the lower right. They are never in the picture itself. They stay out of the top of it,
  where the controls lie, and nothing about them can be pressed. When the app has something to say in place
  of the picture, or over it, there are none.
- **Whoever streams** sees them over their preview, and as numbers in the panel of the stream.
- **Many of the same** are one with a number, and there are never more than 12 on a picture. So a flood
  costs a viewer's computer no more than that.
- **Each person can turn them off,** in the panel with the emoji or in the panel of their own stream. That
  holds on this device, for all streams.
- **Without animations,** as set in the system or with ["Keep it light"](design/main-screens.md#keep-it-light),
  they stand in one line at the lower right of the picture, each with a number. One goes 10 seconds after
  the last of its kind came.
- **The server can read them,** like the chat, and stores none. [Nobody is told who sent
  one](server-api.md#reactions-to-a-stream).
- They need `add_reactions` in the voice channel. Taking someone out of the stream ends theirs too.

## What this does not hide

Besides what [watch keys](watch-keys.md#what-this-does-not-hide) lists:

- The server and everyone who can see the channel know who streams, when, and the title.
- The server knows who reacts to a stream, and when.
- A dishonest server can show a wrong title, or say that someone is or is not in voice. It
  can't show a picture in someone's name without it being on the viewers list as a device
  whose code was not compared.

## How it is tested

With real media, and with a changed app for 2 and 3:

1. Someone outside the call streams to a viewer outside it and to one in it. The call has
   the voices, and the streamer gets none of them.
2. The token of a streamer can't send a microphone, receive, or be used in another channel.
3. An old token of someone who lost `share_screen` or `start_streams`, or whose group
   ended, is cut off within about a second.
4. The streamer joins voice, leaves it and joins again. The viewers see no gap longer than a
   change of the key makes.
5. A moderator takes out a streamer while nobody is in voice.
6. The Null9 server restarts during a stream. The picture comes back, and it is the same
   stream with the same chat.
7. The sound comes back with a new connection, but not after a moderator's mute.
8. An app that ends without saying so leaves a stream that ends by itself.
9. Someone without `view_channel` finds neither the stream nor its chat, not by searching,
   in presence, among threads, or live.
10. Nothing but a stream's chat can be written in a voice channel.

## In which order it is built

1. This design, agreed with `security-engineer`.
2. The server's rows for streams and the chat. This needs nothing of the call.
3. The server's half of a sharer outside the call.
4. The app: the page, the chat beside the picture, and streaming without voice. It needs
   [watching without joining voice](https://github.com/Sinoffate/null9/issues/269) and
   [streams in a window of their own](https://github.com/Sinoffate/null9/pull/317) first.
