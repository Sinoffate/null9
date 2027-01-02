# Six more for calls and streams, and for your own computer

Six features that the project owner picked from a list on 1 January 2027, after the ones in
[the third plan](third-calls-and-streams.md).
**The owner agreed to this plan on 1 January 2027. Of it, only
[night voice](../voice-settings.md#night-voice) is built, for Windows and Linux.** The sizes and the
[rules for all of them](calls-and-streams.md#rules-for-all-of-them) are the same as there.

| Joins the group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Everyday calls** | [Night voice](#night-voice) | Small | [Even voices](https://github.com/Sinoffate/null9/pull/817) |
| | [Blur what is behind you](#blur-what-is-behind-you) | Medium | |
| **Livelier streams** | [Share a part of your screen](#share-a-part-of-your-screen) | Medium | The [pause card](calls-and-streams.md#pause-card) |
| | [Director](#director) | Medium | |
| **Make it yours** | [Start where you want](#start-where-you-want) | Small | |
| | [Control Null9 from other programs](#control-null9-from-other-programs) | Medium | |

## Night voice

- **What it does:** a switch in the call for people who talk softly because others sleep. Null9 makes their voice louder before it is sent.
- **Automatic volume alone isn't enough.** It evens out part of the difference: in our [measurements](https://github.com/Sinoffate/null9/pull/817), a voice
  that was 20 dB quieter still came out 12 to 15 dB quieter.
- **What else has to change while it is on:** noise removal is set to gentle, because strong removal takes a very quiet voice for noise. Who had turned it off keeps it off. Voice activation opens at a
  quieter sound. Loud moments are held back at once, so that a laugh doesn't hurt anyone's ears.
- **It can't tell a soft voice from a fan.** With a noisy room, others hear more of the room, and the app says so.
- **It only holds until the person leaves voice,** also when they move to another channel, so that nobody is far too loud the next day.
- **Nothing new opens the microphone,** and nobody is told. The server learns nothing.
- **Done when:** recorded soft voices arrive within 6 dB of a normal one, a shout arrives no louder than without it, and someone tried it with a real microphone.
- **Left out:** changing how a whisper sounds, and turning it on by the clock.

## Blur what is behind you

- **What it does:** two choices for a camera in a call, a blurred background or one plain color. The picture is changed on the person's own device, before it is encrypted.
- **No picture goes to a service.** A small model finds the person in each picture. The first one to try is Google's for selfies:
  249 KB, [Apache 2.0](https://developers.google.cn/static/ml-kit/images/vision/selfie-segmentation/selfie-model-card.pdf), made for people
  [less than 2 meters](https://chuoling.github.io/mediapipe/solutions/selfie_segmentation) from the camera. Our noise removal already has a library that runs such models.
- **The [trial](https://github.com/Sinoffate/null9/pull/994) says that it works** on Windows and Linux, with about 9 ms for each picture of 720 lines. Our build of the media library needs no change. How it behaves now is in [Cameras](../cameras.md#what-is-behind-a-person).
- **Never a clear picture by mistake.** The camera sends nothing until the effect runs, and nothing while the effect is late, has failed or starts again, for example when the picture changes its
  size. The app says so.
- **It is no promise of privacy.** In the trial, a small piece of the room showed clearly in 16 % of the pictures and a large one in 8 %, all of those in one of 12 rooms. What a person holds and
  people behind them often show. The owner decided on 1 January 2027 to build it anyway. The app says all this in plain words before the first use, and that the plain color gives away less.
- **The preview shows exactly what the others see.**
- **Next to a game,** the effect has a lower priority, and the camera drops to 15 pictures a second when the computer is busy. A game that needs every core of the processor can still lose more than 5 %
  of its pictures.
- **Done when:** in a call with the blur on, the whole room is never sent clearly, not when the effect starts, stops or fails, and with a core to spare a game loses no more than 5 % of its pictures.
- **Left out:** Android, until someone tried the effect on a real phone. A picture of your own as the background, other effects for the face, and the camera in a stream at first.

## Share a part of your screen

- **What it does:** you draw a frame, and viewers see only what is inside it. On a very wide screen, they get a picture that fits theirs.
- **The rest never leaves the computer.** The [share part](../../app/share_part/README.md) cuts the picture before it is encoded, in the same step as the pause card.
- **You draw the frame on a picture of your screen,** in the window for sharing. That works the same on Windows and under Wayland. Ready-made frames are the middle, the left half and the
  right half.
- **You see it while you share.** On Windows, a thin line around the part lies on the screen, and viewers don't see it. Under Wayland an app can't place such a line, so there the
  preview of your own share shows it.
- **If it isn't sure where the frame is,** nothing is sent, and never the whole screen.
- **The frame can be moved during the share.** Viewers see the pause card until the new place counts.
- **If the screen changes,** because its size changes or it is unplugged, viewers see the pause card until you look at the frame again.
- **It doesn't protect from what moves into the frame,** such as a notification. The window for sharing says so.
- **With [apps that cover your screen](third-calls-and-streams.md#apps-that-cover-your-screen),** the whole screen counts, not only the frame. So that stays as strict as it is.
- **Zoom** stops at the edge of the frame.
- **Done when:** a test with moving pictures finds no dot from outside the frame, also while the frame moves, and text inside is as sharp as in a share of the whole screen.
- **Left out:** shares that the app captures itself, on Linux under X11 and on Windows without a graphics card encoder, two frames at once, and Android.

## Director

- **What it does:** when several people stream in a channel, one person picks which stream is large for everyone who follows, like a sports broadcast.
- **Following is a choice.** People press "Follow the director". They can look at something else at any time, and come back with one press. Nobody's picture changes unasked.
- **Who can direct:** anyone in the call who may `start_streams` there, if nobody does yet. Someone who may `take_out_members` can take it over. Everyone sees who directs.
- **The director chooses only among streams that run.** They can't start one, and nobody sees a stream through them that they may not watch.
- **Each follower still asks to watch,** as today. So the keys, the list of viewers and the limits stay as they are, and the one who streams sees who watches.
- **Switching has to be quick.** The director can mark the next stream. The followers' apps then open it in the background, as far as their four streams and their connection allow.
- **Sound follows the picture.** Voices in the call don't change.
- **The server knows** who directs, which stream is large and which is next. It keeps that in memory only.
- **If the director leaves,** the last choice stays until someone else takes over.
- **Done when:** with four streams and ten followers, a marked stream is large for everyone within one second, and a follower with a slow connection keeps hearing the call.
- **Left out:** cameras, drawing over the picture, one recording of the whole show, and sending it to other services.

## Start where you want

- **What it does:** a choice for each device: open where Null9 opens today, open a certain channel, or join your usual voice channel.
- **Joining is always muted,** also if the person's microphone is usually open when they join. They open it themselves.
- **Others see you at once.** The choice says so: "People see you in the channel as soon as Null9 starts."
- **Only when the person starts Null9.** Opening it from a notification or the widget goes where that leads. After an update nothing is joined. Null9 restarts for one only outside a call.
- **It never takes a call away.** If the person is in a call on another device, it only shows the channel.
- **If it can't join,** because the channel is gone, full or closed to them, Null9 opens the server and says why, once.
- **The server learns nothing new.** The choice stays on the device.
- **Done when:** a test shows that no sound is sent before the person unmutes, and each of the reasons above has its sentence.
- **Left out:** starting Null9 with the computer, and different channels for different days.

## Control Null9 from other programs

- **What it does:** your own scripts and button boxes can mute you, join a channel or play a sound of the soundboard. Only on your computer.
- **Off until you turn it on,** and each program is allowed by itself. The settings list them, with what each may do and when it last did something. Each can be taken out alone.
- **No web address.** Any page in a browser could call one. Instead it is a pipe on Windows and a socket in the person's own folder on Linux, which only the same user of the computer can open.
- **For scripts there is a small command,** such as `null9 mute`. Button boxes that can start a program use it as well, and need nothing from us.
- **The list of commands is short and fixed:** mute, unmute, deafen, undeafen, leave, join a channel, play or stop a sound, and the pause card on or off.
- **Three of them have a switch of their own, off at first:** unmuting, joining with an open microphone, and taking the pause card away. It is the same rule as for the
  [phone as a control pad](calls-and-streams.md#your-phone-as-a-control-pad). A moderator's mute stays.
- **What a program can read:** whether you are in a call, muted and covered. No names, channels or messages.
- **You always notice.** Each command makes the usual sound and sign.
- **It can't protect from a bad program on your computer.** Such a program can press keys already. The app says so, and doesn't call the list of programs a lock.
  The list is there to see what each program did, to give each only what it needs, and to take one out.
- **Joining goes by a name that the person typed.** It is looked up only among the channels that they can see and join. A program learns "done" or "refused", and the same "refused" for every reason, so
  that it can't find hidden channels by trying names.
- **Never on the list:** starting a share or camera, messages, settings, people, and anything of a server's moderation.
- **Done when:** a command works within a tenth of a second, a test shows that a page in a browser, another user of the computer and a program that was taken out get nothing, and a flood
  of commands doesn't slow a call.
- **Left out:** control over the network, ready-made plugins for certain button boxes, and Android.

## In which order

- **At once:** start where you want, and the director.
- **After its trial,** which is done: the blur.
- **After even voices:** night voice, because both change the same part of the microphone's sound.
- **After the pause card:** sharing a part of the screen, next to zoom and [two sizes](https://github.com/Sinoffate/null9/issues/712), one after the other.
- **Also at once:** control from other programs. It shares its list of commands with the control pad on the phone ([#783](https://github.com/Sinoffate/null9/issues/783)).
- What changes `app/lib/call/` merges one at a time, as before.

**Open issues:** the drawings ([#932](https://github.com/Sinoffate/null9/issues/932)), night voice ([#933](https://github.com/Sinoffate/null9/issues/933)), the trial of the blur ([#934](https://github.com/Sinoffate/null9/issues/934)), a part
of the screen ([#935](https://github.com/Sinoffate/null9/issues/935)), the director ([#936](https://github.com/Sinoffate/null9/issues/936)), where Null9 starts ([#937](https://github.com/Sinoffate/null9/issues/937)) and control from other
programs ([#938](https://github.com/Sinoffate/null9/issues/938)). Building the blur is [#1013](https://github.com/Sinoffate/null9/issues/1013).

## What needs an answer first

`security-engineer` has [agreed to all three parts](https://github.com/Sinoffate/null9/pull/947) that touch its work. The conditions are in the texts above. It reviews each when it is built.

From `ux-engineer`: drawings of the frame, the director's view, the choices for the camera and the list of programs.

Not known yet: **only the blur was tried.** The facts about our own code come from reading it on 1 January 2027, and those about the model from its own pages.
