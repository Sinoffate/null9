"""Says whether one chosen window is in front: "yes", or "no" with the reason.

    front.py WINDOW         for a window of X11, also inside Wayland, by its number
    front.py --kde WINDOW   for any window on KDE, by the id that KDE gives it
    front.py --list         the windows to choose from (X11)

A "yes" holds for one second and is repeated four times in that time. Whoever reads this has to
take silence, or the end of this program, as "no". See Reader in trial.py.
"""

import os
import sys
import tempfile
import time

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

REPEAT = 0.25
HOLDS = 1.0

# What KDE draws over everything while the window below stays the active one.
KDE_COVERS = {"overview", "windowview", "desktopgrid", "tileseditor", "cube"}


class No(Exception):
    """The window is not in front, or nobody can say. The text is the reason."""


class Desktop:
    """What the desktop itself says: is it alive, and does anything of its own cover the window?

    Every answer has the time when it was asked for. Old answers count for nothing.
    """

    def __init__(self, bus, changed):
        self.bus, self.changed = bus, changed
        self.asked, self.answers, self.waiting = {}, {}, {}
        self.questions = self._questions()
        self.owner = self._owner(self.questions[0][0])
        for name in {question[0] for question in self.questions}:
            bus.signal_subscribe(name, None, None, None, None, Gio.DBusSignalFlags.NONE,
                                 lambda *_: self.ask())
        self.ask()

    def _owner(self, name):
        try:
            return self.bus.call_sync(
                "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                "GetNameOwner", GLib.Variant("(s)", (name,)), None,
                Gio.DBusCallFlags.NONE, 1000, None).unpack()[0]
        except GLib.Error:
            return None

    def _questions(self):
        """Who is asked, for which property, and the test that the answer has to pass."""
        if self._owner("org.gnome.Shell"):
            shell = ("org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell")
            # Its property "Mode" stays "user" while the screen is locked, so that is no use.
            return [(*shell, "OverviewActive", lambda shown: shown is False, "overview"),
                    ("org.gnome.Shell.ScreenShield", "/org/gnome/ScreenSaver",
                     "org.gnome.ScreenSaver", None, lambda locked: locked is False, "locked")]
        if self._owner("org.kde.KWin"):
            return [("org.kde.KWin", "/KWin", "org.kde.KWin", "showingDesktop",
                     lambda shown: shown is False, "desktop shown"),
                    ("org.kde.KWin", "/Effects", "org.kde.kwin.Effects", "activeEffects",
                     lambda names: not KDE_COVERS & set(names), "overview"),
                    ("org.kde.screensaver", "/ScreenSaver", "org.freedesktop.ScreenSaver", None,
                     lambda locked: locked is False, "locked")]
        raise No("a desktop that does not say whether it is locked")

    def ask(self):
        for index, (name, path, interface, prop, _, _) in enumerate(self.questions):
            if self.waiting.get(index):
                continue
            self.waiting[index] = True
            if prop:
                call = ("org.freedesktop.DBus.Properties", "Get",
                        GLib.Variant("(ss)", (interface, prop)))
            else:
                call = (interface, "GetActive", None)
            self.bus.call(name, path, *call, None, Gio.DBusCallFlags.NO_AUTO_START, 1000, None,
                          self._answered, (index, time.monotonic()))
        return True

    def _answered(self, bus, result, about):
        index, asked = about
        self.waiting[index] = False
        try:
            self.answers[index] = bus.call_finish(result).unpack()[0]
            self.asked[index] = asked
        except GLib.Error:
            self.answers.pop(index, None)
        self.changed()

    def check(self):
        for index, (*_, right, reason) in enumerate(self.questions):
            if time.monotonic() - self.asked.get(index, 0) > HOLDS or index not in self.answers:
                raise No("the desktop does not answer")
            if not right(self.answers[index]):
                raise No(reason)


class X11Window:
    """A window of X11. In Wayland, the desktop tells Xwayland when another window is in front."""

    def __init__(self, window, changed):
        import xlib
        self.x, self.window = xlib.Display(), window
        self.pid = self.x.pid(window)
        self.x.select(self.x.root, xlib.PROPERTY_CHANGE)
        self.x.select(window, xlib.FOCUS_CHANGE | xlib.STRUCTURE_NOTIFY)
        self.grabbed = False
        self.xlib = xlib
        self.changed = changed
        GLib.unix_fd_add_full(GLib.PRIORITY_DEFAULT, self.x.fileno(), GLib.IOCondition.IN,
                              self._readable)

    def _readable(self, *_):
        self._read()
        self.changed()
        return True

    def _read(self):
        for event in self.x.events():
            if event.type in (self.xlib.FOCUS_IN, self.xlib.FOCUS_OUT):
                # 0: nobody holds the keyboard. 1: somebody takes it. 2: they let go of it.
                # 3: the focus moves while somebody holds it.
                taken = event.focus.mode == 1 and event.type == self.xlib.FOCUS_OUT
                self.grabbed = taken or event.focus.mode == 3

    def check(self):
        self._read()
        if self.pid is None or self.x.pid(self.window) != self.pid:
            raise No("the window is gone")
        # The manager of the windows names its own window here, and takes the name back or dies
        # with it. Without a manager, the name of the active window is an old one.
        manager = self.x.number(self.x.root, "_NET_SUPPORTING_WM_CHECK")
        if not manager or self.x.number(manager, "_NET_SUPPORTING_WM_CHECK") != manager:
            raise No("nobody manages the windows")
        if self.x.number(self.x.root, "_NET_ACTIVE_WINDOW") != self.window:
            raise No("another window")
        if not self.x.within(self.x.input_focus(), self.window):
            raise No("the keyboard is elsewhere")
        if self.grabbed:
            raise No("something holds the keyboard")


