"""Tries front.py on the desktop that it runs in, which nobody else may be using.

    trial.py            every check but the two that end the desktop
    trial.py wine ...   only these checks

desktop.sh starts a desktop that is made for this.
"""

import os
import signal
import statistics
import subprocess
import sys
import threading
import time
from pathlib import Path

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

HERE = Path(__file__).parent
HOLDS = 1.0


class Reader:
    """Reads front.py the way the app would have to: silence is a no."""

    def __init__(self, *arguments):
        self.process = subprocess.Popen([sys.executable, HERE / "front.py", *arguments],
                                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                        text=True)
        self.lines, self.heard, self.answer = [], 0.0, "no starting"
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            stamp, answer = line.rstrip().split(" ", 1)
            if answer != self.answer:
                self.lines.append((float(stamp), answer))
            self.heard, self.answer = time.monotonic(), answer
        self.answer = "no the watcher ended"

    def now(self):
        if self.answer == "yes" and time.monotonic() - self.heard > HOLDS:
            return "no silence"
        return self.answer

    def wait(self, wanted, seconds=5):
        """Seconds until the answer is `wanted`, or None."""
        start = time.monotonic()
        while time.monotonic() - start < seconds:
            if self.now().split()[0] == wanted:
                return time.monotonic() - start
            time.sleep(0.002)
        return None

    def stop(self):
        self.process.kill()
        self.process.wait()


