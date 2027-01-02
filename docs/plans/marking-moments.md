# Marking moments in a stream or recording

One more feature that the project owner picked from the feature list, on 2 January 2027. **The owner has not agreed to this plan yet, and
nothing of it is built.** The sizes and the [rules for all of them](calls-and-streams.md#rules-for-all-of-them) are the
same as for the other calls and streams.

| Joins the group | Part | Size | Needs first |
| --- | --- | --- | --- |
| **Livelier streams** | [In a recording of a call](#in-a-recording-of-a-call) | Medium | A drawing |
| | [In your own stream](#in-your-own-stream) | Medium | A drawing, and [instant clips](more-game-nights.md#instant-clips) |

## What both parts share

- **One key marks the moment.** It works while a game is in front, where the system allows it. Nobody has to stop playing. There is no
  key for it until the person sets one. The same is a button in the call panel, and a command for
  [other programs](../control-from-programs.md) such as a button box.
- **A quiet sound and a line, "Marked at 1:12:30",** say that it worked. Only the person who pressed it hears the sound.
- **Afterwards there is a list of marks,** with the time of each. The person can play one, cut its ends, give it a name, keep it as a file or delete it.
- **Nobody else learns of a mark,** and nothing of it goes to the server. Marks stay on the computer where they were made.
- **Nothing is posted by itself.**

## In a recording of a call

[Recording a call](../call-keys.md#recording-a-call) keeps the sound, without any picture.

- **What it does:** each mark remembers where in the recording it was. Afterwards, one press plays from 20 seconds before it.
- **Cutting:** the person moves the two ends and saves that part as a sound file of its own. The whole recording stays as it is.
- **Without the recording there is no mark:** the key says so if nothing is being recorded. It never starts a recording, because that has a sign that everyone sees.
- **The marks are in a small file beside the recording,** with times and the names that the person gave them. Nothing about the channel or the people is in it. If it is lost, the recording still plays.
- **No "Post" button.** Saving a part writes a file on this computer and nothing else. People agreed to a recording, and not to having their voices posted. The app says so when a part is saved.
- **New for the app:** it can write recordings but not play them yet. So it treats every file as if a
  stranger had sent it. It is decoded by a memory-safe library in a separate program with no rights and no keys, so a broken or swapped file fails safely.
- **Was it changed?** Null9 puts a seal on each of its own recordings, made by a reviewed library with a key that stays on the device. A
  file whose seal doesn't fit is shown as "Changed, or not from this app", and can still be played in that program. So is one
  from before this feature. After a crash the app says that it can't check the file. The seal can't stop somebody who controls the whole computer.
- **The list of marks is read with the same care:** it has a limit, and a broken one never touches the playing.
- **Done when:** a mark made in the third hour is off by less than half a second, a recording that ended in a crash keeps its marks, a cut part sounds exactly like the same seconds of the whole, and broken, swapped and endless files never harm the app.

## In your own stream

Null9 keeps nothing of a stream today. An hour at 8 Mbps would take about 3.6 GB.

- **What it does:** each mark saves 30 seconds of the picture and sound of the stream: 25 before the key and 5 after it. The rest of the stream isn't kept.
- **How:** while the person streams, the app holds the last 30 seconds in memory. A mark writes them into a file on the computer. This is the
  file and the player of [instant clips](more-game-nights.md#instant-clips), which so far keep only streams that one watches. The groundwork for those is
  [merged](https://github.com/Sinoffate/null9/pull/1047).
- **Two programs send a stream:** the app itself, or our [share part](../../app/share_part/README.md) under Wayland and with a graphics card. Each has to hold
  its own pictures. That is what makes this part medium.
- **Off until the person turns it on** in the share window, which then remembers it. Holding the stream needs memory, and a full picture every few seconds costs a little upload.
- **Afterwards** the marks are on the page that says [how the stream went](../streams.md#how-a-stream-went). Each can be posted as a clip, by the rules for those. A share in a call
  has no such page, so a line in the call panel leads to its marks. Signing out leaves the files, because the person owns them.
- **No voices from the call,** as with every clip. That would be a recording.
- **Nothing that was covered:** the [pause card](calls-and-streams.md#pause-card) empties everything that is held, in both programs, before the card is up. A mark right after it holds less, and one under the card says that there is nothing to keep.
- **On the disk:** 30 seconds take about 30 MB at 8 Mbps, and 105 MB at 28 Mbps. They are not encrypted, like recordings, and only their owner may read them
  where the system knows that. Where it doesn't, the app says so. It also shows how much all marks take. It stops saving, and says so, when less than 2 GB is free. Nothing is deleted without the person.
- **Done when:** ten marks in a stream all play with picture and sound together, the live stream drops no more pictures than without it, and a test finds nothing of a covered screen in any file.

## Left out

- **Keeping a whole stream on the disk.** OBS does that well, and [works with Null9](../obs-streams.md).
- **Marks by viewers.** They get instant clips.
- **Joining clips into one video,** and finding good moments by itself.
- **Android.** It can't record calls, and its media library can't hold a stream yet.

## What comes when

1. Both parts are drawn together by `ux-engineer`.
2. Marks in a recording. They wait for nothing else.
3. Marks in a stream, after instant clips. Those come next after their groundwork, and have no builder yet.

## What others said

`security-engineer` agreed to both parts on 2 January 2027: cutting one's own recording, clips of one's own stream on the disk, and playing recordings. The
conditions are in the texts above. It reviews both parts when they are built.
