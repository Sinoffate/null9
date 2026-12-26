# Gaming voice screens

**Status:** Proposals for release 0.4.0
([#217](https://github.com/Sinoffate/null9/issues/217)). The project owner has not seen
them yet, and nothing here is built.

This says what each screen shows and what it needs. The rules from
[main screens](main-screens.md) hold here too. How whispers stay private is decided in
[whisper keys](../whisper-keys.md), and nothing on this page changes that.

## Rules for these screens

- **The four call buttons keep their place.** Everything new sits behind one "More"
  button in the call panel: priority speaker, soundboard, who hears your whispers, and
  recording. An action that this person or computer cannot use is left out. New lines and
  cards push the panel upwards, so the buttons never move.
- **A whisper never looks like normal voice.** Normal voice has a solid ring and moving
  bars. A whisper has a dashed ring, a dashed speech bubble and the word "whispering".
- **Every sign has words.** Ring, icon and color only support them.
- **What starts and stops is spoken.** Whispers, recording, being moved and "nobody hears
  you" are announced to a screen reader once, with the person's name. Talking is not.
- **Nothing takes the keyboard from a game.** Cards and warnings appear without bringing
  Null9 to the front or moving the keyboard focus. The only message that opens in the
  middle of the window is the away warning, and it too stays behind a game.
- **Keys are set in one place.** Whispers, sounds, "Priority speaker" and "Soundboard" are
  rows on the Hotkeys page, with its rules for clashes and its limits on Wayland. The
  button beside a whisper or a sound opens the same choice.

## Whispers

### Choosing who

![The whisper settings, with saved whispers and who may whisper to you](desktop-whisper-settings.png)

![Editing a whisper: its name, its key, and the people and channels it reaches](desktop-whisper-choose.png)

| Shows | Needs |
| --- | --- |
| Saved whispers, each with a name, a key and targets | Kept on the device |
| People and the voice channel they are in | The channels this person may see, and who is in them |
| "Not available" | One answer from the server for everyone who cannot be reached |
| "Let people whisper to you" and blocked people | The server keeps both and stops proposing this person's devices |

- "Not available" never says why. Someone offline, in a hidden channel, without
  permission, on Android, or who turned whispers off all look the same.
- Someone not available can still be picked, and is added once they can be reached.
- With more than about ten people, a search box appears above the list.
- When a limit from whisper keys is reached, the rest of the list says so, such as "You
  can whisper to 4 other channels at most", and nothing already picked is dropped.

### Before and while the key is held

![The devices that would hear each whisper, before the key is pressed](desktop-whisper-who-hears.png)

![Whispering with the key held: who hears it, who stopped hearing it, and a new device waiting](desktop-whispering.png)

| Shows | Needs |
| --- | --- |
| "2 whispers ready", "Getting ready" or "Not ready" in the call panel | Whether each group, connection, track and encryption is ready |
| Every device that hears it, sorted by channel | The whisper groups' own member lists |
| "Code compared", "Verified" or "Not verified" for each device | The call code ticks, and the devices remembered from [#214](https://github.com/Sinoffate/null9/issues/214) |
| "Hears you" beside a person | At least one of their devices in the group |
| Who stopped hearing it | A removal or a failed connection, as soon as the app knows |

- The two views use the same list. A device appears only once it is in the group.
- The card counts devices, not people. With more than five it shows the first five and
  "and 7 more", which opens the full list. Unverified devices always come first.
- While removing someone, the card says "Whisper paused, nobody hears you" until the new
  key is in use.
- If the whisper isn't ready, pressing the key shows "Raid leads isn't ready. Nobody hears
  you", and nothing is sent.

### A device that is not verified

![The question before an unverified device may hear a whisper](desktop-whisper-check.png)

![Comparing the whisper code after adding a device](desktop-whisper-code.png)

- The question comes once for each device. Several at once are listed, and each is chosen
  by itself. There is no "add all".
- A code can only be compared after the device is added, because it is not in the group
  before that. So the first screen says how to check without adding it.
- After "Add it", the code opens by itself. "Codes match" ticks belong to the code on
  screen, as they do for the call code.
- "Leave it out" is remembered until the whisper is edited or "Check" is pressed.
- A device whose key does not match the one in the call gets no question. The app says "A
  device claims to be Vee's laptop, but it is not the one in your call. It was left out."

### When a whisper stops

![Nobody hears you: the whisper stopped while the key was held](desktop-whisper-stopped.png)

The card gives the reason and says that the microphone is closed. It says "Let go of F9 to
talk in Workshop again" only if the microphone was open before. If Null9 can no longer see
the key, it shows an "Open my microphone" button instead. The same words appear in the
overlay, and a short sound plays, because the person is looking at a game.

### Hearing one

![Mako is whispering to you, with who else hears it and the options](desktop-whisper-heard.png)

| Shows | Needs |
| --- | --- |
| "Whispering to you" and the name | Sound that was decrypted with a whisper key, never a label from the server |
| Who else hears it in this channel | The whisper group's member list |
| "Not verified" beside the name | The same check as for the speaker |
| Whisper volume, block, turn off | Volume on the device. The other two on the server |

- The card stays for 5 seconds after the whisper ends, so that there is time to use it.
- "Compare the whisper code" is there because both sides need it.
- The app does not show whether the whisper reaches other channels too.

## Priority speaker

![The More menu with priority speaker turned on, and Mako talking as one](desktop-priority-speaker.png)

![Android call while a priority speaker talks](android-priority-speaker.png)

![Settings for what you hear: priority speakers, soundboards and whispers](desktop-listening-settings.png)

| Shows | Needs |
| --- | --- |
| The switch, only for people who may use it | The new permission, for this channel |
| A star and "Priority" beside a name | Who has it turned on, sent by the server to everyone in the call |
| "Quieter" beside the others | Measured on the listener's own device, while the leader talks |
| How much quieter, or not at all | Kept on the device |

- The message at the top comes once, the first time someone meets a priority speaker.
- Two leaders talking at once are both at full volume.
- It turns itself off when the person leaves the call, so that nobody forgets it.
- A whisper is not made quieter by a priority speaker, and does not make others quieter.

## Overlay

![The overlay in the corner of a game](desktop-overlay.png)

![Overlay settings with a preview](desktop-overlay-settings.png)

| Shows | Needs |
| --- | --- |
| Own microphone: open, closed, muted or whispering | The microphone's real state in the app |
| Who talks, whispers or is muted | The same signs as in the call |
| Recording, "nobody hears you" and the away warning | The same states as in the app |
| Place, size and background | Kept on the device |
| Hidden from the person's own share | A window setting in Windows that keeps it out of captures |

- It shows people who talk first, then the rest, up to eight, then "and 4 more". Rows keep
  their order for a moment after someone stops, so the list does not jump.
- The background can't be made so clear that the text is hard to read. The lowest setting
  gives the text a dark outline.
- "Move it by hand" shows the overlay with a frame. It moves with the mouse or the arrow
  keys. Enter keeps the place and Esc puts it back.
- It starts turned off. "Hide it when I share my screen" starts turned on.
- Where it works is written from the trial in
  [#222](https://github.com/Sinoffate/null9/issues/222). The text in the picture is a guess.
- It uses the person's theme and can't be reached with a screen reader, because everything
  in it is announced by the app already.

## Soundboard

![The soundboard over the chat, with one sound playing](desktop-soundboard.png)

![The sounds on this device, and one that was refused](desktop-soundboard-settings.png)

| Shows | Needs |
| --- | --- |
| Sounds with name, length, volume and key | Files and settings on the device |
| "Playing a sound" beside a person | A separate track, marked by the sender's app |
| Volume for all soundboards | Kept on the device |
| Why a file was refused | Length, size and format, checked on the device |

- Pressing a playing sound again stops it. "Stop all sounds" stops the person's own.
- The play button on the settings page plays to that person alone.
- Without permission to speak, or while muted by a moderator, the sounds are disabled and
  the reason is above them. After muting themselves, people can still play sounds.
- Names of sounds are not sent to others.
- 15 seconds for each sound is a proposal.
- On Android, people hear soundboards and can turn them down, but can't play sounds.

## Temporary channels

![Making a temporary channel in the group Games](desktop-temporary-channel.png)

![The same on Android](android-temporary-channel.png)

| Shows | Needs |
| --- | --- |
| A plus beside a channel group | The permission to make channels there, temporary or not |
| "Temporary", with people and places | The kind, the limit and who is in it, live |
| How long it stays when empty | The server's fixed time. 5 minutes is a proposal |

- Someone who may also make lasting channels gets the usual window, with "Temporary voice"
  as a third choice.
- The maker's menu on the channel holds "Rename" and "How many people fit". A lower limit
  takes nobody out.
- When the channel is full, joining says "Match 2 is full" and offers nothing else.
- If making one is refused, the window stays open with the reason and what was typed.

## Away channel

![Server settings for the away channel and recording](desktop-server-calls.png)

![The warning before being moved](desktop-away-warning.png)

![Android after being moved to the away channel](android-away.png)

| Shows | Needs |
| --- | --- |
| Channel and time | Server settings, below the ones that exist today |
| Warning with 60 seconds to go | The person's own app only |
| Moved, and why | The app's own request to move, not a moderator's |
| "Go back to Workshop" | The channel before, if the person may still join it |

- The warning also plays a short sound and shows in the overlay. On Android it is a
  notification with "I'm here", unless Null9 is on screen.
- The person arrives muted. Going back leaves them muted too, as after any move.
- If the away channel is deleted, the setting turns off and its page says why.
- **To settle in [#225](https://github.com/Sinoffate/null9/issues/225):** someone who plays
  without talking uses neither Null9 nor their microphone, and would be moved out of their
  own match. Suggestion: where the system says how long the whole computer has been idle,
  count that too. It gives a length of time and not which keys were used, and it would
  stay on the device.

## Recording

![Before recording: what others see, and where the file goes](desktop-record-start.png)

![What everyone in the call sees while Mako records](desktop-recording-sign.png)

![Android after joining a call that is being recorded](android-recording.png)

| Shows | Needs |
| --- | --- |
| "Record this call", or why it isn't offered | The server's request not to record |
| Who records, in the call panel, beside the name and on the channel | A live state from the server, for everyone who may see the channel |
| The sign before being heard | The state must arrive with the answer to joining |
| Folder, size and free space | The device |

- The sign in the call panel can't be closed. The message at the top can.
- **Joining a recorded call:** the person arrives muted, and nothing they say is sent until
  they unmute.
- **When recording starts during a call,** nobody is muted. A sound plays first, and the
  recording begins after it.
- While recording, the person's own panel has the time and a "Stop" button. If the sign can
  no longer be sent, recording stops and the app says so.
- Several people can record at once. The sign then names them all.
- The sound can't be turned off. It plays for someone who is deafened too.
- On Android, people see and hear the sign, but can't record.
- **To settle in [#226](https://github.com/Sinoffate/null9/issues/226):** a recording that
  includes whispers has to be shown to whoever whispers, also from another channel, before
  they speak. If that can't be done, recording whispers from others should not be offered.

## New permissions

"Whisper", "Be a priority speaker" and "Make temporary voice channels" join the list on
the [permission screens](permission-screens.md), each with one line saying what it allows.
The first two are set for a channel, the third for a channel group.

## Questions for `security-engineer`

- People outside a call would see that it is being recorded. They need it before joining,
  and it says nothing about who talks.
- "Quieter" and "Hears you" are shown only on the device that works them out.
- Is one "not available" for every reason enough, given that Android is one of them?
