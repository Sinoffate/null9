# Overlay trial

This tries whether an ordinary Windows window that stays on top is enough to show who is
talking over a game, for [#222](https://github.com/Sinoffate/null9/issues/222). Nothing
here is part of the app, and the people in the overlay are made up.

- `overlay-trial.exe` is the overlay. It never opens, reads or changes another program.
- `overlay-test.exe` plays the part of a game, starts the overlay over itself, presses
  real keys and looks at the screen.

## Results

Measured on 2026-12-26 with the fake game, on GitHub's Windows Server 2025 machine, which
has no graphics card, and on a person's own computer with an NVIDIA card and a screen of
3440 x 1440.

| How the game fills the screen | Overlay shows | Clicks and keys reach the game |
| --- | --- | --- |
| In a window | Yes | Yes |
| Borderless, as newer games do it | Yes | Yes |
| Borderless, as older games do it | Yes | Yes |
| Borderless or OpenGL, and the game goes on top late | On GitHub's machine, since a fix | Yes |
| Exclusive full screen, as Windows runs it by default | Yes, seen by a person | Not tried |
| Exclusive full screen, with "full-screen optimizations" off | Yes, seen by a person | Not tried |

In all but exclusive full screen:

- The overlay can be dragged, or moved with the arrow keys, while the game stays in front.
  Those clicks and arrow keys do not reach the game as ordinary input. Afterwards they do
  again. A game that reads the keyboard directly ("raw input") may still notice them.
- A screen capture can leave the overlay out and show the game in its place. Windows
  [says](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity)
  that this needs Windows 10 version 2004, and shows an empty box on older ones. It applies
  to every capture, so the person's own recordings leave the overlay out too.

In every mode, the game stayed in front, and no file was added to its process while the
overlay ran.

In exclusive full screen, a screen capture can miss an overlay that a person sees. Believe
the person.

## A game that goes on top late

The first real game, Noita, hid the overlay. Some games, such as those made with
[older versions of SDL](https://github.com/libsdl-org/SDL/blob/release-2.0.10/src/video/windows/SDL_windowswindow.c#L649),
put themselves on top of everything just after they come to the front. The overlay had
only raised itself at that moment, so it ended up under the game. It now looks several
times a second and goes back on top. That fixes the fake game. Whether it fixes Noita is
not known yet.

## Not known yet

- **Real games**, starting with Noita, and what anti-cheat tools make of the overlay.
- **Whether a person still sees the overlay** while it is left out of captures. The test
  only knows that Windows still counts it as shown.
- **What it costs.** With the NVIDIA card, no mode took longer for a frame. In two
  borderless modes a frame even took less time, about 0.07 ms instead of 0.20 ms. Windows
  may have stopped sending the game
  [straight to the screen](https://learn.microsoft.com/en-us/windows/win32/direct3ddxgi/for-best-performance--use-dxgi-flip-model),
  which can add delay or affect a variable refresh rate. That is a guess from the times.
- HDR, and more than one screen.

## Try it on a real computer

Get `overlay-trial` from the newest
[run of our own `main` branch](https://github.com/Sinoffate/null9/actions/workflows/overlay-trial.yml?query=branch%3Amain+event%3Apush)
(sign in to GitHub first) and unpack both files into one folder. Do not take it from any
other run: a run for a pull request can hold a program built from a stranger's code. The
files are not signed, so Windows may warn about them.

1. Run `overlay-test.exe` in a terminal and leave the mouse and keyboard alone for about
   2 minutes. Copy what it prints. Watch the last two parts, exclusive full screen, and
   note whether the dark box is in the top left corner in both.
2. Run `overlay-trial.exe`, then start a game. The window it opens says which keys turn
   the overlay off, move it, and hide it from captures.
3. In each full screen setting that the game has, note whether the overlay shows, whether
   clicks go through it, and the game's own frame rate with the overlay on and off.
4. Press Ctrl+Alt+F10 and check that you still see it.

Start with games without anti-cheat. The overlay does nothing to a game, but only a real
try shows what an anti-cheat tool makes of it.
