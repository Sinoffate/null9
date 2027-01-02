# Screens for the big screen and the control pad

**Status:** Proposals ([#623](https://github.com/Sinoffate/null9/issues/623)). The project owner
agreed to the plan in [pull request 561](https://github.com/Sinoffate/null9/pull/561), but has not
seen these screens yet. The big screen mode is built for Windows, Linux and Android TV
([#782](https://github.com/Sinoffate/null9/issues/782)), behind the switch for what comes after
0.5.0. [What is different](#as-built) from the drawings has a list. The control pad is not built.
Nothing was tried on a real Steam Deck or TV.
What the screens add to the plan is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) hold here too.

## Big screen mode

Null9 from the couch, with a gamepad or the remote of a TV. It is one of the
[other interfaces](main-screens.md#other-interfaces).

### Rules for the big screen

- **Four directions, "select" and "back" are enough for everything.** The other buttons only
  save steps.
- **One thing is selected, always.** It is filled with near white, has dark text and a second
  line around it. Nothing else in Null9 looks like that. Yellow stays the color of talking and of
  "on", so the two can't be mixed up.
- **The panel of the call stands at the right of every page and every question.** From a list or
  a question, "right" leads to it. It is never dimmed or covered. The one exception is a
  [stream that fills the screen](#watching), where any press brings the same buttons.
- **Nothing waits behind a mouse.** There are no tips on hover, no right click and no small icons
  without a word.
- **The bottom line says what the buttons do here,** with the signs of the device that was used
  last. A keyboard or a mouse works at any time.
- **Everything has a size in proportion to the screen.** The drawings are 1280 wide. The smallest text there is
  20 high, and most is 26. On a TV with 1080 lines that is 30 and 39. Android
  gives such a TV 960 by 540 logical pixels, so there it is 15 and 19.5. The person's text size
  counts on top.
- **Nothing that matters stands in the outer 5%,** because some TVs
  [cut it off](https://developer.android.com/design/ui/tv/guides/styles/layouts). Pictures of a
  stream still fill the whole screen.

### Buttons

| Gamepad | Remote | What it does |
| --- | --- | --- |
| Pad or left stick | Ring | Moves the selection. It stops at an edge and doesn't jump to the other side |
| A, the lower one | Middle | Select |
| B, the right one | Back | One step back. A question closes with its careful answer |
| X, the left one | | Mute or unmute, on every page |
| Y, the upper one | | Deafen, on every page |

- **The place of a button counts,** and the bottom line shows what is printed on it: a cross on a
  PlayStation pad, B on a Nintendo pad. For an unknown gamepad it shows a small picture of the four
  buttons with one filled.
- **A button counts only while Null9 is in front,** on every system. Under Linux an app may hear
  the gamepad all the time. Without this rule, a press in a game could open the microphone.
- **Holding a direction** moves on after half a second, 6 steps a second. Holding X, Y or
  "select" does nothing more than one press.
- **Someone who holds a key to talk** has "Hold to talk" in the place of "Mute". They hold X, or
  "select" on that button. Letting go, losing the gamepad or another program in front
  closes the microphone.
- **"Back" on the first page** opens the [page "More"](#more-and-the-way-out). On a TV it leads to the TV's own
  menu, as it does in other apps, and the call goes on.

### Channels

![The channels, with the people in the selected one](big-screen-channels.png)

- **"Live now"** has the streams that the person may watch. It is there only if there are any.
  "Select" watches one without joining voice.
- **Below are the voice channels,** in the order and the groups of the server. Text channels are
  not in the first version.
- **"Select" joins,** and then shows the call. For the channel of the call it only shows it.
- **The right side** shows who is in the selected channel, and what the microphone will do after
  joining. In a call the [panel of the call](#in-a-call) takes its place, and the names stand in the row.
- **A channel that the person may not join** can be selected and says why. It doesn't join.
- **After opening,** the channel that was used last is selected. The selection stays on its
  channel when others come or go.
- **Empty:** "No voice channels yet. Someone who may make channels can add one from a computer or a
  phone", with "Look again". **No connection:** "Can't reach nullHybrid. Null9 keeps
  trying", with the channels gone.

### In a call

![A call on a Steam Deck](big-screen-call.png)

- **Shared screens come first,** then the people, two in a row. More than fit are reached by going
  down, and "4 more below" says so.
- **Talking** shows as a ring and as bars. On the selected person the bars turn dark, and the word "Talking"
  stays below the name.
- **"Leave"** has no button of its own on the gamepad, so that nobody leaves by a slip. It
  is the lowest in the panel, and works at once.
- **The panel has the same signs as on other screens:** the encryption, whether others hear the
  person, a mute by a moderator, and who records. "Select" on the encryption opens
  [who is here](verify-screens.md#what-encrypted-means), as a list with large rows.

![The volume of a person](big-screen-person.png)

- **"Select" on a person** opens this. Left and right change the volume in steps of 5%, up to
  200%, and it can be heard at once. While the volume is selected, "right" doesn't lead to the
  panel. From the other rows it does.
- **On oneself** "select" does nothing, and the bottom line leaves it out.
- What a moderator may do is not in the first version.

### Watching

![A stream with its controls](big-screen-watch.png)

- **The picture fills the screen.** Any press shows the controls. That first press does nothing
  else, except X and Y, which work and show what they did.
- **After 5 seconds without a press** the controls go. With a screen reader they stay.
- **What stays,** at the top right: who talks, "Vee records" for as long as someone records, and the
  person's own microphone, open or crossed out. With the controls, the microphone has its words, "Others
  hear you". Any problem with the encryption brings its sign back and keeps it there.
- **Mute and deafen** are one press on a gamepad here too. With a remote, and for "Leave", the
  first press shows the controls.
- **"Back" hides the controls,** and pressed again it closes the stream. "Close" does it in one step. The call goes on.
- **"Say"** opens [ready answers](#on-a-tv) for the stream's chat. It is there only
  for people who may write in it. "Write…" opens the keyboard of Steam or of the TV, and is not there without
  one. The person can't change the ready answers yet.
- **Several streams:** left and right on the picture go to the next one, and its name shows for 3
  seconds. Only one is on the screen.
- **When the stream ends,** it says so, and leads back to the page before after 10 seconds.

### Questions and warnings

![Comparing codes with one person](big-screen-code.png)

- **A question stands over the left part of the page,** so that the panel of the call stays usable. Over a
  stream it stands above the controls.
- **The careful answer is selected first.** Here that is "Not now", and "back" does the same. After "Null9 took you out
  of the call" it is "Close", so that no slip opens the microphone in a new call.
  "Codes match" is off for the first second, as in [verify screens](verify-screens.md#comparing-a-code-with-one-person).
- **A question that appears by itself takes no press for the first second.** Otherwise someone who is
  moving through a list answers something they never read. After that it has the selection.

![Out of the call, another device, no gamepad, and reconnecting](big-screen-problems.png)

- **Every notice and warning of the app has this large form.** The words are those of the
  normal view. A test goes through all of them, and fails for one that can't be reached or
  closed with the four directions, "select" and "back".
- **A page without a large version** never opens by itself. A button that would need one says
  "This needs the normal view", with "Open it there" and "Not now".
- **The gamepad is gone:** the message comes at once, and says whether others hear the person. The microphone doesn't
  change, except for someone who holds a button to talk. The message goes when a gamepad is back.
- **Several at once** come one after the other, the most serious first, with "and 2 more".

### More, and the way out

![More](big-screen-more.png)

- **"Normal view"** is the first entry on every page. When a mouse moves or a finger touches the
  screen, the app also shows its usual button for it at the top.
- **"Start in big screen mode"** is off at first, and counts for this device only. It is also in the settings under
  Look, below the pictures of the interfaces.
- **When Null9 starts in Steam's gaming mode** and this was never set, it asks once: "Use the big screen mode
  here?" Whether the app can know this is for the trial.
- **Closing Null9** in a call says that it leaves the call. Nothing more is asked.

### On a TV

![A call with a remote, signing in, a stream without controls, and ready answers](big-screen-tv.png)

- **A TV has no normal view.** "More" has "Another server", "Sign out" and the version there.
- **It only listens at first.** The panel says "You only listen", there is no "Mute", and the app
  never asks for a microphone. Others see the person as muted.
- **Signing in needs a large page of its own,** because there is no other way in. One field is selected at a
  time, and "select" opens the TV's keyboard. The password is never shown. A
  second step comes as a page like it.
- **The TV's keyboard covers the lower half,** as an emulator showed. So the field that is being typed in moves to the top,
  with its name, and goes back afterwards.
- **"Down" follows the order of the page,** from the password to "Sign in", and doesn't go to
  whatever is nearest. That holds for every page and question.
- **The screen stays on** while a stream is watched, and not in a call alone.

### What it needs

| From | What |
| --- | --- |
| The app | The selection, the bottom line and the panel as shared parts, used by every page and question |
| | A list of all notices with their answers, so that the large form and its test can't miss one |
| | What `InterfaceHost` gives already: channels, people, volumes, streams, and the actions of the call |
| The trial | Which numbers the buttons of common gamepads have under Linux |
| | Whether 20 of 1280 can be read from the couch. If not, everything grows, and fewer rows fit |
| The server | Nothing |

- **A screen reader** reads the selected thing, its kind and its state, such as "Tess, talking,
  volume 120%". The bottom line is not read each time.
- **With reduced motion** lists jump instead of gliding.
- **Colors** come from the person's theme. The selection uses the theme's text and background color, swapped, so
  it has the same contrast as text.

### As built

The code is in `app/lib/big_screen/`. These points are not as drawn, or were open in the drawings:

- **Up and down change the volume of a stream,** because its button stands in a row with others.
  With several streams, a row above it names the one on the screen, and left and right change it there.
- **A message or question over a stream** brings back the panel of the call at the right, like everywhere
  else.
- **Windows of the app** keep their words, so comparing a code has "Cancel" where the drawing has
  "Not now". The code stands above the explanation, so that all twelve groups show without scrolling.
  Where there is nothing more to select, up and down scroll the text.
- **When someone goes live,** the card of the normal view is a message here, because a gamepad can't reach
  a card at the edge. "Watch" opens the stream on the big screen. It goes by itself after 15 seconds.
- **A message that can't be closed for good** in the normal view has "Close" here. It then waits
  as "1 message" above the channels, and comes back when it has something new to say.
- **"Write…" is not there on a computer.** The app can't tell whether Steam's keyboard would open.
- **Gamepads are read by a small part of Null9 itself,** through what Linux and Windows offer, and only
  while the big screen is chosen and Null9 is in front. If the system doesn't say whether it is in front,
  that counts as no. The packages for it listen all the time, for everyone.
- **On Windows, a PlayStation or Nintendo gamepad needs Steam,** which passes it on as an Xbox gamepad.
- **Pressing a gamepad counts as being there,** for the away channel and for the sign that someone is away.
  Windows and Linux don't count it.
- **Steam's gaming mode** is recognized by what Steam sets for the programs that it starts. Null9 then opens in
  the big screen mode once, with the question. This still needs a try on a real Steam Deck.

On a TV:

- **The normal view is still there,** under "More" and below "Sign in". Since the drawings, the normal view
  learned to work with a remote, and it has everything that the big screen leaves out. So a question like "This needs
  the normal view" has the same answers as on a computer, and "Back" leads from that page to the big screen again.
- **A TV starts in the big screen mode** without a question, unless "Start in big screen mode" is turned off.
- **"Back" on the first page** is called "TV menu" in the bottom line.
- **Signing in is for an account that exists.** An invite, a new server and a login service need the normal view.
  A security key or smart card doesn't work there, so the page asks for a recovery code.
- **The page says how to type** in place of where to end the TV's sign-in, because Null9 has no list of the devices
  that are signed in yet.
- **While a field is typed in,** only it and its name are on the page, at the top.
- **"Sign out"** always asks first, because signing in with a remote takes long.
- **The order of the page for "Down"** is built for signing in. Other pages are lists, where the next thing is also the
  nearest. In the app's own questions, "Down" scrolls and left and right choose the answer.
- **The microphone** is never asked for or opened while the big screen is chosen. Someone who chooses the normal view under
  "More" in a call stays muted, and can unmute there.

## The control pad

Large buttons on the phone for the Null9 on one's own computer.

### Rules for the control pad

- **The computer's name stands at the top,** on every page, because the phone can be in a call
  too.
- **A button shows what the computer said, never what was pressed.** Until the answer comes it shows a turning
  ring.
- **Nothing is kept for later.** A press that doesn't arrive within 3 seconds is gone, and the
  phone says so.
- **What opens something needs the computer's permission first.** Muting, deafening, covering and stopping
  always work. One switch on the computer allows unmuting, and another allows starting a stream and
  uncovering it. Both start off.
- **No other button is a way around these switches.** Undeafening normally makes a person heard again who
  was heard before. From a phone that may not unmute, they hear the others again and stay muted.
  The pad then says "Unmute at the computer".

### Turning it on, at the computer

![The settings of the computer](desktop-control-pad-settings.png)

- **"Control pad" in the settings,** under "Playing and streaming", lists the person's own phones and tablets. All start off.
- **Only a device whose code was compared** can be turned on. Others have "Compare codes", which is the same step as for
  [private messages](../direct-messages.md#your-own-devices). A device that was revoked is gone from here at
  once.
- **Without private messages set up,** the page says so and links there.

![A phone is connected](desktop-control-pad-connected.png)

- **While the pad is open on a phone,** the call panel says "Ann's phone is connected", in and out of
  a call. Other people don't see it.
- **A press on it** shows since when, the last press, and "Turn off for this phone", which works at
  once and without a question.
- **The usual sounds** for mute and unmute play on the computer. In streamer mode it says "A phone is
  connected".

### On the phone

![The pad, muted and covered, arranging, and starting a stream](android-control-pad.png)

- **It opens from the settings,** and from a card at the bottom, where the panel of a call would be. The card says "Desk PC is
  in Workshop", with "Control pad", while a computer that allows it is in a call. Once a call can
  [move between devices](https://github.com/Sinoffate/null9/pull/561), the same card has "Take the call" too.
- **While the phone is in a call of its own,** the card isn't there, and the pad opens from the settings.
- **The first line** has the channel and the encryption of the computer's call. A warning there shows here as
  "Look at your computer". The pad never shows codes and answers no questions.
- **Buttons are at least 84 high.** Yellow means on, together with another word and sign. A short buzz follows the computer's answer, not the press.
- **Sounds** are those of the computer's soundboard, with their own names. A press while one plays stops it,
  as on the computer.
- **"Leave"** works at once, as everywhere. It stands apart at the bottom.
- **Arranging:** hold and drag, or "Move up" and "Move down" in a screen reader's menu. Every button can be taken away and
  added again. The order is kept on the phone, for each computer.
- **Starting a stream** always asks, and says what will be seen. It uses the screen or window that was chosen on the
  computer last. If that is gone, or nothing was chosen yet, it says "Choose at the computer". Under Wayland it says
  "Now allow it at the computer".
- **"Start with the pause card"** is there once the [pause card](https://github.com/Sinoffate/null9/issues/632) is. So is "Cover stream".

![Choosing a computer, one that is gone, a press that got lost, and a phone in a call of its own](android-control-pad-states.png)

| State | What the pad shows |
| --- | --- |
| One computer | It opens at once, without the list |
| The computer doesn't answer for 5 seconds | "Desk PC doesn't answer", since when, and all buttons off. It comes back by itself |
| A press got lost | "That didn't arrive", with what is still so: "The stream is not covered". It is read out at once, and stays until the next press or a tap |
| It is not in a call | "Not in a call". Mute and deafen work, as on the computer. Sounds and "Leave" are off |
| Unmuting isn't allowed | "Unmute at the computer" once muted |
| Starting and uncovering aren't allowed | "Covered. Show it at the computer", and "Start at the computer" without a stream |
| Muted by a moderator | "Muted by a moderator", off |
| Turned off at the computer | "Turned off on Desk PC", and the list of computers |
| The phone is in a call too | Its own panel stays at the bottom and starts with "This phone is in Lounge" |
| The phone has no connection | "This phone is offline" |

![The pad on a phone that lies sideways](android-control-pad-sideways.png)

- **Sideways** it fits on a stand beside the keyboard. The screen stays on while the phone charges,
  and otherwise turns off as usual.
- **It is not there on the lock screen,** and nothing can be pressed from a pocket.
- **A screen reader** says "Mute on Desk PC", and then "Desk PC is muted" when the answer is there.

### What the pad needs

| From | What |
| --- | --- |
| The computer's app | Its state, sealed for the phone: the call, encryption, mute, deafen, stream, viewers, and the names of its sounds |
| | An answer to every press, so that the pad knows whether it worked. It is sealed like the commands, so that the server can neither read nor fake it |
| | The two switches, checked on the computer. The phone hiding a button is not enough |
| The server | It only passes sealed data on. It can see that two devices of one person talk, and when |

## Beyond the plan

These points came up while drawing. `planner` agreed on 2026-12-30, as far as the points are about scope.
`security-engineer` agreed to all of them on the same day, with
[conditions for building them](https://github.com/Sinoffate/null9/pull/660#issuecomment-8234216798).

1. **Unmuting from the phone is a switch of its own on the computer, and starts off.** The plan says that a microphone
   opens only when its person does something for it on that device. Turning this switch on is that.
   Undeafening from the phone leaves the person muted. An old "unmute" that arrives late does nothing.
2. **Starting a stream and uncovering it have such a switch too,** because nobody may be looking at that screen.
3. **The pad gets the computer's state.** So more goes over the sealed way than commands, such as the names of sounds.
4. **Gamepad buttons count only in front,** also under Linux, where the system doesn't see to it.
5. **Signing in on a TV** needs a large page, which the plan doesn't list. Without it a TV can't be used at all.
6. **Ready answers go to the chat of a stream,** because the first version has no other place to write.
7. **Streams stand in the list of channels,** so that someone can watch without joining voice.
8. **While a stream fills the screen,** the panel of the call is not there. A gamepad mutes and deafens with one
   press. Leaving takes a second one, and so does deafening with a remote. The person's microphone, who
   records and any problem with the encryption stay in sight.
