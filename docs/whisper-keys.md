# Whisper keys

How someone in a call can hold a key and talk only to chosen people or channels, so that
nobody else can hear it. This is the security design for
[#82](https://github.com/Sinoffate/null9/issues/82), planned for release 0.4. It is built.
An app without a screen that shows who whispers, such as the one for Android, refuses every
invite to listen. It builds on [call keys](call-keys.md), so read that first. The exact
messages are in [call-key-messages.md](call-key-messages.md#whispers).

## The idea

Everyone in a call can work out every sender's key. A whisper therefore needs a key that
the rest of the call never gets. Not playing it on their devices would not be enough.

A device that whispers makes a second MLS group, the **whisper group**. It holds that
device, the **speaker**, and the devices of the people it whispers to, the **listeners**.
It uses the same library, cipher suite and checks as a call. Only the speaker's sound is
ever encrypted with its keys.

All listeners in a group are in the same channel. A whisper to people in several channels
uses a group for each channel. Every member can read a group's member list, so one group
for all of them could show someone who is in a channel hidden from them.

We looked at two other ways:

- **A new random key for each whisper, sent to each listener.** MLS has no way to send
  something to only some of a group, so we would have to design that ourselves.
- **A group for each pair of people.** The speaker would encrypt and upload the sound once
  for each listener.

## The whisper group

It follows [call keys](call-keys.md), with these differences:

| | Call | Whisper |
| --- | --- | --- |
| Who creates it | Whoever the server picks | The speaker |
| Who makes commits | Members take turns | Only the speaker |
| Who sends sound | Everyone | Only the speaker |
| A commit fails for some | Strikes, or a new group | The server removes those devices and adds them again. If it fails for half or more, the speaker starts a new group. A device that rejects twice is left out until the speaker chooses it again |
| The Null9 server restarts | The group is loaded again | The group ends, and the speaker makes a new one |

- **Adding takes both sides.** The speaker chooses the targets. The server passes the
  matching devices to the speaker's app, which lets in only those that pass the checks
  below. The server then proposes these, signed with its key, and the app commits them. A
  device that still waits for a check therefore never holds up a removal.
- **The speaker is the group's first member.** A listener's app accepts a group only if
  that entry also signed the welcome, and it refuses a commit or sound from anyone else.
  It takes the speaker's name from that entry, never from the server's word. It also
  refuses everything that an app refuses in a call.
- **Key packages** are asked for when needed, because everyone involved is online. Each is
  used once.
- **Limits:** 11 whisper groups for each speaker, one of which is for
  [stepping aside](#stepping-aside), in at most 4 channels besides the speaker's own, 100 devices in each, and 50 groups that one device listens to. The
  speaker and the listeners must be in calls of the same server.

### Which devices may be added

A hostile server could propose a device of its own under the name of someone the speaker
chose. So the name is not enough:

| The device | What the speaker's app does |
| --- | --- |
| Belongs to someone chosen from the speaker's call | Adds it only if the call's group has the same identity with the same device key. A compared call code then covers the whisper too |
| Has the same user id and the same key as a verified device | Adds it |
| Any other | Shows the person's name and "not verified", and adds it only after the speaker confirms. It asks once for each device key |

- **A key that does not match** is never added, and there is no way to confirm it. The app
  says that the device is not the one in the call. A verified key offered under another user
  id is refused the same way, with no way to confirm it.
- **A new device while the key is held** follows the same table. One that needs confirming
  stays outside the group and hears nothing until then. The whisper goes on for the others.
- **A code to compare.** Each whisper group has a code like the call code, with the label
  `null9 whisper code v1`. People who are not in the same call can compare it. To verify
  each other for good, they compare their person code.
- **Listeners check the speaker the same way.** If both are in the same call, the device
  key must match or the listener's app refuses the group. Otherwise it shows the speaker
  as "not verified", unless the same user id and key were verified before.

Three more rules keep this true later on:

- **Letting a device in counts for one key package, once.** A confirmation belongs to the
  device key that was on the screen, and never to a newer offer with another key. Letting in ends
  when the device is removed or its owner is no longer chosen.
- **Dropping someone takes effect at once.** The app knows its own choice, so it does not
  wait for the server to propose the removal. It sends nothing until nobody else is in the
  group.
- **Checking again.** Whenever a call's group changes, both sides compare their whisper
  groups with it. Someone who was confirmed as "not verified" may turn up in the same call
  with another device key. Then the whisper ends.

"Verifying a person once" in [call keys](call-keys.md) says how verified keys are
remembered. That comes before whispers.

### When the listeners change

The server proposes a removal as soon as a listener leaves the channel or the call, loses
permission, or no longer wants whispers. The speaker's app commits it at once.

While a removal is waiting, the speaker's app **sends no whisper**. Only the speaker sends,
so it can use the new key as soon as the server has accepted the commit, without waiting
for the others. Someone who was removed therefore hears nothing said after the speaker's
app learned of the removal. A listener who gets the commit late misses a moment of sound.
If the key is still held when the commit is accepted, the whisper goes on by itself.

## Media keys

- For each epoch, the key is 32 bytes from the MLS exporter: label `null9 whisper v1`,
  context the channel id (16 bytes) followed by the speaker's identity, written as in its
  credential. Each channel has its own group, so two connections never share a key.
- It goes to the kit's key provider under a name of its own, `whisper:<group id>`, and
  never under the speaker's identity. Otherwise it would overwrite the key of the
  speaker's normal voice.
- **The app attaches that name to the whisper track itself.** The kit, and our code for
  calls, attach encryption by the sender's identity. A whisper would then get the normal
  voice key, which the whole call has, and still report that encryption works. So the app
  checks which name is attached before it sends or plays any sound.
- Slots, overwriting old keys, the hourly change and "Failing safely" work as in a call.

## How the sound travels

The whisper is a second audio track. It never shares a track with normal voice. Each group
has its own key, so each needs a track of its own.

- **To people in the same call:** the speaker publishes it in the same room. Apps ask the
  media server only for whispers that they have the keys of, so nobody else gets it.
  They stop asking when the whisper ends for them. If they are chosen again, the track
  arrives anew and gets the new keys then.
- **To another channel:** the speaker's app opens another connection to that channel's
  room. Its token allows sending audio and nothing else. The LiveKit server we use cannot
  pass a track from one room to another: that request answers "not implemented" in 1.14.1.

The extra connection uses the same identity as the speaker's device in its own call, but
it is not in the target channel's call group. Apps there refuse its media, as call keys
says for any identity outside the group. There is one exception: a listener's app plays
its track if that identity is the speaker of a whisper group that the app is in, and only
with that group's key. It never plays it with a call key. The app does not list the
connection as someone in the call.

Not asking for a whisper saves bandwidth. It is not what keeps the whisper private. The key
is: a changed app can ask for the track, and gets sound that it can't decrypt. LiveKit can
also limit who may ask, but only for all of a sender's tracks at once, by a list of people.
Whoever joins later would not hear the speaker's normal voice until the list has them. So
the app does not use that.

**The name of the track** is `whisper:<group id>`, like that of its key. It tells an app which
key to try, and everyone in the room can see it. An app uses that key only for a track from
the speaker of that group, and never tries a call key on a track with such a name.

LiveKit drops the older of two connections with the same identity in a room. The app
therefore closes its whisper connection to a channel before the person moves into it.

### Pressing and letting go

1. **On press:** the app closes the normal microphone track. Once that is closed, it opens
   the whisper track.
2. **On release:** it closes the whisper track first. It opens the normal microphone again
   only if it was open before, and sends only sound recorded after the release. The
   microphone hands over sound late, so both stay closed for 200 ms.
3. **If the whisper stops while the key may still be down:** both tracks stay closed, and
   the app says that nobody hears the person. This covers losing the window's focus, the
   device, or every connection or group that the whisper uses. The person may still be
   whispering, so the normal microphone opens only when the app sees the key released, or
   the person turns it on.
4. **If only some channels fail,** the whisper goes on in the others, and the app shows at
   once who no longer hears it.

The two are never open together, or the whole call would hear the whisper.

### When the app can't see the key

Point 3 needs to know when "not down" means released, and when the system only hides the key:

| System | The key counts as released | The app is not sure |
| --- | --- | --- |
| Windows | It is no longer down while the same program is in front as when it was last seen down | Another program came to the front, such as one that runs as administrator, or the lock screen |
| Linux, X11 | It is no longer down | The screen is locked |
| Linux, Wayland on GNOME | The desktop says so | The screen is locked, or the desktop stops passing keys on |
| Linux, Wayland on other desktops | Never | The desktop says that it was released. KDE Plasma 6.6 says so too when another key goes up |

While the app is not sure, both tracks stay closed, unless the normal microphone would stay
closed anyway: for someone who is muted, or whose push to talk key is not down. Then nothing can
get out, so the whisper just ends. Everyone else gets a button to open their microphone.

**Without the Null9 server** there are no whispers, because the speaker's app would not
learn of removals. Normal voice carries on, as described in call keys. After reconnecting,
the app sends nothing until it has the current list of changes.

**Speed.** The group, connections, tracks and encryption are ready before the key is
pressed: from joining a call, for targets saved earlier, or from the moment they are
chosen. Pressing the key then waits for no server. The whisper track stays published and
sends silence between presses. Our goal is that the first sound arrives at most 50 ms later
than normal voice would. See [What it costs](#what-it-costs).

If the group is not ready, the app says so and sends nothing. It never falls back to
normal voice.

Someone who muted themselves can still whisper. Someone whom a moderator muted can't.

### What it costs

Measured on 2026-12-26 on one Linux machine, with the media server and everyone in the call
on it, and a debug build of the app. `app/integration_test/whisper_test.dart` measures it
again.

| | Middle of 25 | Range |
| --- | --- | --- |
| First sound of normal voice after opening the microphone | 46 ms | 39 to 61 ms |
| First sound of a whisper after the press | 55 ms | 43 to 62 ms, and once 196 ms |

So a whisper starts about 9 ms later than normal voice.

After the microphone was cut off, sound kept coming for 34 to 64 ms in 15 tries, without noise
suppression. The strong noise suppression adds 10 ms. The 200 ms after a release
leave room for both.

| Extra connections | Processor, of one core | Memory | Traffic |
| --- | --- | --- | --- |
| None | 36% | 640 MB | |
| Each one, silent | About 1% more | About 5 MB more | About 50 kbit/s |
| Each one, whispering | About the same | About the same | About 145 kbit/s |

The traffic is everything that the machine sent to itself, so an app sends less than that.
The limit of 4 other channels can stay: a whisper to all of them takes about 0.6 Mbit/s of
upload. Not measured on Windows, Android or over the internet.

## Stepping aside

Two to four people in a call can step aside: they hear each other at normal volume and the rest of
the call quietly, and the call doesn't hear them. Each of them whispers to the others, with the
groups, keys and checks of any whisper, so there is no new kind of key. This differs:

- **No key is held.** The whisper stays open until the person comes back, and otherwise follows their
  usual way to talk. So someone who muted themselves is not heard there either.
- **Everyone says yes first.** One person asks up to three others, who have a minute to answer. It
  begins with the first yes. Nobody can join or be added later who was not asked at the start, and
  those who were asked see who else was.
- **The person's app decides who hears them:** only people whom the person picked, or who were named in the
  question that they said yes to. The server says who of them is there now. It can leave
  someone out, but can't add anyone. An app that is told that its person is aside without their yes does
  nothing, and tells the server that they are not.
- **The normal microphone closes first,** before the app even knows whether the others have the
  keys. Until they do, nobody hears the person, and the app says so. After 20 seconds without
  anyone who can hear them, it ends.
- **The normal microphone never opens by itself.** Only "Come back", pressed on this device, makes it
  as it was: open if it was open, and muted if the person was muted before or muted themselves meanwhile. For 200 ms
  after that, both stay closed, as after a whisper. In every other case, the person is muted for the call
  and told why: the last one left, someone taken out by the server, and anything
  that broke. This holds for changing the channel or joining again too.
- **Everyone in the channel sees who stepped aside,** but not with whom. The server knows it, as it
  knows the members of every whisper group.
- **Blocks stay hidden.** Someone who can't be asked is "can't be asked now", whatever the
  reason. If someone blocks a person they are aside with, they are the one who is taken out.
- **Nothing else goes there.** A sound from the soundboard still goes to the whole call, and
  typing to talk waits until the person is back. What is said aside is not in a recording of the
  call, and people who only watch a stream don't hear it.

The app on phones can't show who whispers yet, so it answers every question with no.

## Permissions and moderation

- A new permission, `whisper`, is needed in the channel where the listener is, together
  with `view_channel`, `connect` and `speak` there. A whisper can't reach a channel that
  the speaker could not talk in.
- A person can be chosen only while the speaker can see the channel they are in. Otherwise
  the app shows the same "not available" as for someone offline, so that whispering does
  not reveal a hidden channel.
- **Muted by a moderator:** no whispers either, in any channel of that server. The media
  server must refuse the speaker's audio on every connection, whatever the app calls it.
- **Timed out, kicked, banned, or without permission:** the server ends the person's
  whisper groups, proposes removing them from everyone else's, disconnects their extra
  connections, and gives them no new token. An old token does not help: the server
  disconnects it again each time. The rules in call keys for removals apply.
- **Listeners decide too.** Each person can turn whispers off, or block one person's. The
  server then does not propose them, and their app does not give a key package.

## What people see

- **The speaker** sees who will hear it, taken from the groups' member lists and not from
  the server, before and while the key is held. Devices that are not verified are marked.
- **A device that is not verified** gets a question of its own before it may listen. After
  that, the two can compare the whisper code, which works like the call code.
- **The listener** sees "whispering to you", the speaker's name, and who else in this
  channel hears it. The app does not show whether other channels hear it too. The
  app shows this because the sound was decrypted with a whisper key. It never relies on a
  track name or label from the server. Normal voice can therefore not pass for a whisper,
  or a whisper for normal voice.

## What this does not hide

- **Whoever runs the server** can see who is in each whisper group, and when someone
  whispers.
- **Others in a room the whisper is sent to** can see with a changed app that the track
  exists, when it is used and how loud it is, because LiveKit tells everyone in a room who
  is making sound. Our app leaves whisper tracks out of its sign for who is talking, and
  never tells the Null9 server that a whispering person talks in the channel. They get neither the sound nor the list of listeners from it.
- **Being chosen as a target.** The extra connection is ready before the first whisper.
  With a changed app, everyone in the target channel can see from LiveKit's list that the
  speaker is connected to it, and so may whisper to someone there. LiveKit can hide a
  connection, but its Flutter kit plays only tracks of people on that list. The app closes
  the connection when the speaker no longer has a target in that channel.
- **Listeners do not learn** that the same whisper also goes to another channel.
- **People in the call** may notice that the speaker's normal voice stops.
- **Listeners** can record a whisper or pass it on. A listener who also controls the media
  server could fake the speaker's whisper to the other listeners, as in a call.
- **Replays.** A hostile media server can repeat a whisper to its listeners while the key
  is still held, as in a call.
- **Withheld removals.** As in a call, removing a listener relies on an honest Null9
  server. Until then they stay on the list that the speaker sees.

## How it is tested

Each of these is an automated test. `app/integration_test/whisper_test.dart` has 1 to 6 and 9
with real media. It also runs 1, 5 and 6 for people who
[stepped aside](#stepping-aside). For 5, losing an extra connection or unplugging the microphone is still to be
added. There, the app that is attacked is told what a changed media server would
say. What needs a changed Null9 server's own signature, in 3 and 4, is in
`call-keys/tests/whisper.rs`, and 6 to 8 are also in the server's tests.
[#13](https://github.com/Sinoffate/null9/issues/13) repeats the first four with changed
servers:

1. Someone in the call who is not a listener gets every packet of a whisper from a changed
   media server. They can't decrypt any of it with any key they hold.
2. The same for someone in the target channel who joined after the whisper ended, and for
   a listener who was removed before it started.
3. A changed server proposes a device of its own: under the name of someone the speaker
   did not choose, as a second device of someone chosen from the call, with another key for
   a device in the call, and for someone in another channel, also while the key is held.
   The speaker's app refuses the first three, and the last hears nothing until confirmed.
4. A changed server swaps the labels of the normal and whisper tracks. Neither is played as
   the other. A track from an extra connection plays for nobody who is not a listener,
   even if it is encrypted with a call key. The server also creates a group itself and
   tells a listener that someone else is the speaker. The listener's app refuses it, or
   shows the speaker as not verified if the two are not in the same call.
5. The key is pressed and let go quickly, many times, also while reconnecting and during a
   change of listeners. The window's focus, the device and each connection are also lost
   while the key is held and the person keeps talking. The rest of the call never gets a
   whispered sound, and the normal microphone opens only after the release.
6. A muted or timed out person can't whisper in any channel, also with a changed app and a
   token from before.
7. A whisper to a person in a channel that the speaker can't see gives the same answer as
   for someone offline.
8. A whisper goes to a visible and a hidden channel at once. Nothing sent to a listener in
   one names anyone in the other.
9. The extra delay of the first sound is measured against the goal.

## Still to settle when it is built

- Whether a hidden connection can work with a small patch to the kit, so that a channel
  cannot see that it was chosen.
- Whispering back to whoever just whispered. It would use a group of the listener's own.
