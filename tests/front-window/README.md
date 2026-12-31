# Front window trial

This tries whether an app on Linux can know which window is in front, for
[#718](https://github.com/Sinoffate/null9/issues/718).
[Passing the controller](../gamepad/README.md) may only work while the chosen game is surely in
front. Nothing here is part of the app.

- `front.py` says "yes" or "no" for one chosen window, with the reason.
- `trial.py` changes windows, opens menus, locks the screen and kills things, and checks what
  `front.py` says.
- `desktop.sh` runs that in a real GNOME or KDE without a monitor.

## Result

| Desktop | Games through X11, also Windows games | Games that speak Wayland themselves |
| --- | --- | --- |
| GNOME under Wayland | **Yes, with [one gap](#the-gap-on-gnome).** Paused until Steam is tried | **No** |
| KDE under Wayland | **Yes** | **Yes**, in a second way |
| GNOME on X11 | **Yes** | There are none |
| KDE on X11 | **Yes** | There are none |
| Any other desktop | **No.** We tried none, so the app has to pause there | **No** |

**A person has to allow nothing** and install nothing, in any of these.

**Most games go through X11,** also under Wayland, where the desktop runs an X server for them
(Xwayland). Windows games do so too: GE-Proton
[names Xwayland as its default](https://github.com/GloriousEggroll/proton-ge-custom#readme) and
uses Wayland only with `PROTON_ENABLE_WAYLAND=1`, and the
[guide of Valve's Proton 11](https://github.com/ValveSoftware/Proton/blob/proton_11.0/README.md)
has no such setting. If that default changes, GNOME's "yes" is worth much less.

X11 desktops are going away: Plasma 6.7 is
[the last with an X11 session](https://planet.kde.org/david-edmundson-2026-06-02-ex-11-prepping-for-plasmas-last-x11-supported-release/).
Xwayland stays.

## How the app can know

**Through X11, on all four.** The desktop writes the number of the window in front on the X server
(`_NET_ACTIVE_WINDOW`), and any program that uses X11 may read it. When a Wayland window is in
front, GNOME and KDE write the number of an empty window of their own. That alone is not enough,
because it stays the same on GNOME while the screen is locked. So `front.py` says "yes" only when
all of this is true:

1. The number is that of the chosen window, and the same program still owns it. The X server says
   which program that is, not the window.
2. The keyboard goes to that window, and on X11 no other program holds the keyboard.
3. The desktop says over D-Bus that the screen is not locked, and that its overview is closed, or
   on KDE that the desktop is not shown.
4. That answer is less than a second old.

**Through a small script in KDE.** KDE lets every program of the person load a script into its
window manager. Ours sends "yes" or "no" about one window, to our program alone, and no titles. It
sees Wayland games too. Take the first way where it works, because this one runs code in the window
manager.

## How sure it is

Tried on 2026-12-31 with GNOME 50.1 and KDE's KWin 6.6.7 in Ubuntu 26.04, and with GNOME 46.0 and KWin
5.27.11 on X11 in Ubuntu 24.04.

| What happens | GNOME, Wayland | KDE, Wayland | GNOME, X11 | KDE, X11 |
| --- | --- | --- | --- | --- |
| Another X11 window | no | no | no | no |
| A Wayland window | no | no | | |
| The game closes | no | no | no | no |
| The screen is locked | no | no | no | no |
| Overview of all windows | no | not tried | no | no |
| Desktop shown, or KDE's search (KRunner) | | no | | no |
| GNOME's command box, or its menu at the top | **still yes** | | no | |

A normal full screen X11 window and a full screen window of a small Windows program, run with Wine 10
and 9, gave the same answers. A Windows game that holds the mouse on X11 even stops GNOME
from opening its overview or locking the screen. Then the game is still in front, and "yes" is right.

**A game that opens a new window** is a new choice. The old window is gone, so the answer is "no"
until the person chooses again. Many games start with a launcher, so the app should ask for the
window once the game itself is there.

### How late it is

From the desktop's order to change windows until `front.py` has said it, 150 times each, in ms:

| | Middle | 99 of 100 | Worst |
| --- | --- | --- | --- |
| GNOME, Wayland, "no" | 2.0 | 7.1 | 7.5 |
| GNOME, Wayland, "yes" | 2.4 | 11.7 | 15.4 |
| KDE, Wayland, "no" | 1.9 | 7.6 | 8.2 |
| KDE, Wayland, "yes" | 1.5 | 5.2 | 5.4 |
| KDE's script, "no" | 1.0 | 2.0 | 2.2 |
| KDE's script, "yes" | 1.0 | 2.2 | 3.9 |
| GNOME, X11, "no" | 2.4 | 4.0 | 4.3 |
| GNOME, X11, "yes" | 5.8 | 11.3 | 12.6 |
| KDE, X11, "no" | 1.9 | 4.6 | 4.7 |
| KDE, X11, "yes" | 2.7 | 5.8 | 6.8 |

One "yes" of the 150 on KDE with X11 did not come within the 120 ms that the trial waits. No "no"
was missed. A computer under full load will be slower.

### When the source stops answering

A "yes" holds for one second, and `front.py` repeats it every quarter of a second. **Silence is a
"no".** Whoever reads it has to keep to that, as `Reader` in `trial.py` does.

| What stops | GNOME and KDE, both kinds |
| --- | --- |
| The X server hangs | no after 0.9 s |
| The desktop hangs | no after 0.9 s |
| `front.py` ends | no after 2 ms |
| The X server ends | no within 10 ms |
| The desktop ends | no within 0.15 s |
| Someone unloads KDE's script | no within 0.1 s |

If several things hang at once it can take up to 2 seconds, by the way it is built. While the
desktop hangs, no window changes either.

The library for X11 ends its program when the X server goes away. So this has to be a small
program of its own, not a part of the app.

## The gap on GNOME

Under Wayland, GNOME draws some things itself, over every window, and tells no program: its command box (Alt+F2)
and its menus. The keyboard goes there, but the game still counts as the window in front. We tried those
two. GNOME's questions for a password and its window switcher (Alt+Tab) are built the same way, so expect the same there.

- **What a friend could do then:** press buttons in the game, as before. GNOME itself has no use
  for gamepads, as far as its source shows.
- **What we don't know:** whether Steam would turn the gamepad into keys at that moment. It is
  the only other program we know of that does so.

**`security-engineer` [accepts "yes" on GNOME](https://github.com/Sinoffate/null9/pull/885) with this
gap,** because a gamepad can't type a password, run a command or press a button in those windows. That
holds for the feature only while:

1. **The friend's device stays a gamepad,** without a keyboard or a mouse. With one of those, this gap
   would let a friend type into a password question, and the app would have to pause on GNOME.
2. **The person who streams can stop it by hand at any time,** whatever `front.py` says.
3. **The app tells them about the gap:** it does not pause by itself while GNOME's command box, menu or
   password question is open over the game.

**Until Steam is tried, the app pauses on GNOME under Wayland.** Steam can make keys out of a gamepad, and a
key could reach a password question. So before the feature works there, someone has to try Steam with each of
these open over the game: the command box, the menu, a password question from the system, and `sudo` in
a terminal. If a key arrives in any of them, the app keeps pausing on GNOME.

Steam is not the only one. antimicrox, SC-Controller and others make keys out of a gamepad too, and we can't try them all. The
app has to say that any such program takes this protection away while the gap is open.

Closing the gap takes an
extension of our own for GNOME. The person would have to install it, and we would have to adapt it
to each new GNOME.

## Ways that are not suggested

| Way | Why not |
| --- | --- |
| GNOME's list of windows (`org.gnome.Shell.Introspect`) | Closed to normal programs. It answers "Access denied" |
| GNOME's "unsafe mode" | Opens the whole desktop to every program. The trial uses it to click for the person |
| An extension that tells every program which window is in front | Lets other programs watch the person |
| A list of windows through Wayland | GNOME and KDE offer none to a normal program |
| The tools for screen readers (AT-SPI) | Show the content of all windows, and games don't take part |
| GNOME's own word for "locked" (`Mode` of `org.gnome.Shell`) | Stays "user" while the screen is locked. `org.gnome.ScreenSaver` is right |

## For whoever builds it

- **Unknown is "no":** a desktop that is not GNOME or KDE, a question without an answer, or GNOME without
  its login screen program (GDM), where the screen can't be locked and the question fails.
- **It is no wall against bad programs.** Any program of the person that uses X11 can write a false
  number. Such a program can also already press keys in every X11 window.
- **Don't read X11 and D-Bus in turns.** An earlier version stopped reading X11 while D-Bus said
  "no", and never came back.

## Not known yet

- **Real games, Steam and Proton.** Wine stands in for Proton. Steam draws its overlay inside the game's window,
  so the answer probably stays "yes" while it is open.
- **Windows games that use Wayland.** Wine's Wayland part needs a mouse, and these desktops have none.
- **KDE's overview under Wayland,** which needs a graphics card. The same question to KDE gave the
  right answer on X11. KDE's window switcher (Alt+Tab) is not tried either.
- **Real screens,** several of them, and gamescope.
- **GNOME 51 and Plasma 6.7,** which are newer than what Ubuntu 26.04 has.

## Run it

You need Docker, and a system with cgroup v2, as every current one has. The container gets all rights on the
computer, because a whole system starts in it.

```sh
./desktop.sh gnome                 # Or kde, gnome-x11, kde-x11.
./desktop.sh kde linux delay       # Only these checks.
./desktop.sh gnome server-dies     # These two end the desktop, so each needs its own run.
./desktop.sh gnome desktop-dies
```

On your own computer, this only looks and changes nothing:

```sh
python3 front.py --list
python3 front.py 0x600004          # The number of a window from the list.
```
