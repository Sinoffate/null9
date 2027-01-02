# Watch keys

How someone can watch a shared screen without joining the voice channel, and how everyone
who watches is on a list that no server can keep someone off. This is the security design
for [#269](https://github.com/Sinoffate/null9/issues/269). All of it
is built, and every share uses these keys. An app from before that can't open such a share,
so everyone in a call needs a newer one. This builds on [call keys](call-keys.md) and [whisper keys](whisper-keys.md), so read those first.

## What people get

- Anyone who may join a voice channel can watch what is shared in it without joining. They
  hear nobody, nobody hears them, and they are not shown as someone in the call. If the
  sharer sends sound, they hear that.
- Everyone who watches a share is in its **viewers list**, in the call or not. The person
  who shares and all viewers see the same list.
- Someone can be in one call and watch a share in another channel.

## The idea

A key that everyone in the call can work out does not fit a share. Giving it to someone
outside the call would also give them the key to every voice.

So each share gets a small MLS group of its own, the **watch group**. It holds the device
that shares, the **sharer**, and every device that watches, the **viewers**. People in the
call join it too when they open the share. Only the share is encrypted with its keys.

It is a whisper group with other people in it. It uses the same library, cipher suite and
rules: the sharer creates the group, is its first member, and is the only one who makes
commits or sends media. A viewer whom the sharer lets [point](#pointing) sends the places of
a dot, and nothing else.

**The viewers list is the group's member list, and never what a server says.** Whoever can
decrypt the picture is therefore on it.

We looked at three other ways:

- **Let viewers into the call's group, marked as only watching.** They would hold the key of
  every voice, and only the media server would keep the sound from them.
- **Keep today's key and send it to viewers.** It changes only when the call's group does.
  Each viewer who leaves would need new keys for the whole call, and nobody could tell who
  in the call is watching.
- **Send the picture twice,** once for the call and once for the others. The sharer's
  computer and upload would do everything twice.

## The watch group

What [whisper keys](whisper-keys.md) says about the whisper group applies, with these
differences:

| | Whisper | Share |
| --- | --- | --- |
| Who asks | The speaker chooses listeners | Each viewer asks to watch |
| Where the others are | In the call of the channel | Anywhere, if they may join that channel |
| Someone can't use a commit or a welcome | They are invited again. The group ends if half of them can't | They ask again. The group goes on |
| The sharer or speaker loses the Null9 server | No whispers | The share goes on, as voice does. Nobody new can watch |
| A viewer leaves by themselves | Nothing is sent until they are out | The picture goes on. They are out within about 4 seconds |

- Each share has a new group. It ends with the share. One device has at most one share.
- The media server sends the picture to each viewer separately, so many viewers need a lot of
  its upload. The host sets how many devices outside the call may watch one share, next to the
  other limits for shares. The default is 25.
- **People in the call are never kept out by that limit,** and don't count towards it. They
  can see every share today, and viewers from outside must not take that away. Someone who
  leaves the call and wants to watch on needs a free place.
- At most 100 devices are in a group, with the sharer. One device watches at most 15 shares.
- Until the server has accepted the group, and while nobody else is in it, the sharer sends
  nothing. The share still counts as going on, and stays in the channel list with "Watch".
- A lost group is never a reason to use the key of the call.

### Who the sharer's app lets in

The person who shares is not asked about each viewer. A hostile server could offer a device
of its own, so the app decides by what it knows:

| The device | What the sharer's app does |
| --- | --- |
| Is in the call's group with the same identity and device key | Lets it in |
| Is in the call's group with the same identity and another key | Refuses it. The person can't confirm it |
| Has the same user id and key as a verified device | Lets it in |
| Would get one of the warnings in "What the app shows" in call keys | Asks once, with the warning. Without an answer it stays out |
| Any other | Lets it in, and the list says "Code not compared" behind the name |

A sharer who [streams without being in the call](streams.md) doesn't know the call's group,
so only the last three rows apply. The last row is the same trust as in a call: a dishonest server can bring in an impostor
there too, but not without everyone seeing a name for it. A person who wants more can
compare codes.

- **A code to compare.** Two devices in a watch group have a person code, made as in
  [call keys](call-keys.md#the-person-code) with the label `null9 watch person code v1`. So
  the sharer and someone outside the call can verify each other.
- **A viewer's app checks the sharer** the same way. The first member must be the device
  that the viewer chose, and must have signed the welcome. If both are in the same call, the
  key must match.
- Whenever the call's group changes, both sides compare the watch group with it again.
- "Asks once" counts for one device key and one share.
- **The sharer can take a viewer out** of a share. The app tells the server, which proposes
  the removal of all of that person's devices, and lets none of them in again during this
  share. It sends nothing until they are out. If that takes 10 seconds, it starts a new group
  without them, so a server can't keep them in.

### When someone stops watching

| Why | What happens |
| --- | --- |
| They close the share, or lose their connection for 30 seconds | The server proposes the removal, and the sharer commits it |
| They are kicked, banned, timed out, signed out, taken out by a moderator, or lose `connect` | The same, and the server disconnects them from the media server at once |
| The sharer takes them out | As in the row above, for this share only |
| They move from watching to being in the call, or back | They stay in the group. It is the same device |

The server gathers those who come and those who leave by themselves, for up to 2 seconds
each time. So quick changes can't use up the 16 slots for keys. It never gathers the second
and third row of the table.

Someone who closes a share and opens it again at once is still in the group. The server then
has them removed first, and passes on their new key package after that. The sharer's app
forgets everything that a device offered when it takes that device out, so an offer from
before would be of no use.

### When the sharer uses a new key

- **After a commit that takes someone out,** as in the second and third row: at once. The server marks
  these, because the commits look the same. Only an honest one does, which is the limit on
  removals that a call has too.
- **After any other:** as soon as everyone who watched before reports that they are ready,
  and after 2 seconds at most, as in a call. Nobody waits for the new viewers, who have no
  picture to lose. So a slow viewer can only delay the picture of a new one.
- **A key frame must follow the change.** So a new viewer's app subscribes to the track only
  once the new key is in use, and LiveKit then asks the sharer for a key frame. The sharer's
  app says when that is, with `watch_sending`. The viewer's app subscribes 3 seconds after its
  welcome at the latest, because that message is only a hint. In a trial with the Flutter kit
  on one machine, the first picture came 109 to 170 ms after the change, with one key frame.
  Subscribing before the change took 115 to 432 ms and two key frames. The share part gives
  the same picture as the Flutter kit, see [what was measured](#what-was-measured).

A new viewer sees the picture from the change on, and cannot decrypt anything sent before.

## The key

- For each epoch, 32 bytes from the MLS exporter: label `null9 watch v1`, context the
  channel id (16 bytes) followed by the sharer's identity, as for whispers.
- **It replaces the voice key for every share,** also for people in the call. A picture is
  never opened with a call key, and a voice never with a watch key.
- It goes to the kit's key provider under `watch:<group id>`. The app attaches that name to
  the track itself, and checks it before it sends or shows anything.
- On Linux under Wayland, the [share part](call-keys.md#sharing-from-a-separate-part) gets
  this key and no other. When the sharer's app
  can't go on with a group, it starts a new one with `watch_start`. Before that, it waits
  until the share part has confirmed that it stopped, or has ended.
- Each group has its own set of slots, and its own waits. The kit starts new tracks on the
  slot that was written last, whichever group it was for. So every track starts on the slot
  without a key, and the app moves it from there.
- Slots, overwriting old keys, the hourly change and "Failing safely" work as in a call.

### The sound of a share

The sharer can send what their computer plays. It is part of the share, so every viewer
hears it, in the call or not.

- **It has a key of its own**, from the same group and for the same epoch, with the same
  context and the label `null9 watch sound v1`. Two tracks never use one key.
- The key and the track are both named `watch-sound:<group id>`. A viewer's app plays a track
  with that name only if it comes from the sharer of that group, and only as the sound of a
  screen. Without its key it stays silent. It is never opened with another key.
- It starts, changes keys, waits and stops together with the picture. It is off until the
  person switches it on.
- **The call is never in it.** Someone who only watches has no key of the call, so the call
  must not reach them this way. The app records what other programs play and leaves out
  everything that Null9 and the programs it started play. Where the system can't do that,
  there is no sound. How, and the limit, is in
  [the recorder's README](../app/native/share_sound/README.md).
- With a shared window, only the sound of its program is recorded. If the app can't tell
  which one that is, there is no sound, and never that of everything. Under Wayland the
  desktop does not say which window was chosen, so all programs are recorded there, and the
  share window says so.
- It has a constant bitrate of 160 kbps and no pauses, so the media server can't tell from
  the packets what is played, or whether anything is. An answer from the server that asks for
  pauses is corrected first.
- It needs `speak` and `share_sound` as well as `share_screen`. When a moderator mutes the
  person, it ends. It never counts as someone talking.

### The voice of the sharer

The person who shares can let those who only watch hear them. A switch on the controls of the
share turns it on and off for the viewers alone.

- **Off at the start of every share.** The app never remembers it as on.
- **It only narrows.** Viewers hear the person when the switch is on and the microphone would be
  open anyway. Muting, deafening, the talk key and opening by voice count for viewers too. The
  switch changes nothing for the call.
- Someone who shares without being in the call opens the microphone with the switch, for the
  viewers only. Joining or leaving the call never opens it: if the microphone is muted at that
  moment, the switch goes off. It also goes off in the call of another channel, where nobody
  would see that viewers hear a microphone among them.
- **It has a key of its own**, from the same group and for the same epoch, with the same
  context and the label `null9 watch voice v1`. It is never the key of the call, the picture or
  the sound.
- The key and the track are both named `watch-voice:<group id>`. A viewer's app plays such a
  track only if it comes over the voice connection of that group's sharer. It tells the voice
  and the sound of a share apart by the connection and the name, never by the source.
- It starts, changes keys, waits and stops as the picture does. After someone was taken out, it
  is silent until the new key is in use.
- **Nobody hears it twice.** A viewer whose call group has the sharer's device with the same key
  does not receive it, because they hear the person in the call. The member list decides that.
  When the voice in the call fails, this one does not take its place.
- **Nobody else in the call is in it,** apart from what the microphone picks up from the
  sharer's speakers. Echo removal makes that quieter and can't rule it out. So everyone in the
  call sees that viewers hear this person's microphone, for as long as it is on, and the switch
  suggests headphones.
- Everyone in the group can hear it, also those with "Code not compared", as with the picture.
  The number of viewers stands next to the switch.
- The share part never gets this key or the voice. The app sends the voice itself, whatever
  captures the picture.
- A whisper is never in it.

It goes over a connection of its own, so the one of a [stream](streams.md) still can't send a
microphone:

- `POST /channels/{channel}/share-voice` gives the token, only to the sharer of a watch group in
  that channel, who needs `speak` too. It allows one kind of track and no receiving. The app asks
  for it when the switch goes on, and closes the connection when it goes off.
- The identity is `<user id>:<session id>:voice:share`, and the source `screen_share_audio`.
  Apps from before don't list or play that. They would take a `microphone` for a voice of the
  call and show a problem.
- The server's check every second ends it when the group is gone, when the person may not
  speak or share, and when it has any other right. It never changes the rights to fit. After a
  restart there is no grace: it ends, and the app connects again with its new group.

We looked at two other ways. **Mixing the microphone into the sound of the share** needs no
new key, but everyone in the call would hear the person twice. **The key of the call** would open
every voice in it.

## Pointing

The person who shares can let one viewer show places on the picture with a dot
([#1098](https://github.com/Sinoffate/null9/issues/1098)). It is only drawn. Nothing on the
computer is pressed, moved or opened, and no message could ask for that.

- **Messages are MLS application messages in the watch group.** So each one is encrypted for
  those who watch, and signed by the device that sends it. The rules are in
  `call-keys/src/pointing.rs`. There are only two kinds: the sharer says who may point, and that
  viewer says where the dot is. Anything else, or of another length, is refused.
- **Only the sharer decides.** Each app shows a dot only if it comes from the device that the
  sharer named in this epoch. The server also passes on only the dots of that device, but nobody
  relies on it.
- **One viewer at a time, anew in each share.** It is off at first and never remembered. Only
  someone in the viewers list can be chosen, whose app says that it can point.
- **Nothing is sent until the viewer presses "Start pointing",** and then only places inside the
  picture, at most 20 in a second. All places have the same length.
- **Permission holds for one epoch.** After each change of the group the sharer says it again,
  and every 5 seconds besides. A viewer who has not heard it for 15 seconds stops, so a server
  that keeps back the end of it gains nothing for longer. While a change is under way
  nobody can say anything, which is a moment in which the dot stands still.
- **One press ends it.** The sharer's app shows nothing more at once, and tells the server, which
  stops passing dots on. The others hear it encrypted, at the latest with the next epoch. It also
  ends with the share, when the viewer leaves or is taken out, and when the sharer's app has to
  start a new group.
- **The viewer can give it back.** The sharer's app then tells everyone that nobody points.
- **While the picture is covered,** nobody can point, from the moment the person asks for the pause
  card until they take it away. The same holds while an app from their list covers the screen, or that check failed. The choice stays, and the viewer can go on afterwards.
- **The dot goes away by itself** 3 seconds after it last moved.

**Where the sharer sees it.** On Windows 10 version 2004 or newer, the dot lies on the real
screen, in a window that lets every click through and that Windows leaves out of anything that
records the screen. So viewers don't see it twice. Older versions of Windows can't leave it out, and under
Wayland no app can place such a window. There, under X11, and whenever that window can't be seen, it is in the
preview of the person's own share, which opens for it. While the picture is
[enlarged](../app/share_part/README.md#the-zoom), the app doesn't know which part of the screen viewers see, so the dot is
only in the preview then. A preview of the whole screen with a frame shows no dot meanwhile.

## The connection

Someone who is not in the call connects to the channel's room as
`<user id>:<session id>:watch`. A viewer who is in the call uses the connection they have.

- `POST /channels/{channel}/watch` gives the token. The server gives one only to a device
  that is in a watch group of that channel. It allows receiving and nothing else: no tracks,
  no data, no changes to its name or details. It lasts 5 minutes, which only limits
  connecting.
- The connection starts with automatic subscribing off. The app subscribes to the tracks of
  the shares it watches, and to nothing else. People in the call also get only the shares
  that they opened.
- Someone who is in a call and watches a share elsewhere has two connections, and the picture
  could squeeze the voice. When the voice of the call suffers, the app asks for the light size of
  the picture, if [there are two](#two-sizes). If there is one, or that is not enough, it pauses
  the picture. It tries again after 15 seconds, and waits longer each time that this does not
  help, up to 2 minutes.
- With several pictures, half of them pause, then half of the rest if the voice still
  suffers. They come back one by one. The one that the person made large is the last to
  pause. The first one of their own call never does, because it shares the connection of the
  voice, but others in that call do. A paused one keeps its place in the group.
- Someone who wants only the sound keeps their place in the group and its keys. Their app
  unsubscribes from the picture, so the media server stops sending it, and forgets the key of
  the picture until they want it back. Such a share doesn't pause for the voice of a call: the
  sound alone is too little to help it.
- Without a call there is no voice to go by. Then the app looks at how many packets of the
  pictures get lost, and pauses in the same way. One picture always stays.
- A picture that is nowhere on the screen for 5 seconds is not sent to that viewer until it is
  back: on another page, or scrolled out of sight. Its sound goes on, and the viewer stays in
  the group and on the list. Coming back takes one key frame from the sharer.
  A share whose last seconds are kept for clips goes on coming in.
- The same goes for every picture while the app can't be seen. On a phone, that is with the screen off, or
  behind another app. A small picture over other apps is still seen. On a computer, it is while the window is
  minimized or beside the clock, and no stream has a window of its own. Wayland doesn't tell the app that it
  is minimized, so there the pictures go on.
- The server's check every second disconnects a watch connection that is in no watch group,
  whose owner may not watch, or that has any other right. It never changes the rights to
  fit, so the connection can't grow into one that sends.
- The connection never counts as someone in the call: not in `presence`, not for the limit
  of a temporary channel, and not for keeping an empty one alive. Apps never list it.
- The media server does not hide it from the others in the room.

## Two sizes

A share that a graphics card encodes in H.264 or AV1 can go out in two sizes: the one that the sharer
chose, and a light one of 540 lines with up to 1.2 Mbps. One encryptor with one key does both, as
[call keys](call-keys.md) says. So both reach the same people, and nobody else.

**The sharer's app** asks the share part for the light size only if the
check of the upload leaves room for both, or nobody knows the upload. The
[share part](../app/share_part/README.md#two-sizes) ends it when there turns out to be no room. It also ends when the
sharer's voice suffers. It then stays away until the next connection. It comes on top of
the bitrate that the server allows for a share, because no viewer gets more than that from it.

**The viewer's app** chooses for each picture, and the viewer can choose "Sharp" or "Light" instead
of "Automatic":

- Up to 648 lines on the screen, it asks for the light size. From 720 lines on, it asks for the sharp
  one. In between it changes nothing, and it waits for 3 seconds before it goes down, so that dragging
  a window does not make the picture jump.
- When the voice of a call suffers, pictures on "Automatic" go to the light size first. If that is not enough, or
  none of them can, some of them pause.
- It only ever says what it wants at most. The media server sends the light size anyway while the
  viewer's connection is too slow for the sharp one.
- When the pictures stop for half a second, the app asks for the other size by itself, because the media
  server takes longer to notice. After 10 seconds it goes back to what it wanted, and later each
  time that this was too early.
- It counts the pictures of at most 4 shares every half a second, in turns, because counting costs
  the computer some work.

## Permissions

Watching needs `view_channel` and `connect` in the voice channel, the same as joining. There
is no new permission. Whoever may not come in and see the share by joining can't see it this
way either. A mute by a moderator does not stop someone from watching, as it does not stop
them from listening.

A moderator can take a viewer out as they can take out someone in the call. That person can
then neither watch nor join until they are let back in, or the call is over.

## What people see

- **In the channel list and on the voice channel's page,** someone who shares has a sign, and
  "Watch" next to it. Joining stays a separate button.
- **In the call too,** a share opens when someone presses "Watch". Until then the app does not
  receive it, and says nothing about its encryption.
- **The viewers list** is next to the picture. Those who are not in the call are marked
  "Only watching". A viewer sees themselves in it.
- **The sharer** sees the number of viewers all the time in the call controls, and the list
  one press away. The share window says before sharing that people who may join the channel
  can also watch without joining.
- While a viewer waits for the key, the app says that it is checking encryption. If the
  sharer's app does not let them in within 10 seconds, it says that the share is not
  available. There are messages of their own for a share that ended, one that is full, being
  taken out by the sharer, and losing access.

[Watching a share](https://github.com/Sinoffate/null9/pull/271) shows how this looks.

## Which format the picture has

Every app plays H.264 and VP8. Newer formats need more, so an app that asks to watch says which
of them it can play. The apps for Windows and Linux play AV1
([#536](https://github.com/Sinoffate/null9/issues/536)), and Android does not. Only an app for
Windows plays H.265 ([#508](https://github.com/Sinoffate/null9/issues/508)), and only if its
graphics card does. It starts the program that decodes once to see, and says so only while
"Decode streams on the graphics card" and "Try what comes after 0.5.0" are on. The second one is
needed until the program is signed ([#570](https://github.com/Sinoffate/null9/issues/570)), because
virus protection may block it. When either goes off, every share that it watches asks again without
H.265 at once.

- The person who shares chooses the format. The picture goes out as H.264 while anyone who
  watches, or was just let in, did not name that format. That change comes at once.
- The share goes back to the chosen format once everyone has been able to play it for 30
  seconds, because each change is a short break for all of them.
- If the pictures arrive in a newer format but none can be decoded for a while, the viewer's app
  asks to watch again without that format. So everyone gets H.264. If it played before, that takes
  8 seconds and holds while they watch this share. If no picture was ever decoded, the app leaves
  the format out until it starts again. It then has only the server's word for the format, which
  can at worst lead to H.264.
- Another format takes a new connection, which starts without a key and passes every check
  again. See [Sharing from a separate part](call-keys.md#sharing-from-a-separate-part).
- The server could change the list. Then someone sees no picture, or a share stays H.264. It
  can't get a key that way, or change who watches.

## Messages

[Call key messages](call-key-messages.md#watching-a-share) has the exact fields. In short:

| From | Message | Meaning |
| --- | --- | --- |
| Sharer | `watch_start` | A new group, alone in it. For a stream, also which one |
| Viewer | `watch_ask` | Which group, a new key package, and which other formats than H.264 and VP8 the app can play. Also to begin again, when they can't follow it |
| Server | `watch_offer` | To the sharer: this device asks, with its key package and the formats |
| Server | `watch_offer_ended` | To the sharer: this device stopped asking, so a question about it goes away |
| Sharer | `watch_let_in` | These key packages passed the checks |
| Server | `watch_proposals`, `watch_commit`, `watch_welcome` | As for whispers |
| Sharer | `watch_take_out` | This person may not watch this share any more |
| Server | `watch_ended` | With the reason, such as: the share ended, it is full, the sharer took them out, or they may not watch any more |
| Viewer | `watch_ready` | They can use the new key |
| Server | `watch_everyone_ready` | To the sharer: everyone who watched before is ready |
| Sharer | `watch_sending` | The picture uses the new key. The server passes it to the new viewers |
| Anyone in it | `watch_leave`, `watch_resume` | As for whispers |
| Sharer | `watch_let_point` | Only this viewer may point, or nobody, with the encrypted word for the others |
| Viewer | `watch_point` | Where the dot is, encrypted |
| Server | `watch_pointing` | One of these two, passed on |

- `presence` gains the ids of the watch groups of each person who shares, so that an app
  knows what to ask for. It says nothing about who watches.
- The viewer's messages may come from a connection that is in no call.
- The server answers the same for a share that does not exist and one that the person may
  not see.
- After a restart of the server, the sharer starts a new group, and the viewers' apps ask
  again by themselves. The picture stops for a moment.

## What this does not hide

- **Whoever runs the server** can see who watches what, and when.
- **A changed app that watches** can also get the encrypted packets of the voices from the
  media server. It has no key for them. It can see who is talking and how loudly, because
  LiveKit tells everyone in a room. Our app neither asks for this nor shows it.
- **Whoever runs the server** can also see who may point, and when they do. It can hold a dot
  back, but not read, move or make one.
- **People in the call who don't open the share** don't see who watches it.
- **The media server** sees which of the open shares stand on a viewer's screen right now,
  because it sends only those.
- **The media server** learns which size of a share each viewer gets, and when their app asks for
  another. So it learns roughly how large the picture stands on their screen, whether their
  connection is slow, and whether they chose a size. It could see before how much data each
  viewer gets. Our app says nothing else about the screen or the connection for this, and the
  Null9 server writes none of it down.
- **The media server** sees when the sharer's voice is on for viewers, and from the pauses when
  they talk, as for a voice in a call.
- **The media server** sees who has closed the picture and only listens. The app of the person who
  shares isn't told.
- **A viewer** can record the picture or pass it on.
- **Withheld removals, replays and faking by a viewer who also controls the media server**
  work as described in call keys. Someone who was not really removed stays on the list.

## How it is tested

With real media, and with a changed server for the first four:

1. Someone who only watches gets every packet of the call. They can't decrypt any voice with
   any key they hold.
2. Someone in the call who has not opened the share gets every packet of it, and can't
   decrypt it with a call key.
3. A changed server offers a device of its own: under the name of someone in the call, with
   another key for a verified person, and as someone nobody knows. The first is refused, the
   second waits for the person, and the third is on everyone's list before it can decrypt.
4. A changed server sends a voice as a share, and a share as a voice. Neither is played. It
   also makes a group itself in the sharer's name, and the viewer's app refuses it.
5. A viewer who closed the share, one who was kicked, and one who was timed out can't
   decrypt what comes after, also with a changed app and their old token.
6. A watch connection never gains a right to send, also after permissions change.
7. Viewers come and go every second, one of them on a connection that loses 5% of its
   packets. The key frames are counted, and how long the picture of the others stops is
   measured.
8. A viewer joins the call and leaves it again. They watch on, and are on the list once.
9. A viewer is not in `presence`, takes no place in a temporary channel, and does not keep
   it alive.
10. The Null9 server restarts during a share, and is away for a while.
11. The time from "Watch" to the first picture is measured, for the first viewer and for the
    tenth.
12. Another program and Null9 play different tones while someone shares sound. Only the
    program is in what viewers get, in the call or not, and the program is not in the voice.
13. The size of a key frame at 1080p and 1440p is measured, and whether it makes the sharer's
    voice choppy on a small upload.
14. With the voice of the sharer on, a viewer outside the call hears it and no other voice, and
    one in the call hears it once. The voice and the sound of a share each open with their own
    key only. Nothing goes out with the switch off, muted, deafened, or with the talk key up.
15. An app from before shows nobody new and no problem while that voice is on.
16. The media connection of a viewer is rebuilt, in the call and outside it. The picture comes
    back each time.
17. A viewer closes the picture and opens it again, in the call and outside it. No picture arrives
    meanwhile, the sound has no gap, the picture is back within 2 seconds, and the list stays.
18. Of three people who watch or share, one may point. Only their dot appears, for both others, and
    none while the picture is covered or after it ended. The time until it appears is measured.

### What was measured

With `integration_test/watch_delay_test.dart`, on one computer that ran the servers and
every app, with a 1080p screen, on 27 December 2026. Each line is one run.

| | From "Watch" to the picture: first viewer, then four more | While one viewer came and went 5 times in 20 seconds: time between two pictures for another |
| --- | --- | --- |
| Flutter kit | 0.9 s, then 1.2 to 2.3 s | Median 58 ms, longest 98 ms |
| Flutter kit, and one more viewer loses 5% of the packets | 0.6 s, then 1.4 to 2.7 s | Median 58 ms, longest 91 ms |
| Share part | 0.5 s, then 2.3 to 2.8 s | Median 59 ms, longest 94 ms |

- With nobody coming or going, the longest time between two pictures was 71 to 83 ms. So
  others notice nothing.
- There was one key frame for each time that someone came, and none when they left.
- Later viewers wait for the 2 seconds in which the server gathers changes. Someone who
  opens a share again right after closing it waits twice, 1.8 to 4.6 seconds in all.

Pointing was measured with `integration_test/watch_agreement_test.dart` on 2 January 2027, with both
servers and all apps on one Linux computer. In two times 40 places, a dot reached the sharer and another
viewer after 3 ms in the middle and 5 ms at most. An app sends a place every 50 ms at most, and
the way through the internet comes on top.

The voice of the sharer was measured with `integration_test/viewer_voice_test.dart` on Linux on
28 December 2026, with a tone in the microphone and two others in the shared program. The
voice held 0.01% or less of the program, and the sound of the share as little of the voice. With
the keys of the two swapped, every packet arrived and neither could be heard. An app from
before was not tried with it (15).

The sound was measured with `integration_test/watch_share_test.dart` on Linux on 27 December,
with the Flutter kit and with the share part. The program's two tones arrived on their own
sides, at 100% of their level. Nothing of the voices was in the share, or of the program in
the voice, down to 0.01%. `app/native/share_sound/` tests the recording alone, also on
Windows.

A whole call on a GitHub Windows machine with a virtual sound cable gave the same: both tones
on their own sides within 1% of their level, and 0.01% or less of the voices, for a viewer in
the call and for one outside it. It has not been tried with a real sound card.

While stereo sound goes out, WebRTC gives the app the microphone in two channels too. Until
2026-12-28 the strong noise suppression cleaned only the first, so everyone in the call heard
the sharer's voice twice, cleaned and uncleaned. The test now also checks that a steady tone,
which the suppression removes, stays away while a share has sound.

Not measured yet: ten viewers, 1440p, the size of the key frames, and a sharer with a small
upload (part of 7, 11 and 13). That needs several real computers.

## In which order it is built

1. This design, agreed with `security-engineer`, `network-engineer` and `ux-engineer`.
2. The label and the code for viewers in `call-keys/`.
3. The server's half: messages, the token and the check every second.
4. The app's keys and connection, for all shares at once. It builds on the code for
   whispers in the app that gives a track a key name of its own. That code goes into a pull
   request of its own first, because whispers come only after 0.3.0.
5. The screens.
