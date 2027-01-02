# Better calls and streams

Seventeen features that the project owner asked for on 30 December 2026, in four groups. They picked
sixteen from a list, and casting is their own idea. **The owner agreed to this plan on 30 December
2026. Nothing of it is built yet.** It says what each feature does, what it
needs, and what we left out. Where these groups go among the other plans is not decided here.

Small means about one pull request. Medium is two or three, often for the server and the app. Large
needs a design or a trial of its own first.

| Group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Everyday calls** | [Even out voices](#even-out-voices) | Small | |
| | [Raise your hand](#raise-your-hand) | Small | |
| | [Be right back](#be-right-back) | Small | |
| | [Microphone trouble alerts](#microphone-trouble-alerts) | Medium | A trial for echo |
| | [Knock](#knock) | Medium | |
| **More ways to talk** | [Type to talk](#type-to-talk) | Medium | |
| | [Take the call with you](#take-the-call-with-you) | Medium | |
| | [Step aside](#step-aside) | Medium | |
| **Livelier streams** | [Reactions on a stream](#reactions-on-a-stream) | Small | [Custom emoji](https://github.com/Sinoffate/null9/pull/501), for a server's own |
| | [Tell me when they go live](#tell-me-when-they-go-live) | Medium | |
| | [Pause card](#pause-card) | Medium | |
| | [Your camera in your stream](#your-camera-in-your-stream) | Large | Pause card, [cameras](https://github.com/Sinoffate/null9/pull/535) |
| | [Rewind a stream](#rewind-a-stream) | Large | The buffer of instant clips |
| | [A lighter picture for slow connections](#a-lighter-picture-for-slow-connections) | Large | [Cameras](https://github.com/Sinoffate/null9/pull/535), the pause card, a measurement on a real graphics card |
| **Phone and couch** | [Your phone as a control pad](#your-phone-as-a-control-pad) | Medium | [Private messages](https://github.com/Sinoffate/null9/pull/532) |
| | [Big screen mode](#big-screen-mode) | Large | A trial on a Steam Deck and a TV |
| | [Cast a stream](#cast-a-stream) | Large | The opening for frames from [rewind](#rewind-a-stream), an answer from `security-engineer`, a trial with real devices |

Six sizes are larger than on the list that the owner picked from. Microphone alerts, knock, the
pause card and telling people about a stream were small there. Your camera in your stream and rewind were medium.

## Rules for all of them

- **No voice, picture or key goes anywhere new,** except the picture of a stream that its viewer
  [casts](#cast-a-stream). What the server gets to know is named under each
  feature.
- **A microphone opens only when its person does something for it on that device.**
- An app from before a feature shows nothing or something readable, never something wrong.
- `ux-engineer` draws the screens of a group before its app part is built.
- `app/lib/call/` is changed by most of these, and by cameras. Those changes merge one at a time.
- `qc-reviewer` gives out the numbers of permissions and database changes.

## Everyday calls

**Done when:** in a call with a quiet, a loud and an echoing person, nobody has to touch a slider or
tell someone about their microphone, and a friend can knock and be let in.

### Even out voices

- **What it does:** the app measures how loud each person is while they talk, and brings them slowly
  towards the same volume. One switch in the voice settings turns it on.
- **Only on the listener's device.** Nobody is told, and nothing is sent.
- **The slider of a person still counts.** It makes them louder or quieter than the others.
- **Limits:** never more than twice as loud, which is the most that the slider allows today. It
  changes only while someone talks, so noise between words is not pulled up. It leaves whispers,
  soundboards and channels set to music alone.
- **How:** the figures come from the media library, which `talking.dart` asks already. A factor for
  each person joins the ones for priority speakers in `livekit_call_service.dart`.
- **Off at first,** until someone has listened to it in real calls.
- **Done when:** in a test call, two voices 12 dB apart come out within 3 dB after 10 seconds of
  talking, and a slider still works.
- **Left out:** squeezing the loud and quiet parts of one voice together.

### Raise your hand

- **What it does:** a button and a hotkey. Raised hands show in the call and in the channel list, in
  the order they went up. A soft sound tells the others, and each person can turn it off.
- **A hand goes down** when its person lowers it or leaves the call, or when someone with
  `mute_members` lowers it. After the person has talked, their app asks whether to lower it.
- **The server keeps the order,** in memory only. Everyone who can see the channel sees it, as with
  muted people.
- **Done when:** three hands show in the same order for everyone, also for someone who joins later.
- **Left out:** muting everyone but the first in line. A moderator can mute already.

### Be right back

- **What it does:** a button and a hotkey. The person's name shows "Back soon" and for how many
  minutes, in the call and in the channel list.
- **It mutes the microphone,** so that nobody hears an empty room. The sound of the call stays on.
- **It ends** when the person presses "I'm back", unmutes, uses their talk key or a whisper key, or leaves the
  call. The app never unmutes by itself. If a camera or a share is still on, the app asks about it.
- **It is not the same as [being away](../server-api.md#using-no-device),** which the app notices by itself and
  which never says since when. Here the person chose to show it. The channel for people who are away works as before.
- **The server keeps it in memory only.** It sends how long it has been, so a wrong clock on a device
  doesn't matter. Everyone who can see the channel sees it, as with muted people.
- **Done when:** someone who joins later sees the same minutes as the others, and it is gone as soon as the
  person can be heard.
- **Left out:** a time when the person will be back. The words of a [status](../server-api.md#status) can say that.

### Microphone trouble alerts

- **What it does:** the app says once in a call when the person is too quiet, distorted or echoing,
  with a button to the setting that helps. Only that person sees it.
- **Never while muted,** or while the talk key is up. The noise removal
  [rests](../voice-settings.md#resting-while-the-microphone-is-closed) then, and the app must not
  listen to a closed microphone.
- **Too quiet and distorted come first.** Too quiet uses the level that the app has. Distorted has to
  be measured before the noise removal, because that hides it.
- **Echo needs a trial.** Only the device that causes an echo can notice it for its own person:
  the others' voices leave through its microphone although nobody there talks. The trial has to
  show that people who talk over each other don't set it off. If they do, we leave echo out.
- **Done when:** recorded samples of each trouble set it off, an hour of normal calls does not, and
  nothing about it is sent, saved or logged.
- **Left out:** telling others about it, and changing the microphone's volume by itself.

### Knock

- **What it does:** someone who may see a voice channel but can't come in presses "Knock", with a
  few words if they like. The people inside hear a knock and see who it is, with "Let in" and
  "Not now". The one who knocked joins by pressing "Join" when they are let in. They never hear about
  "Not now": it looks the same as when nobody answers.
- **A full temporary channel:** letting someone in makes room for that one person. Anyone inside may
  do it.
- **A private channel:** this is a channel where the person lacks `connect`. Letting them in gives
  them more than their roles do, so whoever manages the channel must first turn on "People inside
  can let others in" for it. It starts off.
- **What being let in gives:** joining that one call, until the person leaves it, it ends, or the switch is turned
  off. It also ends when nobody is left who may be there by their own roles. Then the call changes its keys, so
  that the person can't decode anything that comes after. The call marks who was let in, and by whom. It
  gives no reading of messages and no right to let others in. Someone who was
  [taken out](../server-api.md#moderating-a-call), timed out or banned can't knock.
- **A channel that someone can't see** stays invisible. There is no knocking there.
- **The server** keeps knocks in memory for 2 minutes and allows only a few in a row. Letting someone into
  a private channel goes into the log. A person who [blocked](../server-api.md#whispers) the
  other doesn't get their knock.
- **Done when:** the server's tests show that being let in ends with the call, and that nobody can let
  someone into a private channel without the switch.

## More ways to talk

**Done when:** someone who can't speak takes part in a call, two people step aside and come back, and a
call moves from the computer to the phone without a gap that the others notice.

### Type to talk

- **What it does:** a line of text in the call panel. The app turns it into speech and sends it on
  the encrypted track that the [soundboard](../voice-settings.md#sounds-from-a-soundboard) uses. A hotkey opens the line.
- **Others see "reads out"** next to the name, so that nobody takes the voice for the person's own.
- **It follows the rules for speaking:** it needs `speak`, and a moderator's mute stops it. Someone
  who only muted themselves can use it. Lines are limited to 300 characters, and wait for each other.
- **The voice is made on the device, always.**

  | System | Voice |
  | --- | --- |
  | Windows | The [voices installed with Windows](https://learn.microsoft.com/uwp/api/windows.media.speechsynthesis), which give the sound to the app |
  | Linux | Flite, which is built into the app and speaks only English. It came out of a [trial](https://github.com/Sinoffate/null9/issues/626) |
  | Android | Later. The app there can hear soundboards but not send on their track yet. Android also has [voices that need the network](https://developer.android.com/reference/android/speech/tts/Voice), and we must refuse those |

- **Licences matter here.** [Piper](https://github.com/OHF-Voice/piper1-gpl), the best known one, is
  under the GPL, as is eSpeak NG. We don't put either into the app.
- **The volume of the person counts for it,** not the one for soundboards, because the line stands for their voice.
- **The text is not kept,** and never sent as text.
- **Done when:** a line of 10 words is heard within 2 seconds in a real call, with the network of the
  machine that made it cut off from everything but the call.
- **Left out:** sounding like a certain person, and translating.

### Take the call with you

- **What it does:** when someone is in a call on one device and opens Null9 on another, that one
  shows "Continue here". It works in both directions.
- **The press is on the new device,** never on the old one. So no microphone opens on a phone that lies
  somewhere else. The call goes on muted if the person was muted.
- **Without a gap:** one person can already be in a call on two devices. So the new device joins
  first, with its microphone and sound off. Once its encryption works, the old one goes silent, then
  the new one takes over, and then the old one leaves. If the new one fails, the old one goes on.
- **Others hear no join and leave sounds.** They still see that a new device is there, and whether its
  code was compared, as [call keys](../call-keys.md#verifying-a-person-once) ask for. It never takes that over from the old
  device. When the old one leaves, the keys of the call change.
- **A shared screen or camera doesn't move.** The app says that they end, and asks first. A
  [stream](../streams.md) that needs no call goes on from the computer.
- **Whispers, recordings and stepping aside** end on the old device.
- **Done when:** in a real call the others miss at most half a second of someone who keeps talking, in
  both directions.
- **Left out:** moving it by itself when someone walks away.

### Step aside

- **What it does:** in a call, someone picks one to three people and presses "Step aside". Those
  who accept hear each other at normal volume, and the rest of the call quietly. The call doesn't
  hear them. "Come back" ends it for that person, and the last one left comes back by itself.
- **It uses [whispers](../whisper-keys.md):** each person in the corner has a whisper group with the
  others, so there is no new kind of key. What is new is that it stays on without a held key, and
  that it needs everyone's yes.
- **The most important rule stays:** the normal microphone never opens by itself. When a corner ends
  because something broke, the person is muted for the call and told so. After "Come back", the call hears
  them again if it did before, and someone who was muted stays muted.
- **Everyone sees who stepped aside,** in the call and in the channel list, so that nobody
  talks to them in vain. The server knows this from the whisper groups anyway.
- **A priority speaker** still comes through at normal volume.
- **Needs** `whisper` in the channel. A moderator's mute counts, and blocked people can't ask.
- **Desktop first.** The Android app refuses whispers until it can show who whispers.
- **Done when:** the tests for whispers also pass for corners: the call gets no sound from them, also
  when the connection breaks or someone comes and goes quickly.
- **Built** as the rules under [stepping aside](../whisper-keys.md#stepping-aside) say. The last one left is
  muted too, because the microphone must not open on the server's word.
- **Left out:** corners across channels. A temporary channel is better for more people or a longer talk.

## Livelier streams

**Done when:** a host streams a game with their camera in a corner, covers the picture for a break, and
sees the viewers' reactions. A viewer goes back to a moment they missed.

### Reactions on a stream

- **What it does:** viewers press an emoji, and it floats up over the picture for everyone who
  watches. The host sees it over their [preview](../streams.md#what-people-get) and in the panel
  of the stream.
- **It is drawn by each app,** over the picture and never in it. Each person can turn it off.
- **The server passes them on and can read them,** like the chat of a stream. It stores nothing. Only
  people who watch may send them, a few in a second at most, and many of the same are shown as
  one with a number.
- **Seeing them over a full screen game** needs the
  [overlay](https://github.com/Sinoffate/null9/issues/222), which is not in the app yet.
- **Done when:** 25 viewers who press as fast as they can don't slow the picture down.
- **Left out:** sounds, and reactions on cameras.

### Tell me when they go live

- **What it does:** "Tell me when they go live" in the menu of a person. When they start a stream, a
  notification names them and the title, and a click opens the stream.
- **It gives nobody new access.** The server tells only people who can see the channel at that moment.
  Someone who blocked the follower, or was blocked by them, sets off nothing.
- **The one who streams decides too:** "Tell people who follow me" stands in the window for starting. It is
  on for a stream from the streams page, and off for a share in a call, which is often
  meant only for the people there.
- **It is quiet when it should be:** not in do not disturb, not for a channel that is set to
  nothing, and at most once in 10 minutes for each person, so that a stream that breaks and starts
  again doesn't ring twice. In streamer mode it follows the rules for other notifications.
- **The server has to keep the list,** because it is the same on all devices, and a phone in the background
  only hears [that something waits](../server-api.md#the-quiet-connection-for-phones).
  Only the follower can see it in the app, but whoever runs the server can read it. It is deleted with either account,
  and joins the table in [children's privacy](../childrens-privacy.md).
- **The followed person isn't told** who follows them, as with every other notification setting.
- **Medium, not small:** it needs a list in the server, the app, and the quiet connection.
- **Done when:** a test shows that someone who can't see the channel, or is blocked, never hears of the stream.
- **Left out:** e-mail, and telling people about a planned stream. [Events](https://github.com/Sinoffate/null9/issues/552)
  do that.

### Pause card

- **What it does:** a hotkey and a button cover the stream with a card: a few words, a color or a
  picture of your own. It keeps running, and viewers stay. The sound of the
  computer is off meanwhile, unless the person chooses otherwise. The microphone doesn't change.
- **It must never leak a picture.** The app says "covered" only after the
  [share part](../../app/share_part/README.md) confirmed that no captured picture goes out any more.
  It has a command for holding pictures back, which this builds on. If the card can't be drawn, the
  picture stops, and nothing new of the screen goes out.
- **The card goes out as the stream's picture,** encrypted as always. So the server never sees it, and
  older apps show it too.
- **Shares that the app captures itself,** on Linux under X11 and on Windows without a graphics card
  encoder, don't pass the share part. There the picture stops, and viewers see "Paused" without the
  card.
- **Done when:** a test looks at every picture that a viewer gets after "covered", for each way of
  sharing, and finds nothing of the screen.
- **Left out:** streams from OBS, which has scenes for this, and moving pictures.

### Your camera in your stream

- **What it does:** when someone shares, they can add their camera and drag it to a corner, at the
  size they like. The preview shows it as viewers will see it.
- **We propose to draw it into the picture,** on the graphics card, in the share part. Then every
  viewer sees it in the right place, there is no new key and no second stream, and it uses the
  same step as the pause card.
- **The other way** sends the camera as a track of its own and lets each viewer's app place it. That is less
  work with graphics cards. But it needs a new key for people outside the call and more upload,
  and older apps don't show it.
- **The camera** opens only when the person adds it, and starts off for each new share. It needs
  `use_camera` as well as `share_screen`. When a moderator stops the camera, it leaves the stream too.
  The server can't see inside the picture, so the app does this, and the server ends a share that goes on with a
  camera it was told about. Stopping a camera goes through the server, which checks the moderator's permission.
- **Only one part of the app can use a camera at a time** on some systems. If it is on in the call, both have to
  get the same picture. That is why this is large.
- **The pause card covers the camera too.**
- **A trial first:** what it costs a game's frame rate at 1440p with 60 pictures a second.
- **Left out:** cutting out the background, several cameras, and shares that the app captures itself.

### Rewind a stream

- **What it does:** a viewer jumps back 10 seconds at a time, up to about two minutes, and presses
  "Live" to return. The voices of a call always stay live. Only the picture and the sound of the
  stream go back.
- **It shares its buffer with instant clips,** whose plan describes it. It holds
  the stream in memory after decryption, never on the disk, and is gone when the person stops watching or is taken out.
- **What we found that makes it large:**
  - **Null9's own shares have no regular key frames,** the only places where playing can start. The
    encoders make one when a viewer needs it. The trial has to find a rhythm, such as one
    every 5 seconds, that viewers don't notice as a drop in quality.
  - **Our media library has no opening** for frames that are decrypted and not decoded. It needs a
    [new build](../decisions/0011-own-build-of-the-media-library.md) with another patch. Android
    uses the ready-made library, so it follows later.
  - **Memory:** two minutes take about 120 MB at 8 Mbps, and 420 MB at 28 Mbps. So there is a
    limit, and heavy streams go back less far.
- **The host decides,** with one switch in the share window for both going back and clips. It starts off. The app can't stop
  a changed app from recording, but should not make a slip last longer than the host expects.
- **The pause card empties the buffer** in the apps of everyone who watches. So a host who shows
  something by mistake can cover it, and nobody goes back to it with an unchanged app.
- **Done when:** going back shows a picture within half a second, "Live" returns without a gap, and
  the live picture for others is as smooth as before.
- **Left out:** slow motion, and going back to before the person began to watch.

### A lighter picture for slow connections

- **What it does:** a viewer with a slow connection gets a smaller picture, and everyone else keeps the
  sharp one. It goes back up by itself. Viewers can also choose: automatic, sharp or light.
- **The server can't make a picture smaller,** because it can't look inside the encrypted video, and that stays so. Instead
  the one who streams sends two sizes, both encrypted. The media server
  [passes on the one that fits each viewer's connection](https://docs.livekit.io/transport/media/advanced),
  which needs only the amount of data and not what is in it. [Cameras](https://github.com/Sinoffate/null9/pull/535) are built
  this way.
- **Two sizes at first,** the one that the host chose and one of 540 lines.
- **What the host pays:** the upload of the second size on top, about 1.2 Mbps all the time, and a second
  picture to encode. So the check that [recommends settings](../roadmap.md) decides whether the computer and the upload can carry it.
  If not, there is one size, as today. The sharp picture never gets worse for the light one.
- **Today a share must have one size only.** The app and the share part both check that and end a share that has more.
  The checks have to allow exactly two, with one encryptor for both, so that nothing is ever encrypted twice in the same way.
- **The light size runs all the time.** Stopping it while nobody needs it would save upload, but starting it again
  could repeat a number that the encryption may use only once. `security-engineer` allows it only if that can't happen.
- **Someone in a call who watches elsewhere** has two connections, and the media server doesn't know that they
  share one line. So the app asks for the light picture when the voice suffers. Today it
  [pauses the picture](../watch-keys.md#the-connection), which stays as the next step.
- **What the server learns:** which viewer gets which size, and so whose connection is slow. It can see how much
  data each one gets already.
- **The [trial](https://github.com/Sinoffate/null9/issues/627#issuecomment-8221201611) of 30 December 2026 recommends it**
  for shares that a graphics card encodes. The other viewers noticed nothing. The slowed one had one stop of about 2 seconds
  when the size changed, where one size left them without a picture for at least 18 seconds. Going back to the sharp picture took 15 to 33
  seconds, and in two shorter runs it had not happened after 18 and 32 seconds. Nobody has measured a real graphics card, H.265 or AV1 yet.
- **It touches rewind and casting:** the buffer must cope with a change of size. For a first Chromecast, the
  light picture may be the one that it can play.
- **Done when:** with one of three viewers slowed down to 3 Mbps, the other two get the same picture as before, and
  that one watches without stops. The trial did not fully reach that, so building it has to shorten the stop at the change, or
  say what is left.
- **Left out:** streams from OBS, which sends one size, and a size of its own for every viewer.

## Phone and couch

**Done when:** someone mutes, plays a sound and stops their stream from their phone while a game fills the
screen, joins a call on the TV without a keyboard, and casts a stream to a TV that has no Null9.

### Your phone as a control pad

- **What it does:** the Android app shows large buttons for the Null9 on the person's own computer: mute,
  deafen, leave, sounds from the soundboard, the pause card, and starting or stopping a stream. People choose
  and arrange them.
- **It works through the Null9 server,** so the phone can be on mobile data and no port is opened.
- **The server must not be able to press a button,** because one of them opens a microphone. So the
  commands are sealed between the person's own devices, with the "own group" of
  [direct messages](../direct-messages.md#your-own-devices), where each device was approved by comparing a
  code. That is why this waits for private messages.
- **The phone sees the computer's state,** such as muted or live, and an answer to each press. These are sealed in
  the same way, so the server can neither read nor fake them. A device that was removed gets nothing more.
- **Two switches on the computer start off:** unmuting from the phone, and starting or uncovering a stream from it. Turning
  the first on is what the person does for the microphone on that device. Without it, the phone can mute but not unmute.
- **Old presses don't count.** The computer drops a command that is more than 3 seconds old or comes
  twice, so the server can't keep an "unmute" for later.
- **Off until the person turns it on, on the computer.** The computer shows that a phone is
  connected, and plays the usual sound for mute and unmute.
- **Starting a stream** uses what the person chose on the computer before. The phone can't look through screens and
  windows. Under Wayland, the desktop asks at the computer.
- **Done when:** a press works within a quarter of a second at home, and a test with a changed server can't
  forge, repeat or delay one.
- **Left out:** controlling other programs, and someone else's phone.

### Big screen mode

- **What it does:** Null9 for the couch, with large text and one clear thing selected at a time, for a
  gamepad. The first version has: the list of voice channels, joining and leaving, who
  talks, mute, volumes, and watching streams in full screen, also without joining voice. Everything else stays in
  the normal view.
- **It is one of the [interfaces](../design/main-screens.md#other-interfaces),** and can also start by itself on a device where the
  person wants that. Those only draw the main screen today, so pages and questions, such as the one about
  someone's code, need a large version too. No warning may be out of reach of a gamepad.
- **Gamepad:** [gamepads](https://pub.dev/packages/gamepads) has the MIT licence and covers Windows, Linux and Android. On Windows it hears
  the gamepad only while Null9 is in front, which is what we want. On Linux the app has to ignore presses while another
  program is in front, so that a press in a game never opens the microphone. It also gives plain
  numbers for the buttons, so we need a table of the common ones.
- **Signing in on a TV** needs a large page of its own, because there is no other way in.
- **Typing:** short ready answers for the chat of a stream, and Steam's own keyboard when Null9 runs from Steam. The rest follows if
  people miss it.
- **A trial first, on real devices:** whether Null9 starts and gets the gamepad in the Steam Deck's
  gaming mode, whether voice goes on behind a game, and whether text can be read from the couch.
- **Done when:** someone joins a call, changes a volume and watches a stream on each device of the trial without touching a keyboard, a
  mouse or the screen.
- **Android TV** uses the same large view, with the remote in place of a gamepad. The NVIDIA Shield
  comes first. It can run our Android app, which needs an entry in the TV's own menu,
  and a trial of whether the Shield decodes our streams smoothly. Talking from a TV comes later: at first it watches and
  listens.
- **Left out:** sharing from the Steam Deck, and settings.

### Cast a stream

- **What it does:** "Cast" next to a stream lists the devices on the person's own network. The
  picked one shows the stream, and Null9 becomes its remote control: pause, volume and stop.
- **The viewer's own app does it.** A TV can't take part in our encryption. So the app that watches
  decrypts the stream, as it does now, and passes it on inside the home. The TV gets no key, no account
  and no address of the Null9 server.
- **Only the picture and sound of that one stream.** Never the voices of a call, the chat or other
  streams.
- **This part is weaker than the rest of Null9,** and the app has to say so before the first time:
  - "Encrypted" no longer covers the way to the TV. With the simplest way, below, others on the same
    network could watch along.
  - The TV and its maker can see what is on it. We can't change that.
- **Encrypted where the device can do it.** An open stream inside the home network is only for devices that can do nothing else, and
  never without the warning.
- **The host sees who casts,** in the list of viewers, and can turn casting off for their stream. It starts allowed.
- **The app opens nothing until someone presses "Cast".** Then it looks for devices, and gives the stream
  only to the picked one, at an address that can't be guessed and only in the home network. It all ends
  when the person stops, stops watching, or is taken out of the stream.
- **What it should reach:** Chromecast, the NVIDIA Shield, Samsung and LG TVs, and a PC at the TV. The PC and
  the Shield can run Null9, so they come first and need no casting, as described below. The others get this:

  | Way | Works with | For and against |
  | --- | --- | --- |
  | [Cast streaming](https://chromium.googlesource.com/openscreen/+/HEAD/cast/docs/protocol_flow.md) | Chromecast, Google TV, and newer LG and Samsung TVs | Made for live pictures, sent straight to the device. The trial has to show the delay, how it is encrypted, and whether an app other than Google's may use it |
  | Google's [ready-made player](https://developers.google.com/cast/docs/caf_receiver/) | The same | It needs no registration with Google. It loads the stream from our app in pieces, so it would be some seconds late. Google's page asks for a player of one's own for encrypted streams, so this one would be open on the home network |
  | DLNA | Older TVs | An old standard that differs from TV to TV. Only if the TVs in the trial are too old for Google Cast |

- **Samsung and LG may not need DLNA.** [LG added Google Cast around 2024, and Samsung began in 2026, also on
  some older models](https://9to5google.com/2026/04/02/google-cast-support-rolling-out-to-samsung-tvs-and-not-just-the-newest-ones/).
  The trial starts by looking at whether the two TVs show up as Cast devices.

- **A player of our own on the TV** would be better protected. But it has to be registered with Google and
  hosted on a website, and Null9 must not depend on either.
- **Format:** Cast devices [differ in what they play](https://developers.google.com/cast/docs/media). The first
  Chromecasts stop at H.264 with 1080p and 30 pictures a second. A stream in another format would have to be encoded again.
- **For another computer, tablet or Android TV with Null9,** none of this is needed. "Watch there" can open the stream on
  it, encrypted all the way, with the sealed commands of the [control pad](#your-phone-as-a-control-pad). It comes first.
- **Done when:** a stream runs for an hour on a Chromecast and on each TV of the trial, stops there within 2 seconds after the viewer was
  taken out, and another computer on the network that doesn't know the address gets nothing from the app.
- **Left out:** casting a whole call, casting outside the home, AirPlay, and casting one's own screen without a stream.

## In which order

- **Everyday calls** can start at any time. The five don't need each other. Even voices and raise your
  hand are the quickest to finish.
- **More ways to talk:** step aside and take the call with you both change who hears the
  microphone, so they are built one after the other.
- **Livelier streams:** the pause card comes before the camera, which uses its drawing step. Rewind comes after
  the buffer for instant clips.
  Telling people about a stream needs none of the others. The lighter picture comes after cameras and the pause card,
  because it changes the same part of sending as both.
- **Phone and couch:** the control pad waits for private messages. Its button for the pause card can follow later.
  Casting to a TV comes after rewind, because both need the same opening in the media library.
- **Trials can run early,** next to other work: echo, voices on Linux, the camera's cost for a
  game, a second size of a stream, key frames, the Steam Deck, and casting to a real device.

**Open issues.** These can start at once: the screens ([#622](https://github.com/Sinoffate/null9/issues/622), [#623](https://github.com/Sinoffate/null9/issues/623)), hands, breaks and knocks on the
server ([#624](https://github.com/Sinoffate/null9/issues/624)), telling followers about a stream ([#625](https://github.com/Sinoffate/null9/issues/625)), the trials of voices ([#626](https://github.com/Sinoffate/null9/issues/626)) and of two sizes
([#627](https://github.com/Sinoffate/null9/issues/627)), starting on Android TV ([#628](https://github.com/Sinoffate/null9/issues/628)), and the test that the pause card never leaks ([#629](https://github.com/Sinoffate/null9/issues/629)). These wait for
something that they name: even voices and microphone alerts ([#630](https://github.com/Sinoffate/null9/issues/630)), hands, breaks and knocks in the app ([#631](https://github.com/Sinoffate/null9/issues/631)), the pause
card ([#632](https://github.com/Sinoffate/null9/issues/632)), reactions ([#633](https://github.com/Sinoffate/null9/issues/633)) and stepping aside ([#634](https://github.com/Sinoffate/null9/issues/634)). After its trial, sending two sizes has one
too ([#712](https://github.com/Sinoffate/null9/issues/712)). The rest get an issue when their turn comes. Since then, type to talk ([#777](https://github.com/Sinoffate/null9/issues/777)), big screen mode
([#782](https://github.com/Sinoffate/null9/issues/782)) and the control pad ([#783](https://github.com/Sinoffate/null9/issues/783)) have one as well.

## What needs an answer first

Nothing any more. `security-engineer` answered all eight questions on
[#561](https://github.com/Sinoffate/null9/pull/561) on 30 December 2026. The conditions stand with each feature:

1. [Knock](#knock): yes. The server enforces it, and the keys of the call change whenever a visit ends.
2. [Step aside](#step-aside): yes, a whisper may stay on without a held key.
3. [Take the call with you](#take-the-call-with-you): yes, one press on the new device may open its microphone.
4. [Your phone as a control pad](#your-phone-as-a-control-pad): yes, and it may unmute if the switch on the computer allows it.
5. [Rewind](#rewind-a-stream): the host's switch starts off.
6. [Your camera in your stream](#your-camera-in-your-stream): yes, if the server also ends a share that goes on with a stopped camera.
7. [Cast a stream](#cast-a-stream): only the picture and sound of that one stream, encrypted where possible, and the host has a say.
8. [A lighter picture](#a-lighter-picture-for-slow-connections): yes, for exactly two sizes under the conditions for cameras: one
   encryptor for the track, a number of its own for each size, no dynacast and no backup codecs. The light size may not stop and
   start again.

The code of each feature still gets its own review.

Not known yet: **only the voices for type to talk and a stream in two sizes were tried,** the second not on a real graphics card. The facts about our own code come from reading it on 30
December 2026, and those about other projects from their own pages.
