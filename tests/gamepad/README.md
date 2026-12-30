# Gamepad trial

This tries whether a friend's gamepad can work in a game on another person's Linux computer, for
[#597](https://github.com/Sinoffate/null9/issues/597). Nothing here is part of the app, and
nothing is sent between two people: `trial.py` plays both the friend and the game.

- `gamepad-trial` is the small program without keys from the plan. It makes one gamepad and moves
  it as the messages say.
- `system/` lets systemd start it, with the one right it needs and no other.
- `trial.py` checks it, and measures the delay with SDL, the library that most Linux games use for
  gamepads.

## Result

**It works, and can be built, once `security-engineer` has answered the first point below.** Both
SDL 2 and SDL 3 see an ordinary gamepad, with every button in its place, and without any setup by
the game or the person.

**The delay is not measured yet.** It waits for a run on a machine that is not emulated.

**A gamepad is not always only a gamepad.** Linux gives nobody a keyboard or mouse from this
program, but other programs can make one out of any gamepad:

- **KDE** can. Since Plasma 6.6, its window manager
  [turns a gamepad into a mouse and keyboard](https://blogs.kde.org/2025/10/03/gsoc25-kwin-project-blog-post-week-5-6/)
  while no other program has the gamepad open. In the source of 6.6.4, the sticks move the mouse,
  the triggers click, and the buttons press Enter, Escape, Space, Ctrl, Alt, the arrows and the key
  that opens the start menu. It is off unless the person turns it on, but its makers
  [want it on for everyone](https://invent.kde.org/plasma/kwin/-/merge_requests/9424) once a
  fault is fixed.
- **Steam** can, with its
  [desktop layout](https://partner.steamgames.com/doc/features/steam_controller/getting_started_for_players),
  while no game is in front.

So when the game closes, or the person who streams switches to another window, the friend might
control the desktop. We read this in their source and documents, and have not tried it. The app
has to stop passing the gamepad on whenever the game is not in front, or tell the person to turn
both off. `security-engineer` decides what is enough.

## What it takes in

One message is the whole state of a gamepad, always 13 bytes. [`message.rs`](src/message.rs) has
the layout. A state says everything, so a lost message does no harm once the next one arrives.

- **Anything wrong ends it:** another size, another version, a button that does not exist, up
  together with down, or a stick beyond its edge. It lets go of everything, and the gamepad goes
  away.
- **At most 500 a second,** with 20 at once after a pause. The rest waits, and then the sender has
  to wait.
- **No news for 250 ms:** it lets go of everything, and the gamepad stays. So the app has to repeat
  the state while nothing changes, about every 50 ms.
- **Only what a gamepad can do:** the buttons and axes are fixed in the program, and so is the
  name. A message can't change them.
- **No middle button** (the Xbox or PS button), because Steam opens its own windows with it.
- **Nothing left to misuse:** after making the gamepad, the program may only read, write and wait.
  If it were taken over and tried to make a keyboard, the kernel would end it.

## Which rights it needs

A gamepad is made through `/dev/uinput`, which belongs to root on Ubuntu and Arch. **A udev rule
can't limit it to gamepads, or to one program.** A rule can only name who may open it, and whoever
opens it can make a keyboard as well.

So there is no rule here. systemd opens the file as root and hands it to our program, which runs as
a user that exists only for that moment, without network, files or other devices. Nobody else gets
any right. The person's own programs reach it only through `/run/null9-gamepad-trial.sock`, which
only that person may open, and which takes one connection at a time.

| System | systemd | Works |
| --- | --- | --- |
| Ubuntu 26.04 | 259 | Yes |
| Ubuntu 24.04 | 255 | Yes |
| Arch | Not looked up yet | Not tried yet |
| Ubuntu 22.04 | 249 | No, it needs 253 for `OpenFile=` |

Installing needs an administrator once. The app itself can't do it, so it has to come with a
command to run or a package.

**With a rule instead:** where `OpenFile=` is missing, a rule can give `/dev/uinput` to a group that
only the service is in. We tried this on Ubuntu 24.04. Never add a person to that group.

```text
KERNEL=="uinput", SUBSYSTEM=="misc", GROUP="null9-gamepad", MODE="0660", OPTIONS+="static_node=uinput"
```

The service then has `SupplementaryGroups=null9-gamepad`, `PrivateDevices=no` and
`PrivateUsers=no` in place of `OpenFile=`.

**Steam opens it to everything.** Its package `steam-devices` has a rule that gives `/dev/uinput` to
every program of the person at the computer. On such a computer, any program could already make a
keyboard before Null9 came. Our service neither needs that rule nor makes it worse.

## Which libinput

libinput is what desktops use for keyboards and mice. **1.31.2 is not enough.** It still has
[CVE-2026-50292](https://www.openwall.com/lists/oss-security/2026/06/08/2), with which a made-up
device can run commands as root. That is fixed in 1.30.4 and 1.31.3, and Ubuntu repaired its older
versions without changing their first number:

| System | Safe from |
| --- | --- |
| Ubuntu 26.04 | [1.31.1-1ubuntu1.2](https://ubuntu.com/security/notices/USN-8753-1) |
| Ubuntu 24.04 | [1.25.0-1ubuntu3.7](https://ubuntu.com/security/notices/USN-8753-1) |
| Ubuntu 22.04 | [1.20.0-1ubuntu0.4](https://ubuntu.com/security/notices/USN-8602-1) |
| Arch | 1.31.3. What it has now is not looked up yet |

So the app can't just compare a number. **A package is the way to make sure:** ours can refuse
to install next to an older `libinput-bin` on Ubuntu, or `libinput` on Arch. Without a package, the
installing command asks the system's own tool:

```sh
# Ubuntu, here 24.04.
dpkg --compare-versions "$(dpkg-query -Wf '${Version}' libinput-bin)" ge 1.25.0-1ubuntu3.7
# Arch.
[ "$(vercmp "$(pacman -Q libinput | cut -d' ' -f2)" 1.31.3)" -ge 0 ]
```

The hole needs a device whose "physical place" (`phys`) holds a line break. Our program never sets
that, and no message can. So the check protects against other programs that may use `/dev/uinput`,
not against a friend. libinput also leaves our gamepad alone, because it is no keyboard or mouse.

## Button numbers

Every row was pressed on its own, and SDL showed that button and no other. The last column is
SDL's own number, the same in SDL 2 and 3. [Big screen
mode](https://github.com/Sinoffate/null9/pull/562) can use this table for reading a gamepad too.

| Bit | Button | Linux | SDL |
| --- | --- | --- | --- |
| 0 | A | `BTN_SOUTH`, 0x130 | `a`, 0 |
| 1 | B | `BTN_EAST`, 0x131 | `b`, 1 |
| 2 | X | `BTN_NORTH`, 0x133 | `x`, 2 |
| 3 | Y | `BTN_WEST`, 0x134 | `y`, 3 |
| 4 | Left shoulder | `BTN_TL`, 0x136 | `leftshoulder`, 9 |
| 5 | Right shoulder | `BTN_TR`, 0x137 | `rightshoulder`, 10 |
| 6 | Back | `BTN_SELECT`, 0x13a | `back`, 4 |
| 7 | Start | `BTN_START`, 0x13b | `start`, 6 |
| 8 | Left stick pressed | `BTN_THUMBL`, 0x13d | `leftstick`, 7 |
| 9 | Right stick pressed | `BTN_THUMBR`, 0x13e | `rightstick`, 8 |
| 10 | Up | `ABS_HAT0Y -1`, 0x11 | `dpup`, 11 |
| 11 | Down | `ABS_HAT0Y 1`, 0x11 | `dpdown`, 12 |
| 12 | Left | `ABS_HAT0X -1`, 0x10 | `dpleft`, 13 |
| 13 | Right | `ABS_HAT0X 1`, 0x10 | `dpright`, 14 |
| | Left stick across | `ABS_X`, 0x0 | `leftx`, 0 |
| | Left stick down | `ABS_Y`, 0x1 | `lefty`, 1 |
| | Right stick across | `ABS_RX`, 0x3 | `rightx`, 2 |
| | Right stick down | `ABS_RY`, 0x4 | `righty`, 3 |
| | Left trigger | `ABS_Z`, 0x2 | `lefttrigger`, 4 |
| | Right trigger | `ABS_RZ`, 0x5 | `righttrigger`, 5 |

- **X and Y:** SDL expects `BTN_NORTH` for X and `BTN_WEST` for Y, as Linux's own driver for Xbox
  gamepads sends them. By [Linux's rules](https://docs.kernel.org/6.18/input/gamepad.html), the
  names stand for places, and X would be `BTN_WEST`. Some gamepads follow those rules, so big screen
  mode should ask SDL or have a list of gamepads, and not read these two numbers itself.
- **Down is positive** on both sticks, which go from -32767 to 32767. Triggers go from 0 to 255 in
  Linux, and SDL makes 0 to 32767 of that.
- **The directions** are an axis here, as on an Xbox gamepad. On others they are four buttons,
  `BTN_DPAD_UP` (0x220) to `BTN_DPAD_RIGHT` (0x223).
- **The middle button** would be `BTN_MODE`, 0x13c, and SDL's `guide`, 5.

## Not known yet

- **Real games,** games for Windows through Proton, and what anti-cheat programs make of it. The
  gamepad says honestly that it is "Null9 passed controller". A game with its own short list of
  gamepads may not know it.
- **The whole way between two people.** The network and the stream come on top of the delay above.
- **A real desktop.** Tests ran without one. Its rules mark the gamepad as they should
  (`uaccess`), which gives it to the person at the computer.
- **Rumble.** The gamepad has none.

## Run it

You need Rust, Python 3, SDL, and an administrator:

```sh
cargo test
cargo build --release
sudo system/install.sh target/release/gamepad-trial "$USER"
python3 trial.py            # Or with --sdl 3.
python3 trial.py --play     # Moves the left stick in a circle, to look at it in a game.
sudo system/install.sh --remove
```

If it waits for "the right to read it", you are not sitting at the computer. Then use
`sudo -u "$USER" -g input python3 trial.py`.
