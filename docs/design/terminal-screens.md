# Screens for a shared terminal

**Status:** Proposals for [#741](https://github.com/Sinoffate/null9/issues/741). The project owner agreed to
[the feature](../plans/chat-and-hosting.md#share-a-terminal) on 2026-12-30 and has not seen the screens yet. What is sent, and what never is, is set
in [sharing a terminal](../shared-terminal.md), which counts over this page. What the screens added is listed under [beyond the
design](#beyond-the-design). The app's part is [#749](https://github.com/Sinoffate/null9/issues/749).

The rules from [main screens](main-screens.md) and [watching a share](watch-screens.md) hold here too. Names, commands and the password in the pictures are made up.

## Where to find it

The places follow [the map of the app](https://github.com/Sinoffate/null9/pull/675). There is no new button.

| What | Where |
| --- | --- |
| Sharing one | "Share" in the call panel, then "Terminal". On Windows and Linux |
| Watching one | The large part of the call's page, as a shared screen |
| The key for a pause | "Hotkeys" in the settings |

![Choosing a terminal in the window for sharing](desktop-terminal-share.png)

- **"Terminal" is there** for people who may share their screen, on a server that can pass it on. Without a choice, the window has no tabs and is as before.
- **A screen and a terminal** can be shared at the same time. A second terminal can't.

## Before anyone sees it

![The terminal before anyone sees it](desktop-terminal-before.png)

- **A window of its own,** with "Only you see this" and no colored edge.
- **It starts** with the person's usual shell, in their home folder.
- **It is a normal terminal with all their files,** and the window for sharing says so. Nothing in the app may sound as if it were shut off from them.

![The question before it goes live](desktop-terminal-ask.png)

- **The question comes each time** and can't be turned off. It says how many people are in the call, and whether guests are among them.
- **What stands on the screen** is sent too, and the question says so. The lines that scrolled away are not.

## While it is live

![The terminal while it is live](desktop-terminal-live.png)

- **A wide yellow edge** and "Live: 3 people watch". Yellow already means "others get this from you" in a call. The bar, the edge and the word are drawn by the app, outside the terminal.
- **"Everyone in the call can read all of this"** stands in the bar the whole time. In a narrow window it goes below "Live", and is never left out.
- **Streamer mode** holds back sounds and popups. The bar, the edge and the question before going live stay.
- **"Pause" and "Stop"** always stand in the same place, and work with one press.
- **A press on "3 people watch"** opens the list, where someone can be taken out.
- **The call panel** says "You show a terminal", with "Pause" beside it, so that it isn't forgotten behind other windows.

![The terminal while it is paused](desktop-terminal-paused.png)

- **The edge is gray and broken** during a pause, and the bar says what the others see. So the two differ by more than color.
- **The key** pauses, from any window. Pressing it again does nothing, because going on needs a look.

![Going on after a pause](desktop-terminal-go-on.png)

- **"Go on…"** shows what the others are about to see, still paused. "Show this" sends that. "Start with an empty screen" clears it first. "Stay paused" goes back.
- **If a program still prints,** the line at the bottom says "Something still prints here. What comes next is shown too."
- **Enter does nothing** here until one of the three buttons has the focus, because someone may be typing.

![The terminal of the person who shares, in all its states](desktop-terminal-states.png)

- **Stopping** leaves the terminal open, for its owner alone. Closing the window ends it.
- **Without a connection** nothing is saved up. The newest screen goes out once it is back, and never during a pause.

## Watching

![Watching a terminal in the call](desktop-terminal-watch.png)

- **The frame with the name** is always there, also in a window of its own and in full screen. So whatever a program draws, it can't look like a question from Null9.
- **"Everyone in the call can read this. You can only watch"** stands in it, also on a phone held sideways. Upright, where there is no room, it is only "You can only watch". Pressing keys does nothing, and there is no place for typing.
- **At first the whole width fits.** "Larger text" goes up to 40 points. Then the view follows the cursor, unless the person has scrolled.
- **Who watches** is seen by everyone in the call, as for a share.
- **The colors** come from the person who shares. Text that would be too faint on this background is made lighter.

![A terminal in full screen](desktop-terminal-full.png)

![A shared terminal for those who watch, in all its states](desktop-terminal-watch-states.png)

- **"Lines are missing here"** is drawn by the app as a line of its own. Copying leaves it out.
- **Scrolling back** stops the view. "Back to now" goes to the newest line.
- **After the end** the text is gone, also from the window of its own.

## On Android

![The whole terminal, larger, paused, and copying](android-terminal.png)

![A terminal sideways](android-terminal-sideways.png)

- **Android can watch,** and not share. "Terminal" isn't in its window for sharing.
- **Two fingers** change the size, as the two buttons do. One finger moves the view.
- **Sideways** it takes the whole width. The panel of the call is one long line with "Encrypted", each other sign, "More", mute, deafen and leave. Where there are more signs, it is two.
- **A long press** marks a word, and the handles change what is marked. The menu has only "Copy" and "Select all": no links, no search and no translation, which would pass
  the text to other apps.

## Keyboard and screen reader

- **In one's own terminal** every key goes to the shell, also Tab and Escape. **Ctrl+Shift+F6** leaves it, to "Pause" and "Stop". The bar's tooltip and the first line that a screen
  reader says name that key. Ctrl+Shift+C copies and Ctrl+Shift+V pastes.
- **For viewers** the terminal is a text to read, by line, word and character, with the arrow keys. Shift with them marks. Plus and minus change the size.
- **New lines are not read by themselves,** because a build prints hundreds. "Read the last line" is Ctrl+Shift+L, for both sides.
- **Said once:** "Live", "Paused", "Mako shares a terminal", and when it ends. The number of viewers is not, each time that it changes.
- **Large text and strong contrast** from the settings count here too.

## What it needs

| From | What |
| --- | --- |
| The terminal's program | Finished rows, the cursor, the size, and whether something still runs in it |
| The server | Who shares a terminal, who watches, and which apps in the call can't |
| | An end, with the reason, when the person may not share any more |
| The app | The bar, the edge, the frame, "Lines are missing here", and the answer to a pause |
| | Which step of [leaving out](../shared-terminal.md#what-is-sent) was needed for a large screen |

## In the other interfaces

A shared terminal opens as a shared screen does there, always with its frame. The sign beside the name comes from the shared list. The terminal
of the person who shares is a window of its own and looks the same everywhere. The command line gets `/terminal`, which opens one that only its owner sees.

## Beyond the design

1. **The question says who is in the call,** and names guests.
2. **The note after stopping** comes when something new was sent in the last 10 seconds. That is our reading of "in a hurry".
3. **The key only pauses.** It never goes on.
4. **"You show a terminal"** in the call panel, with "Pause".
5. **Whoever can't see it,** because of an older app, is named to the person who shares.
6. **Ctrl+Shift+F6** leaves the terminal, so that nobody is stuck in it with a keyboard.
7. **Text that is almost invisible** is made lighter for those who watch.