class Desktop:
    wayland = "WAYLAND_DISPLAY" in os.environ
    server = "Xwayland" if wayland else "Xvfb"

    def __init__(self):
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION)
        self.programs = []

    def call(self, name, path, interface, method, kind=None, values=()):
        answer = self.bus.call_sync(name, path, interface, method,
                                    GLib.Variant(kind, values) if kind else None, None,
                                    Gio.DBusCallFlags.NONE, 5000, None).unpack()
        return answer[0] if len(answer) == 1 else answer

    def start(self, *command, **environment):
        program = subprocess.Popen(command, env={**os.environ, **environment},
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                   start_new_session=True)
        self.programs.append(program)
        return program

    def window(self, title, way="x11", *more):
        self.start(sys.executable, str(HERE / "window.py"), title, *more, GDK_BACKEND=way)
        self.appears(title)

    def appears(self, title, seconds=60):
        end = time.monotonic() + seconds
        while title not in self.titles():
            if time.monotonic() > end:
                raise TimeoutError(f"no window {title}, only {self.titles()}")
            time.sleep(0.1)
        time.sleep(0.5)

    def close_all(self):
        for program in self.programs:
            try:
                os.killpg(program.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            program.wait()
        self.programs = []
        subprocess.run(["pkill", "-KILL", "-f", r"wineserver|\.exe|krunner"], check=False)
        time.sleep(0.5)

    def lock(self, locked):
        subprocess.run(["loginctl", "lock-session" if locked else "unlock-session", self.session()],
                       check=True)

    def session(self):
        lines = subprocess.run(["loginctl", "list-sessions", "--no-legend"], check=True,
                               capture_output=True, text=True).stdout.splitlines()
        return next(line.split()[0] for line in lines
                    if line.split()[1] == str(os.getuid()) and "manager" not in line)


class Gnome(Desktop):
    """GNOME Shell, started with --unsafe-mode, so that the trial can click for the person."""

    name, compositor = "gnome", "gnome-shell"

    def run(self, script):
        fine, answer = self.call("org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell", "Eval",
                                 "(s)", (script,))
        if not fine:
            raise RuntimeError(answer)
        return answer

    def titles(self):
        return self.run("global.get_window_actors().map(a => a.metaWindow.title).join('|')")

    def activate(self, title):
        """Brings a window to the front, and gives the time just before that."""
        return int(self.run(
            "let w = global.get_window_actors().map(a => a.metaWindow)"
            f".find(w => w.title.includes('{title}'));"
            "let t = Date.now(); w.activate(global.get_current_time()); t")) / 1000

    def locked(self):
        return "unlock-dialog" in self.run("Main.sessionMode.currentMode")

    covers = {
        "overview": ("Main.overview.show()", "Main.overview.hide()"),
        "run dialog": ("Main.openRunDialog()", "Main.runDialog.close()"),
        "menu at the top": ("Main.panel.statusArea.quickSettings.menu.open()",
                            "Main.panel.statusArea.quickSettings.menu.close()"),
    }
    # The shell draws these itself, and tells nobody. On X11 it has to hold the keyboard for them.
    unseen = {"run dialog", "menu at the top"} if Desktop.wayland else set()

    def cover(self, name, shown):
        self.run(self.covers[name][0 if shown else 1])
        time.sleep(0.5)
        return int(self.run("Main.modalCount")) > 0


class Kde(Desktop):
    name, compositor = "kde", "kwin_wayland" if Desktop.wayland else "kwin_x11"

    def __init__(self):
        super().__init__()
        self.told, self.count = None, 0
        node = Gio.DBusNodeInfo.new_for_xml(
            "<node><interface name='trial.Told'><method name='Told'>"
            "<arg type='s' direction='in'/></method></interface></node>")
        self.bus.register_object("/told", node.interfaces[0], self._told, None, None)

    def _told(self, *arguments):
        self.told = arguments[5].unpack()[0]
        arguments[6].return_value(None)

    def run(self, script):
        self.count += 1
        name, path = f"trial-{os.getpid()}-{self.count}", Path(f"/tmp/trial-{os.getpid()}.js")
        # Plasma 5 has other names for the same things.
        names = ("const six = !!workspace.windowList, now = six ? 'activeWindow' : 'activeClient';"
                 "const all = six ? workspace.windowList() : workspace.clientList();")
        path.write_text(f"callDBus('{self.bus.get_unique_name()}', '/told', 'trial.Told', 'Told',"
                        f" String((function() {{ {names} {script} }})()));")
        number = self.call("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "loadScript",
                           "(ss)", (str(path), name))
        self.told = None
        path = f"/Scripting/Script{number}" if self.wayland else f"/{number}"
        self.call("org.kde.KWin", path, "org.kde.kwin.Script", "run")
        while self.told is None:
            GLib.MainContext.default().iteration(True)
        self.call("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "unloadScript", "(s)",
                  (name,))
        return self.told

    def titles(self):
        return self.run("return all.map(w => w.caption).join('|');")

    def activate(self, title):
        return int(self.run(
            f"let w = all.find(w => w.caption.includes('{title}'));"
            "let t = Date.now(); workspace[now] = w; return t;")) / 1000

    def id(self, title):
        return self.run(f"return all.find(w => w.caption.includes('{title}'))"
                        ".internalId;")

    def locked(self):
        return not subprocess.run(["pgrep", "-f", "kscreenlocker_greet"], check=False,
                                  stdout=subprocess.DEVNULL).returncode

    covers = {"desktop shown": None, "overview": None, "krunner": None}
    unseen = set()

    def effects(self, which):
        return self.call("org.kde.KWin", "/Effects", "org.freedesktop.DBus.Properties", "Get",
                         "(ss)", ("org.kde.kwin.Effects", which))

    def cover(self, name, shown):
        if name == "desktop shown":
            self.call("org.kde.KWin", "/KWin", "org.kde.KWin", "showDesktop", "(b)", (shown,))
        elif name == "overview":
            if "overview" not in self.effects("loadedEffects"):
                return False
            self.call("org.kde.kglobalaccel", "/component/kwin",
                      "org.kde.kglobalaccel.Component", "invokeShortcut", "(s)", ("Overview",))
            time.sleep(1)
        elif shown:
            self.start("krunner", "--replace", QT_QUICK_BACKEND="software")
            time.sleep(2.5)
            self.call("org.kde.krunner", "/App", "org.kde.krunner.App", "display")
        else:
            self.call("org.kde.krunner", "/App", "org.kde.krunner.App", "toggleDisplay")
        return shown


failures = []


def check(name, reader, wanted, seconds=3):
    took = reader.wait(wanted, seconds)
    time.sleep(0.6)  # It has to stay that way.
    now = reader.now()
    fine = took is not None and now.split()[0] == wanted
    if not fine:
        failures.append(name)
    print(f"{'ok  ' if fine else 'FAIL'} {name}: {now}" +
          (f", after {took * 1000:.0f} ms" if fine else ""), flush=True)


def x11_id(title):
    lines = subprocess.run([sys.executable, HERE / "front.py", "--list"], check=True,
                           capture_output=True, text=True).stdout.splitlines()
    return next(line.split("\t")[0] for line in lines if title in line)


def changes(desktop, game, reader, label):
    """What every kind of game has to pass."""
    desktop.activate(game)
    check(f"{label} in front", reader, "yes")
    if desktop.wayland:
        desktop.window("Wayland window", "wayland")
        desktop.activate("Wayland window")
        check(f"{label}, a Wayland window in front", reader, "no")
        desktop.activate(game)
        check(f"{label} in front again", reader, "yes")
    desktop.window("Other X11 window")
    desktop.activate("Other X11 window")
    check(f"{label}, an X11 window in front", reader, "no")
    desktop.activate(game)
    check(f"{label} in front again", reader, "yes")
    for name in desktop.covers:
        opened = desktop.cover(name, True)
        if not opened:
            # On X11, a game that holds the mouse stops GNOME from opening it. KDE's overview
            # needs a graphics card under Wayland.
            print(f"INFO {label}, {name} did not open: {reader.now()}", flush=True)
        elif name in desktop.unseen:
            time.sleep(1.5)
            print(f"GAP  {label}, {name}: {reader.now()}", flush=True)
        else:
            check(f"{label}, {name}", reader, "no")
        if opened:
            desktop.cover(name, False)
        time.sleep(0.5)
        desktop.activate(game)
        check(f"{label}, {name} closed", reader, "yes")
    desktop.lock(True)
    time.sleep(1.5)
    if desktop.locked():
        check(f"{label}, locked", reader, "no")
    else:
        print(f"INFO {label}, the screen did not lock: {reader.now()}", flush=True)
    desktop.lock(False)
    time.sleep(1)
    desktop.activate(game)
    check(f"{label}, unlocked", reader, "yes", 5)


def linux_game(desktop):
    desktop.window("Game", "x11", "--full")
    reader = Reader(x11_id("Game"))
    changes(desktop, "Game", reader, "X11 game")
    desktop.programs[0].kill()
    check("X11 game closed", reader, "no")
    reader.stop()


def wine(desktop):
    desktop.start("wine", str(HERE / "game.exe"), WINEDEBUG="-all", WAYLAND_DISPLAY="")
    desktop.appears("Windows game", 120)
    reader = Reader(x11_id("Windows game"))
    changes(desktop, "Windows game", reader, "Windows game")
    reader.stop()


def kde_any(desktop):
    if desktop.name != "kde" or not desktop.wayland:
        return
    desktop.window("Game", "wayland", "--full")
    reader = Reader("--kde", desktop.id("Game"))
    changes(desktop, "Game", reader, "Wayland game")
    desktop.call("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "unloadScript", "(s)",
                 ("null9-front-window",))
    check("Wayland game, the script taken away", reader, "no")
    reader.stop()


def wayland_unseen(desktop):
    """A game that speaks Wayland itself is not among the windows of X11."""
    if not desktop.wayland:
        return
    desktop.window("Game", "wayland", "--full")
    lines = subprocess.run([sys.executable, HERE / "front.py", "--list"], check=True,
                           capture_output=True, text=True).stdout
    print(f"INFO a Wayland game is {'' if 'Game' in lines else 'not '}in the list of X11",
          flush=True)


def delay(desktop):
    """From the desktop's order to change windows until front.py has said so."""
    desktop.window("Game", "x11", "--full")
    desktop.window("Other window", "wayland" if desktop.wayland else "x11")
    ways = {"X11": Reader(x11_id("Game"))}
    if desktop.name == "kde" and desktop.wayland:
        ways["script"] = Reader("--kde", desktop.id("Game"))
    time.sleep(1.5)
    taken = {(way, answer): [] for way in ways for answer in ("yes", "no")}
    for _ in range(150):
        for title, answer in (("Game", "yes"), ("Other window", "no")):
            before = {way: len(reader.lines) for way, reader in ways.items()}
            start = desktop.activate(title)
            time.sleep(0.12)
            for way, reader in ways.items():
                late = [at - start for at, said in reader.lines[before[way]:]
                        if said.split()[0] == answer]
                taken[way, answer].append(late[0] * 1000 if late else None)
    for (way, answer), all_ in taken.items():
        found = sorted(value for value in all_ if value is not None)
        print(f"DELAY {way} {answer}: middle {statistics.median(found):.1f} ms, 99 of 100 "
              f"{found[int(len(found) * 0.99)]:.1f}, worst {found[-1]:.1f}, "
              f"missed {all_.count(None)} of {len(all_)}", flush=True)
    for reader in ways.values():
        reader.stop()


def hangs(desktop):
    """Everything that can go silent."""
    desktop.window("Game", "x11", "--full")
    window = x11_id("Game")
    for process in (desktop.server, desktop.compositor):
        reader = Reader(window)
        desktop.activate("Game")
        check(f"before {process} hangs", reader, "yes")
        subprocess.run(["pkill", "-STOP", "-x", process[:15]], check=True)
        check(f"{process} hangs", reader, "no")
        subprocess.run(["pkill", "-CONT", "-x", process[:15]], check=True)
        time.sleep(1)
        reader.stop()
    reader = Reader(window)
    check("before the watcher dies", reader, "yes")
    reader.process.kill()
    check("the watcher dies", reader, "no")


def dies(desktop, process):
    desktop.window("Game", "x11", "--full")
    reader = Reader(x11_id("Game"))
    desktop.activate("Game")
    check(f"before {process} dies", reader, "yes")
    subprocess.run(["pkill", "-KILL", "-x", process[:15]], check=True)
    check(f"{process} dies", reader, "no")
    reader.stop()


def server_dies(desktop):
    """GNOME and KDE may end with it, so nothing can come after this."""
    dies(desktop, desktop.server)


def desktop_dies(desktop):
    """Nothing can come after this either."""
    dies(desktop, desktop.compositor)


CHECKS = {"linux": linux_game, "wine": wine, "kde": kde_any, "wayland": wayland_unseen,
          "delay": delay, "hangs": hangs}
# Each of these needs a desktop of its own.
LAST = {"server-dies": server_dies, "desktop-dies": desktop_dies}


def main():
    owner = Gio.bus_get_sync(Gio.BusType.SESSION)
    names = owner.call_sync("org.freedesktop.DBus", "/", "org.freedesktop.DBus", "ListNames", None,
                            None, Gio.DBusCallFlags.NONE, 1000, None).unpack()[0]
    desktop = Kde() if "org.kde.KWin" in names else Gnome()
    if desktop.name == "gnome":
        desktop.run("Main.overview.hide()")
    for name in sys.argv[1:] or CHECKS:
        print(f"== {name}", flush=True)
        try:
            {**CHECKS, **LAST}[name](desktop)
        except Exception as error:  # The other checks still say something.
            failures.append(name)
            print(f"FAIL {name}: {error!r}", flush=True)
        if name not in LAST:
            desktop.close_all()
    print(f"{len(failures)} failed: {', '.join(failures)}" if failures else "All as expected.")
    sys.exit(bool(failures))


if __name__ == "__main__":
    main()
