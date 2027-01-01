# Screens for type to talk

**Status:** Proposal for [#777](https://github.com/Sinoffate/null9/issues/777). The project owner has not seen
the drawings yet. What it does comes from the plan in [pull request
561](https://github.com/Sinoffate/null9/pull/561), which the project owner agreed to. What the drawings added is
listed under [beyond the plan](#beyond-the-plan).

Someone types a line, and a computer voice reads it to the others in the call. It is for the computer only for
now. On Android, people hear such lines and see who reads out, but can't type them.

The rules from [main screens](main-screens.md) and [gaming voice](gaming-voice-screens.md) hold here too.

## The box

![Typing what the app should say](desktop-type-to-talk.png)

- **Where:** "Type to talk" in the menu "More" of the call panel, above "Soundboard". It opens in the same place as the
  soundboard, and only one of the two is open. It never covers the call panel.
- **A hotkey** opens it with the cursor in the field, and brings Null9 to the front if another program is there. No key is set at first.
- **Enter** says the line, and so does "Say it". The field is empty again at once, for the next line. Escape closes the box, and
  what was typed is still there when it opens again in the same call. Shift and Enter make no new line, because a line has
  none.
- **The microphone stays as it is.** Someone who muted or deafened themselves can use the box.
- **"Voice"** has the voices on this computer that work without a network. The choice stays on the device, and is another one than the voice
  that reads messages to the person. With a single voice, as on Linux, the button isn't there.
- **The text** is forgotten once it was read, and when the person leaves the call. It isn't sent as text, saved or logged.

## Reading and waiting

![A line is read and two wait](desktop-type-to-talk-reading.png)

- **"Stop"** ends the line that is being read, and the next one starts. A cross takes out a line that waits.
- **At most five lines wait.** Then the field is closed until the next one starts.
- **A line and a sound from the soundboard** never play over each other. A line waits for the sound. A sound that is pressed during a
  line comes right after it, before the lines that wait. Pressing it again takes it back.
- **With the box closed** the reading goes on, and the call panel says so.
- **Leaving or being moved** ends it all. Nothing is read in another call than the one it was typed for.

## When it doesn't work

![The menu, too long, too many, after a sound, no voice, other letters, muted, not allowed, and a failure](desktop-type-to-talk-states.png)

| State | What the box says | What can be done |
| --- | --- | --- |
| Too long | "323 of 300" in coral. "Say it" is off | Shorten it. Nothing is cut off |
| Too many | "Wait until a line is done" | Take one out, or wait |
| No voice, on Windows | "This computer has no voice yet" | Open the page of Windows that adds one |
| Letters that the voice doesn't know | "This voice can't read that" | Write it in another way. The line is back in the field |
| Muted by a moderator | "A moderator muted you" | Wait. The lines are gone, but what is in the field stays |
| No permission to speak | "You may not speak in Workshop" | Nothing |
| It failed | "That was not read" | Try again. The line is back in the field, unless something else was typed there |

- **The entry in the menu is always there,** so that nobody looks for it. Only with a server or an app that doesn't know the
  feature is it missing.
- **Nothing starts by itself** once a moderator's mute ends or a voice was added.
- If a line goes back while something else is typed, it stands above the field with "Try again" instead.

## What others see

![In the channel list, in the call, on a tile, and in the call panel](desktop-type-to-talk-signs.png)

- **"Reads out"** stands beside the name while a line is heard, where "Playing a sound" stands for the soundboard. It comes before the hand,
  the break and the microphone. When it gets narrow, the words go and the sign stays.
- **No ring** is around the picture, because that means a voice from a microphone.
- **The words are not shown.** Whoever can't hear them asks for them in the chat.
- **The volume of the person** counts for these lines, and not the one for all soundboards, because a line stands for their voice.
  Otherwise, someone who turned soundboards off would never hear a person who can't speak, and neither would notice. Without the
  mark that it is a line, it is treated as a sound.
- **An older app** shows "Playing a sound" or nothing, and plays the line.

| From | What |
| --- | --- |
| The device | The voices that work without a network, and whether they can read a text |
| The call | A mark from the sender's app that this is a line and no sound. It never holds the text |
| The server | Whether this person may speak here |

## For screen readers

- The box says "Everyone in Workshop hears a computer voice" once, when it opens.
- "Reading", "2 lines wait" and each problem are said without taking the cursor away. The text of a line isn't repeated, because the
  person hears it.
- For others, "Ann reads out" is not announced. The voice would talk over it.

## Beyond the plan

`planner` has agreed to these points. `security-engineer` and the builder have not answered yet.

1. **Five lines at most** wait.
2. **A line waits for a sound,** and a sound for the line that is being read.
3. **The voice is chosen in the box,** apart from the one that reads messages.
4. **The hotkey brings Null9 to the front.** Without that, nobody could type while they play.
5. **A moderator's mute empties the waiting lines,** so that nothing old is read later.
6. **No ring** around someone who reads out.
7. **The volume of the person counts,** although the line comes on the track of the soundboard. `planner` asked for this.
