# Whisper keys

How someone in a call can hold a key and talk only to chosen people or channels, so that
nobody else can hear it. This is the security design for
[#82](https://github.com/Sinoffate/null9/issues/82), planned for release 0.4. Nothing here
is built yet. It builds on [call keys](call-keys.md), so read that first.

## The idea

Everyone in a call can work out every sender's key. A whisper therefore needs a key that
the rest of the call never gets. Not playing it on their devices would not be enough.

Each device that whispers has a second MLS group, the **whisper group**. It holds that
device, the **speaker**, and the devices of the people it whispers to, the **listeners**.
It uses the same library, cipher suite and checks as a call. Only the speaker's sound is
ever encrypted with its keys.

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
| A commit fails for some | Strikes, or a new group | The server removes those devices and adds them again. If it fails for half or more, the speaker starts a new group |
| The Null9 server restarts | The group is loaded again | The group ends, and the speaker makes a new one |

- **Adding takes both sides.** The speaker chooses the targets. The server proposes the
  matching devices, signed with its key. The speaker's app commits only devices of people
  it chose, or people shown to it in a channel it chose.
- **Listeners refuse** a commit or sound from anyone but the speaker, and everything that
  an app refuses in a call.
- **Same devices.** When a listener is also in the speaker's call, both apps check that the
  device key is the same in both groups, so a compared call code covers the whisper too.
  For people in other channels the code has not been compared, and the app says so.
- **Key packages** are asked for when needed, because everyone involved is online. Each is
  used once.
- **Limits:** 5 whisper groups for each speaker, 100 devices in each, and 50 groups that
  one device listens to.

### When the listeners change

The server proposes a removal as soon as a listener leaves the channel or the call, loses
permission, or no longer wants whispers. The speaker's app commits it at once.

While a removal is waiting, the speaker's app **sends no whisper**. Only the speaker sends,
so it can use the new key as soon as the server has accepted the commit, without waiting
for the others. Someone who was removed therefore hears nothing said after the speaker's
app learned of the removal. A listener who gets the commit late misses a moment of sound.

## Media keys

- For each epoch and each channel the whisper goes to, the key is 32 bytes from the MLS
  exporter: label `null9 whisper v1`, context the channel id (16 bytes) followed by the
  speaker's identity. Separate keys mean that two connections never share one.
- It goes to the kit's key provider under a name of its own,
  `whisper:<group id>:<channel id>`, and never under the speaker's identity. Otherwise it
  would overwrite the key of the speaker's normal voice.
- Slots, overwriting old keys, the hourly change and "Failing safely" work as in a call.

## How the sound travels

The whisper is a second audio track. It never shares a track with normal voice.

- **To people in the same call:** the speaker publishes it in the same room, and tells the
  media server to send it only to the listeners.
- **To another channel:** the speaker's app opens another connection to that channel's
  room. Its token allows sending audio and nothing else. The LiveKit server we use cannot
  pass a track from one room to another: that request answers "not implemented" in 1.14.1.

Limiting who the media server sends it to saves bandwidth. It is not what keeps the
whisper private. The key is.

### Pressing and letting go

1. **On press:** the app closes the normal microphone track. Once that is closed, it opens
   the whisper track.
2. **On release:** it closes the whisper track first. It opens the normal microphone again
   only if it was open before.

The two are never open together, or the whole call would hear the whisper. Losing the
window's focus, the device, or the connection counts as letting go.

**Speed.** The group, connections, tracks and encryption are ready before the key is
pressed: from joining a call, for targets saved earlier, or from the moment they are
chosen. Pressing the key then waits for no server. Our goal is that the first sound
arrives at most 50 ms later than normal voice would. That is a proposal, not yet measured.

If the group is not ready, the app says so and sends nothing. It never falls back to
normal voice.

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
  connections, and gives them no new token. The rules in call keys for removals apply.
- **Listeners decide too.** Each person can turn whispers off, or block one person's. The
  server then does not propose them, and their app does not give a key package.

## What people see

- **The speaker** sees who will hear it, taken from the group's member list and not from
  the server, before and while the key is held.
- **The listener** sees "whispering to you", the speaker's name, and who else hears it. The
  app shows this because the sound was decrypted with a whisper key. It never relies on a
  track name or label from the server. Normal voice can therefore not pass for a whisper,
  or a whisper for normal voice.

## What this does not hide

- **Whoever runs the server** can see who is in each whisper group, and when someone
  whispers.
- **Others in a room the whisper is sent to** can see with a changed app that the track
  exists, and may be able to tell when it is used. Our app does not show it. They get
  neither the sound nor the list of listeners from it.
- **People in the call** may notice that the speaker's normal voice stops.
- **Listeners** can record a whisper or pass it on. A listener who also controls the media
  server could fake the speaker's whisper to the other listeners, as in a call.
- **Withheld removals.** As in a call, removing a listener relies on an honest Null9
  server. Until then they stay on the list that the speaker sees.

## How it is tested

Each of these is an automated test with real media, and
[#13](https://github.com/Sinoffate/null9/issues/13)'s changed servers are used for the
first four:

1. Someone in the call who is not a listener gets every packet of a whisper from a changed
   media server. They can't decrypt any of it with any key they hold.
2. The same for someone in the target channel who joined after the whisper ended, and for
   a listener who was removed before it started.
3. A changed server proposes a device the speaker did not choose. The speaker's app refuses.
4. A changed server swaps the labels of the normal and whisper tracks. Neither is played as
   the other.
5. The key is pressed and let go quickly, many times, also while reconnecting and during a
   change of listeners. The rest of the call never gets a whispered sound.
6. A muted or timed out person can't whisper in any channel, also with a changed app and a
   token from before.
7. A whisper to a person in a channel that the speaker can't see gives the same answer as
   for someone offline.
8. The extra delay of the first sound is measured against the goal.

## Still to settle when it is built

- The exact messages, to be added to the page on call key messages.
- Whether the media server handles a second connection for each target channel well, and how
  many are reasonable. `network-engineer` measures this before the limits above are final.
- Whispering back to whoever just whispered. It would use a group of the listener's own.
