# Overlay trial

This tries whether an ordinary Windows window that stays on top is enough to show who is
talking over a game, for [#222](https://github.com/Sinoffate/null9/issues/222). Nothing
here is part of the app, and the people in the overlay are made up.

- `overlay-trial.exe` is the overlay. It never opens, reads or changes another program.
- `overlay-test.exe` plays the part of a game, starts the overlay over itself, presses
  real keys and looks at the screen.

## Results

Measured on 2026-12-26 on GitHub's Windows Server 2025 machine, which has a screen but no
graphics card. The game was the fake one.

| How the game fills the screen | Overlay shows | Clicks and keys reach the game |
| --- | --- | --- |
| In a window | Yes | Yes |
| Borderless, as newer games do it | Yes | Yes |
| Borderless, and the game stays on top too | Yes | Yes |
| Borderless, as older games do it | Yes | Yes |
| Exclusive full screen, as Windows runs it by default | Not in a screen capture | Not tried |
| Exclusive full screen, with "full-screen optimizations" off | In a screen capture, but see below | Not tried |

In the first four:

- The overlay can be dragged, or moved with the arrow keys, while the game stays in front.
  Those clicks and arrow keys do not reach the game as ordinary input. Afterwards they do
  again. A game that reads the keyboard directly ("raw input") may still notice them.
- A screen capture can leave the overlay out and show the game in its place. Windows
  [says](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity)
  that this needs Windows 10 version 2004, and shows an empty box on older ones. It applies
  to every capture, so the person's own recordings leave the overlay out too.

In all six, the game stayed in front, and no file was added to its process while the
overlay ran.

Windows tells any program that asks when a game has the screen to itself, without looking
at the game. The app can use that to say that the overlay may not show.

## Not known yet

- **Exclusive full screen.** A capture there need not match what the screen shows, so a
  person has to look. Do not promise that it works.
- **Whether a person still sees the overlay** while it is left out of captures. The test
  only knows that Windows still counts it as shown.
- **What it costs in frames.** Without a graphics card, two runs disagreed by more than
  the overlay's own effect. Windows can show a full screen game
  [without a detour](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/for-best-performance--use-dxgi-flip-model)
  until something lies on top of it, so a cost is possible on some graphics cards.
- Real games, anti-cheat tools, HDR, and more than one screen.

## Try it on a real computer

Get `overlay-trial` from the newest
[Overlay trial run](https://github.com/Sinoffate/null9/actions/workflows/overlay-trial.yml)
(sign in to GitHub first) and unpack both files into one folder. They are not signed, so
Windows may warn about them.

1. Run `overlay-test.exe` in a terminal and leave the mouse and keyboard alone for about
   2 minutes. Copy what it prints. Watch the last two parts, exclusive full screen, and
   note whether the dark box is in the top left corner.
2. Run `overlay-trial.exe`, then start a game. The window it opens says which keys turn
   the overlay off, move it, and hide it from captures.
3. In each full screen setting that the game has, note whether the overlay shows, whether
   clicks go through it, and the game's own frame rate with the overlay on and off.
4. Press Ctrl+Alt+F10 and check that you still see it.

Start with games without anti-cheat. The overlay does nothing to a game, but only a real
try shows what an anti-cheat tool makes of it.