KDE_SCRIPT = """
function tell(window) {
    callDBus("%(bus)s", "/", "app.null9.Front", "Front",
             window ? window.internalId.toString() == "%(window)s" : false);
}
workspace.windowActivated.connect(tell);
tell(workspace.activeWindow);
"""


class KdeWindow:
    """Any window on KDE. A small script inside the window manager says yes or no, to us alone."""

    NAME = "null9-front-window"

    def __init__(self, window, bus, changed):
        self.front, self.bus, self.changed = False, bus, changed
        self.manager = bus.call_sync(
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetNameOwner", GLib.Variant("(s)", ("org.kde.KWin",)), None,
            Gio.DBusCallFlags.NONE, 1000, None).unpack()[0]
        node = Gio.DBusNodeInfo.new_for_xml(
            "<node><interface name='app.null9.Front'><method name='Front'>"
            "<arg type='b' direction='in'/></method></interface></node>")
        bus.register_object("/", node.interfaces[0], self._told, None, None)
        with tempfile.NamedTemporaryFile("w", suffix=".js") as file:
            file.write(KDE_SCRIPT % {"bus": bus.get_unique_name(), "window": window})
            file.flush()
            self._call("/Scripting", "Scripting", "unloadScript", "(s)", (self.NAME,))
            number = self._call("/Scripting", "Scripting", "loadScript", "(ss)",
                                (file.name, self.NAME))
            self._call(f"/Scripting/Script{number}", "Script", "run")
        self.loaded_at = time.monotonic()
        self.loaded = True

    def _call(self, path, interface, method, kind=None, values=()):
        answer = self.bus.call_sync(
            self.manager, path, f"org.kde.kwin.{interface}", method,
            GLib.Variant(kind, values) if kind else None, None, Gio.DBusCallFlags.NONE, 1000,
            None).unpack()
        return answer[0] if answer else None

    def _told(self, _bus, sender, _path, _interface, _method, values, invocation):
        # Any program can send us messages. Only the window manager is believed.
        if sender == self.manager:
            self.front = values.unpack()[0]
            self.changed()
        invocation.return_value(None)

    def check(self):
        # A script that somebody else unloads goes silent, which looks like "no change".
        if time.monotonic() - self.loaded_at > REPEAT:
            self.loaded_at = time.monotonic()
            self.loaded = self._call("/Scripting", "Scripting", "isScriptLoaded", "(s)",
                                     (self.NAME,))
        if not self.loaded:
            raise No("the script is gone")
        if not self.front:
            raise No("another window")


def list_windows():
    import xlib
    display = xlib.Display()
    for window in display.numbers(display.root, "_NET_CLIENT_LIST"):
        title = display.text(window, "_NET_WM_NAME") or display.text(window, "WM_NAME")
        print(f"{window:#x}\t{display.pid(window)}\t{title}")


def main():
    if sys.argv[1] == "--list":
        list_windows()
        return
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    bus.set_exit_on_close(True)
    said, parts = [None, 0.0], []

    def look():
        try:
            if len(parts) < 2:
                raise No("starting")
            for part in parts:
                part.check()
            answer = "yes"
        except No as reason:
            answer = f"no {reason}"
        except GLib.Error:
            answer = "no the desktop does not answer"
        now = time.monotonic()
        if answer != said[0] or now - said[1] >= REPEAT * 0.9:
            said[:] = [answer, now]
            print(f"{time.time():.4f} {answer}", flush=True)
        return True

    try:
        parts.append(Desktop(bus, look))
        if sys.argv[1] == "--kde":
            parts.append(KdeWindow(sys.argv[2], bus, look))
        else:
            parts.append(X11Window(int(sys.argv[1], 0), look))
    except No as reason:
        sys.exit(f"no {reason}")
    GLib.timeout_add(int(REPEAT * 1000), look)
    GLib.timeout_add(int(REPEAT * 1000), parts[0].ask)
    loop = GLib.MainLoop()
    # Whoever started us may be gone.
    GLib.timeout_add(1000, lambda: os.getppid() != 1 or loop.quit())
    loop.run()


if __name__ == "__main__":
    main()
