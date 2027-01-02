# Wayland mouse trial

This tries whether a desktop under Wayland tells where the mouse is in a shared picture, for
[#651](https://github.com/Sinoffate/null9/issues/651). [Zooming in for
everyone](../../docs/plans/more-calls-and-streams.md#zoom-in-for-everyone) needs that. Nothing
here is part of the app.

## Result

**GNOME and KDE tell where the mouse is, and desktops built on wlroots don't.** The place comes with
the picture or before it, so it is never late. The person is asked nothing more than today.
So the zoom can be built for GNOME and KDE, for whole screens and for windows.

| Desktop | Whole screen | Window | How we know |
| --- | --- | --- | --- |
| GNOME 50.1 (Ubuntu 26.04) | Yes | Yes | Measured |
| GNOME 46.0 (Ubuntu 24.04) | Yes | Yes | Measured |
| KDE Plasma 6.6.7 (Ubuntu 26.04) | Yes | Yes | Measured |
| KDE Plasma 5.27.11 (Ubuntu 24.04) | Yes, but we saw the place only | Yes | Measured. Without a real screen, it sends no picture of a whole one |
| sway 1.11 and 1.9 (wlroots) | No | Can't be shared at all | It says so when asked |
| Hyprland | No | No | [Its source](https://github.com/hyprwm/xdg-desktop-portal-hyprland), 2026-12-15 |
| COSMIC | Yes | Yes | [Its source](https://github.com/pop-os/xdg-desktop-portal-cosmic) says that it offers it |
| niri | Yes | Yes | Its source says that it offers it, with PipeWire 1.4.8 or newer |

## How late the place arrives

From the moment the mouse moves until the app has it, in milliseconds: the middle of 100
moves, and in brackets what 95 of 100 stay under. No move was lost.

| | The place, beside the picture | A mouse that the desktop draws | A square that a window draws at the mouse |
| --- | --- | --- | --- |
| GNOME 50, screen | 25 (41) | 28 (44) | 44 (61) |
| GNOME 50, window | 17 (35) | 14 (34) | 23 (38) |
| GNOME 46, screen | 20 (30) | 19 (29) | 33 (49) |
| GNOME 46, window | 15 (24) | 15 (24) | 20 (29) |
| Plasma 6.6, screen | 28 (43) | 28 (42) | 41 (56) |
| Plasma 6.6, window | 12 (23) | 13 (23) | 24 (35) |
| Plasma 5.27, window | 0.4 (4) | 12 (22) | 27 (38) |

- **The place is never late.** It comes in the same message as the picture, as early as a mouse
  that the desktop draws. Plasma 5.27 even sends it ahead of the
  picture. So a zoom that follows it adds no delay of its own.
- **A window follows its mouse later,** because it hears of the move first and then draws. That
  is the same on the real screen.
- **When nothing else moves, the place still comes.** Mostly it comes after 0.3 to 2 ms, in a
  message without a picture. For a screen in GNOME it comes after 14 to 17 ms, with one.
- **That mends something in GNOME.** In a share of a window where nothing else moves, a mouse that the desktop
  draws stands still: we never saw one of 100 moves, in both versions. That is how Null9 asks today.

## What the app has to do

**Ask for it, and check that it comes.** An app names one of three ways when it asks to share:
no mouse, the mouse drawn into the picture, or the mouse beside the
picture. So:

- **Look at `AvailableCursorModes` first.** A desktop may refuse a way that it doesn't offer. The media
  library then leaves the question out, and
  [the desktop's default is no mouse at all](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.ScreenCast.html).
  Without this way, ask for the drawn mouse as today, and the zoom key does nothing.
- **Believe the place only while its `id` isn't 0.** GNOME leaves the last place in the message
  when the mouse has left, and KDE an old one. While `id` is 0, draw no mouse. niri says that it offers this way, but
  [draws the mouse into the picture](https://github.com/YaLTeR/niri/blob/main/src/screencasting/pw_utils.rs)
  if PipeWire is older than 1.4.8, and then no place ever comes. We read that and didn't try it.

**The person is asked nothing new.** It is the same window of the desktop with the same choices,
and the trial answers it with the same clicks. The desktop decides about the mouse when the share starts, so
the app has to ask for it at every start, not only when the zoom key is pressed.

**Draw the mouse ourselves,** because the desktop then leaves it out of the picture:

1. Keep the picture of the mouse. It comes once, and again only when it changes, as `RGBA` with
   the colors already multiplied by how see-through they are. Its tip (`hotspot`) comes with it.
   In the messages between, GNOME gives a tip of 0, 0, which means nothing.
2. For each picture, put it at the place minus the tip: `new = mouse + picture * (255 - alpha) / 255`.
3. Do so also when only the mouse moved. Then a message comes without a picture, marked with
   `SPA_CHUNK_FLAG_CORRUPTED`, and the last picture without a mouse has to be drawn on again.
4. Notice when the mouse is hidden. Each desktop says so in its own way: GNOME 46 and Plasma 5.27
   send a mouse without a size, GNOME 50 one of the usual size with nothing to see in it, and
   Plasma 6.6 sets the `id` to 0.

Drawn that way, the picture is the same as the desktop's own, to within 1 of 255 in each color. We
compared both in GNOME and KDE.

**The media library has most of this,** in `DesktopAndCursorComposer`, and its
`SharedScreenCastStream` can be asked for the place. But we read three things in
[its source](https://github.com/webrtc-sdk/webrtc/blob/m150_release/modules/desktop_capture/linux/wayland/shared_screencast_stream.cc)
that the builder has to look at. The share part has since been built with all three solved, as
[its README](../../app/share_part/README.md#the-zoom) says:

- It takes the mouse's `RGBA` as `BGRA`, so a colored mouse would have red and blue swapped.
- It passes over a picture of the mouse without a size, so a mouse that is hidden that way, as
  in GNOME 46, would stay in the share.
- LiveKit's kit gives us none of it yet. That takes a change in our patch for `webrtc-sys`.

## What that means for the zoom

- **The place is in dots of the picture,** also on a screen set to 200%. The zoom can use it as it is.
- **In a window, it counts from the window's corner.** Outside of the window, and by the source of GNOME and KDE also
  where another window covers it, there is no place. The zoom should then stay where it last was.
- **A game that takes the mouse for itself,** as in first person, leaves the place where it was.
  The zoom can't follow there. Such games hide the mouse too, so the app can notice, and zoom into the
  middle instead. That is our proposal, not tried with a real game.
- **Shaking the mouse in Plasma 6 hides it for a moment.** KDE then draws a large mouse so that the
  person finds theirs, and the share has no mouse and no place. Our test moved it about so much that
  this happened. The zoom should stay where it was then too.
- **On a screen set to 200%,** GNOME sends a mouse of twice the size, but a window whose app doesn't
  know about the 200% in its own smaller size. The mouse is then too large for that window, and has to be
  made smaller.

## Not tried

- **A real graphics card and a real screen.** The desktops ran without a screen and drew with the
  processor. There, pictures come through ordinary memory. With a card they come as `DmaBuf`,
  and the mouse the same way as here.
- **Real games,** screens at 125% or 150%, two screens, HDR, and a mouse in color.
- **Hyprland, COSMIC and niri.** They wouldn't start here or aren't in Ubuntu, so the table says what their source says.
- **The app itself.** This trial asks the desktop and reads PipeWire in the same way as the media library, but
  without it. We ran the finished share part in the same containers by hand, on GNOME 46, GNOME 50 and Plasma 5.27.
  Viewers would see the enlarged part in less than 0.2 seconds, and a hidden mouse was not in the picture.

## Run it

It needs Docker, about 3 GB, and five minutes for each desktop:

```sh
docker build --build-arg UBUNTU=26.04 --tag trial .
./in_container.sh gnome
./in_container.sh kde
./in_container.sh sway
```

KDE Plasma 6 shares only with a graphics device. Where there is none, `sudo modprobe vgem` makes one
up. For Plasma 5, in Ubuntu 24.04, use `./in_container.sh kde --kind window`.
On GitHub's machine, Plasma 5.27 sends no picture in the first share after its start, only the
place. We don't know why, and the numbers above are from a machine where it does.
`--moves 20` is quicker, and `--help` shows the rest. GitHub runs all of it after a
change here.

| File | What is in it |
| --- | --- |
| `trial.py` | Asks for a share like an app, answers the desktop's window, moves the mouse, and measures |
| `probe.c` | Reads the share from PipeWire, and says for each message where the mouse is |
| `window.c` | The window that is shared. It can draw a square at the mouse, hide it, or take it like a game |
| `kde_hand.c` | Moves the mouse in KDE. In GNOME, `trial.py` does it |
| `desktop.sh` | Starts a desktop without a screen, inside the container |
