"""Updates a throwaway server with the helper of app-updates.sh, and checks what goes wrong too.

  python3 -I deploy/test_updates.py

Building the server takes most of the time. This only does that, and then this test, test_spare.py
and test_move.py take the package instead of building their own:

  python3 -I deploy/test_updates.py --pack /tmp/package.tar.gz
  NULL9_TEST_PACKAGE=/tmp/package.tar.gz python3 -I deploy/test_updates.py

It needs Docker 28, git, openssl, sudo or root, and the ports that test.sh needs, and refuses to
run where a server is set up. It signs its own versions with throwaway keys and serves them on this machine.
"""

import functools
import http.server
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

DEPLOY = Path(__file__).resolve().parent
ROOT = DEPLOY.parent
sys.path[:0] = [str(ROOT / "release"), str(DEPLOY)]

import sign  # noqa: E402
import test_spare  # noqa: E402

PROJECT = "null9-test"
UPDATER = "null9-updater-test"
IMAGE = f"{PROJECT}-server:latest"
GOOD = "0.3.0-test.7"
BAD = "0.3.0-test.8"
WORSE = "0.3.0-test.9"
TRIAL = f"{PROJECT}-try"
SITE = "http://127.0.0.1:18480/api/v1"
PASSWORD = "only for this test"
LEFT = ("secrets", "files", "nightly", "update", "games", "game-servers.conf", "backups", "spare", ".env", "settings.env",
        "compose.override.yaml")
KEYS = DEPLOY / "updater/test-keys"


def run(*command, quiet=True, **options):
    done = subprocess.run([str(part) for part in command], text=True, capture_output=quiet, **options)
    if done.returncode:
        sys.exit(f"FAIL: {' '.join(map(str, command))}\n{done.stdout or ''}{done.stderr or ''}")
    return (done.stdout or "").strip()


def compose(*command):
    return run("docker", "compose", *command, cwd=DEPLOY)


def database(*command):
    return compose("exec", "-T", "database", "psql", "-U", "null9", "-qAt", "-v", "ON_ERROR_STOP=1", *command)


def check(what, is_right, seen=""):
    if not is_right:
        sys.exit(f"FAIL: {what}. {seen}")
    print(f"ok: {what}", flush=True)


class Server:
    token = None

    def ask(self, method, path, body=None):
        request = urllib.request.Request(SITE + path, method=method, data=body and json.dumps(body).encode())
        request.add_header("Content-Type", "application/json")
        if self.token:
            request.add_header("Authorization", f"Bearer {self.token}")
        with urllib.request.urlopen(request, timeout=10) as answer:
            return json.loads(answer.read() or "null")

    def wait(self):
        for _ in range(60):
            try:
                return self.ask("GET", "/about")
            except (urllib.error.URLError, ConnectionError, TimeoutError):
                time.sleep(1)
        sys.exit("FAIL: the server does not answer")


class Versions:
    """Stands in for GitHub."""

    def __init__(self, folder):
        self.folder = folder
        (folder / "download").mkdir()
        self.show()
        handler = functools.partial(Quiet, directory=folder)
        self.web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=self.web.serve_forever, daemon=True).start()
        self.address = f"http://127.0.0.1:{self.web.server_port}"

    def show(self, *tags):
        releases = [{"tag_name": tag, "draft": False, "prerelease": "-" in tag} for tag in tags]
        (self.folder / "releases").write_text(json.dumps(releases))

    def add(self, tag, archive, key="test", signed_as=None):
        folder = self.folder / "download" / tag
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir()
        shutil.copy(archive, folder / "null9-server-linux-x64.tar.gz")
        entry = {
            "system": "server-linux-x64", "name": "null9-server-linux-x64.tar.gz",
            "size": archive.stat().st_size, "sha256": sign.digest(archive),
        }
        text = json.dumps({"format": 1, "version": signed_as or tag, "files": [entry]})
        (folder / sign.LIST).write_text(text)
        minisign(folder, "-S", "-H", "-s", f"/secret/{key}.key", "-m", sign.LIST, "-x", sign.SIGNATURE)
        return folder


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


def minisign(folder, *arguments):
    run("docker", "run", "--rm", "-v", f"{folder}:/work", "-v", f"{SECRET}:/secret", "-w", "/work",
        "--entrypoint", "minisign", UPDATER, *arguments)


def pack(work, name, image, change=None):
    """The archive of a version, made from the one that server_package.sh built."""
    folder = work / name
    shutil.copytree(work / "null9-server", folder / "null9-server")
    run("docker", "save", "-o", folder / "null9-server/image.tar", image)
    (folder / "null9-server/made").write_text(str(int(time.time()) + 60))
    if change:
        change(folder / "null9-server/deploy")
    archive = work / f"{name}.tar.gz"
    run("tar", "-C", folder, "-czf", archive, "null9-server")
    return archive


def build(tag, text):
    run("docker", "build", "-q", "-t", tag, "-", input=text)


def stand_in(tag, text, script):
    """A version that is a shell script. In the trial, `is_trial` is true."""
    folder = Path(tempfile.mkdtemp(dir=SECRET.parent))
    start = (
        "#!/bin/sh\n"
        'sql() { psql -h /run/postgresql -U null9 -d null9 -qAt -v ON_ERROR_STOP=1 -c "$1"; }\n'
        "is_trial() { ! grep -q 00000000 /proc/net/route; }\n"
    )
    (folder / "null9-server").write_text(start + script)
    (folder / "null9-server").chmod(0o755)
    (folder / "Dockerfile").write_text(f"{text}\nCOPY null9-server /null9-server\nENTRYPOINT [\"/null9-server\"]\n")
    run("docker", "build", "-q", "-t", tag, folder)


def trial_leftovers():
    return run("docker", "ps", "-aq", "--filter", f"name={TRIAL}") + run("docker", "volume", "ls", "-q", "--filter", f"name={TRIAL}")


def status():
    try:
        return json.loads((DEPLOY / "update/status/status.json").read_text())
    except FileNotFoundError:
        return {"state": "", "detail": ""}


def finished(since):
    for _ in range(240):
        shown = status()
        if shown["state"] in ("done", "failed") and shown != since:
            return f"{shown['state']} {shown['detail']} {shown['version']}".split()
        time.sleep(0.5)
    sys.exit(f"FAIL: the update does not end: {status()}")


def wait_for(moment):
    for _ in range(600):
        if status()["detail"] == moment:
            return
        time.sleep(0.1)
    sys.exit(f"FAIL: it never says {moment}: {status()}")


def press(server=None):
    """In the app, or as the server would. It takes a password only a few times in a row."""
    before = status()
    # Times are in whole seconds, and two answers must differ.
    time.sleep(1.1)
    if server:
        server.ask("POST", "/version/update", {"password": PASSWORD})
    else:
        (DEPLOY / "update/request/now").write_text("")
    return before


def update(server=None):
    return finished(press(server))


def refuse_to_replace():
    if any((DEPLOY / name).exists() for name in LEFT):
        sys.exit("Error: a server is already set up here. This test would replace it.")
    if run("docker", "ps", "-q", "--filter", "label=com.docker.compose.project=null9"):
        sys.exit("Error: a Null9 server is running on this machine. Stop it first.")


def as_root():
    return ["docker", "run", "--rm", "-v", f"{DEPLOY}:/deploy", "--entrypoint", "/usr/bin/env", UPDATER]


def clean_up(saved):
    helper = {**os.environ, "NULL9_DIR": str(DEPLOY), "NULL9_CHANNEL": "test"}
    for command, where in (
        (["docker", "compose", "-p", UPDATER, "-f", "updater/compose.yaml", "down"], helper),
        (["docker", "compose", "down", "--volumes"], os.environ),
        (["docker", "image", "rm", "-f", IMAGE, f"{PROJECT}-server:before", UPDATER, f"null9-server:{GOOD}",
          f"null9-server:{BAD}", f"null9-server:{WORSE}", "null9-worse", "null9-not-this"], os.environ),
    ):
        subprocess.run(command, cwd=DEPLOY, env=where, capture_output=True, check=False)
        if command[-1] == "--volumes":
            # Some of it belongs to root, and this may run as someone else.
            names = [f"/deploy/{name}" for name in (*LEFT, "updater/test-keys")]
            subprocess.run([*as_root(), "rm", "-rf", *names], capture_output=True, check=False)
    # Without the helper's image, nothing here was made by root.
    for name in LEFT:
        path = DEPLOY / name
        shutil.rmtree(path) if path.is_dir() else path.unlink(missing_ok=True)
    for path, content in saved.items():
        path.write_bytes(content)
    (DEPLOY / "from-the-update").unlink(missing_ok=True)


def clean_up_spare(work):
    if (work / "spare/.env").exists():
        test_spare.Machine(work / "spare", test_spare.SPARE).compose("down", "--volumes", ok=False)
        test_spare.run("docker", "image", "rm", f"{test_spare.SPARE}-server", ok=False)
    test_spare.network_tool("link", "del", test_spare.INTERFACE, ok=False)
    # Some of it belongs to root.
    subprocess.run(["docker", "run", "--rm", "-v", f"{work}:/work", "--entrypoint", "rm", UPDATER, "-rf", "/work/spare"],
                   capture_output=True, check=False)


def make_package(out):
    """Builds the server of this folder as the version that the test starts with."""
    changelog = ROOT / "app/CHANGELOG.md"
    before = changelog.read_bytes()
    try:
        changelog.write_bytes(f"## {GOOD} - 2027-01-01\n\n- Test.\n\n".encode() + before)
        run("release/server_package.sh", GOOD, out, cwd=ROOT, quiet=False)
    finally:
        changelog.write_bytes(before)


def main(work):
    versions = Versions(work / "web")
    package = os.environ.get("NULL9_TEST_PACKAGE")
    if not package:
        package = work / "real.tar.gz"
        make_package(package)
    test_spare.unpack(package, work)
    loaded = test_spare.load_image(work)
    check("the package holds the version that it should", loaded == f"null9-server:{GOOD}", loaded)
    names = {file.name for file in (work / "null9-server/deploy").iterdir()}
    check("a package leaves out the helper", "compose.yaml" in names and "app-updates.sh" not in names, names)

    # As if built by hand from the same source, so without a version.
    build(IMAGE, f'FROM null9-server:{GOOD}\nLABEL org.opencontainers.image.version=""\n')
    run("./setup.sh", "--proxy-port", "18480", "localhost", cwd=DEPLOY)
    compose("up", "-d", "--no-build", "--quiet-pull")
    (DEPLOY / "compose.override.yaml").write_text("services: {server: {labels: {kept: yes-it-is}}}\n")

    def keeps_override():
        label = run("docker", "inspect", "--format", '{{index .Config.Labels "kept"}}', f"{PROJECT}-server-1")
        check("the owner's compose.override.yaml still counts", label == "yes-it-is", label)

    def keeps_backups():
        parts = compose("ps", "--format", "{{.Service}} {{.State}}").splitlines()
        images = {
            run("docker", "inspect", "--format", "{{.Image}}", f"{PROJECT}-{name}-1") for name in ("server", "backup-check")
        }
        check("the nightly backups go on, with a check that fits the server",
              {"backup running", "backup-check running"} <= set(parts) and len(images) == 1, [parts, images])

    server = Server()
    server.wait()
    run("./backups.sh", "on", cwd=DEPLOY)
    code = (DEPLOY / "secrets/setup-code").read_text().strip()
    server.token = server.ask("POST", "/setup", {"code": code, "username": "ann", "password": PASSWORD})["token"]
    server.ask("POST", "/servers", {"name": "Kept"})
    check("a server without the helper says so", server.ask("GET", "/version")["update"] is None)

    # The first build only makes the keys, and the second one holds them.
    KEYS.mkdir()
    (KEYS / "test.pub").write_text("none yet")
    os.environ.update(
        NULL9_UPDATER=UPDATER, NULL9_PROJECT=PROJECT, NULL9_TEST_SOURCE=versions.address, NULL9_TEST_PAUSE="0",
        NULL9_TEST_KEYS="deploy/updater/test-keys",
    )
    run("docker", "build", "-t", UPDATER, "--build-arg", "KEYS=deploy/updater/test-keys",
        "-f", "deploy/updater/Dockerfile", ".", cwd=ROOT, quiet=False)
    for key in ("test", "main", "other"):
        minisign(KEYS, "-G", "-W", "-f", "-p", f"{key}.pub", "-s", f"/secret/{key}.key")
    (KEYS / "other.pub").unlink()
    inner = work / "deploy"
    inner.mkdir()
    for name, arguments in (("setup.sh", ["localhost"]), ("app-updates.sh", ["on", "--test-versions"])):
        shutil.copy(DEPLOY / name, inner)
        tried = subprocess.run([inner / name, *arguments], capture_output=True, text=True)
        check(f"{name} in a second folder names the server's own", tried.returncode == 1 and
              f"Go there first: cd {DEPLOY}" in tried.stderr, tried.stderr)
    check("and it makes no keys there", not (inner / "secrets").exists())

    # Docker writes when an image was built in the machine's own time zone.
    at = "2026-12-30T{}"
    for said in ("09:48:00Z", "09:48:00.512212375Z", "01:48:00.512212375-08:00", "15:18:00+05:30"):
        code = '. /dev/stdin; seconds "$0"'
        seconds = re.search(r"^seconds\(\) \{.*?^\}$", (DEPLOY / "updater/update.sh").read_text(), re.M | re.S)[0]
        found = run("docker", "run", "--rm", "-i", "--entrypoint", "sh", UPDATER, "-c", code, at.format(said),
                    input=seconds)
        check(f"{said} is the right moment", found == "1798624080", found)

    (DEPLOY / "update/request/now").write_text("")
    run("./app-updates.sh", "on", "--test-versions", cwd=DEPLOY)
    time.sleep(5)
    check("a press from before the helper was on does nothing", status()["state"] == "idle", status())
    shown = server.ask("GET", "/version")["update"]
    check("the server sees the helper", (shown["channel"], shown["state"]) == ("test", "idle"), shown)

    # Nothing in the folder that the server can write to is ever opened.
    (DEPLOY / "settings.env").write_text("NULL9_YOUNGEST_AGE=18\n")
    before = status()
    (DEPLOY / "update/request/now").symlink_to(DEPLOY / "settings.env")
    seen = finished(before)
    check("a link is only taken away", seen == ["failed", "nothing-newer"] and
          (DEPLOY / "settings.env").read_text() == "NULL9_YOUNGEST_AGE=18\n", seen)

    def refused(what, why, tag=GOOD):
        versions.show(tag)
        seen = update()
        check(what, seen == ["failed", *why.split()], seen)

    old = pack(work, "old", f"null9-server:{GOOD}")
    (work / "old/null9-server/made").write_text("1700000000")
    run("tar", "-C", work / "old", "-czf", old, "null9-server")
    versions.add(GOOD, old)
    refused("a server built by hand is never taken back to older source", f"nothing-newer {GOOD}")

    def change(deploy):
        # The new setup.sh runs as root, so it says what it could reach.
        setup = (deploy / "setup.sh").read_text()
        extra = (
            "[ ! -e /var/run/docker.sock ] || echo socket >> from-the-update\n"
            "for file in /update.sh /keys/test.pub; do\n"
            "    if (echo x >> $file) 2> /dev/null; then echo $file >> from-the-update; fi\n"
            "done\necho ran >> from-the-update\n"
        )
        (deploy / "setup.sh").write_text(setup + extra)
        (deploy / "app-updates.sh").write_text("changed\n")
        (deploy / "settings.env").write_text("changed\n")

    good = pack(work, "good", f"null9-server:{GOOD}", change)
    versions.add(GOOD, good, key="other")
    refused("a version signed with another key is refused", "not-trusted")
    versions.add(GOOD, good, signed_as="0.3.0-test.6")
    refused("an old list can't pass for a new version", "not-trusted")
    versions.add("0.4.0", good)
    refused("the test key counts for no stable version", "not-trusted", "0.4.0")
    folder = versions.add(GOOD, good)
    with (folder / "null9-server-linux-x64.tar.gz").open("r+b") as file:
        file.seek(1000)
        file.write(b"changed")
    refused("a changed file is refused", f"not-trusted {GOOD}")
    folder = versions.add(GOOD, good)
    (folder / sign.SIGNATURE).unlink()
    refused("a version without a signature is refused", "not-trusted")
    check("the server ran all the while", server.ask("GET", "/servers")[0]["name"] == "Kept")

    # From here on, the server has a spare, which follows through all of the updates.
    folder = work / "spare"
    main_machine = test_spare.Machine(DEPLOY, PROJECT)
    spare = test_spare.Machine.another(folder, test_spare.SPARE, 2, f"{PROJECT}-server")
    spare.set_up()
    test_spare.make_private_network()
    test_spare.join(main_machine, spare)
    keeps_override()

    def still_follows():
        test_spare.wait_for("the spare still follows", lambda: spare("./spare.sh", "status", ok=False).returncode == 0)
        names = spare.sql("SELECT string_agg(name, ' ') FROM servers")
        check("and has what the main has", names == database("-d", "null9", "-c", "SELECT string_agg(name, ' ') FROM servers"), names)

    def running():
        return run("docker", "inspect", "--format", "{{.Id}} {{.State.StartedAt}} {{.RestartCount}}",
                   *(f"{PROJECT}-{name}-1" for name in ("server", "caddy", "livekit", "database")))

    kept = (DEPLOY / "app-updates.sh").read_bytes()
    keys = (DEPLOY / "secrets/two-factor-key").read_text()
    versions.add(GOOD, good)
    versions.show("0.3.0-test.6", GOOD, "not-a-version", "0.3.0-test.99999999")
    seen = update(server)
    check("a signed version is installed", seen == ["done", GOOD], seen)
    check("it says how long the change of the database took", status().get("change_seconds") == 0, status())
    check("the copy of the database is gone", trial_leftovers() == "", trial_leftovers())
    server.wait()
    check("nobody has to sign in again, and all is there", server.ask("GET", "/servers")[0]["name"] == "Kept")
    check("the server knows its version", server.ask("GET", "/version")["version"] == GOOD)
    keeps_override()
    still_follows()
    keeps_backups()
    said = (DEPLOY / "from-the-update").read_text()
    check("the new setup.sh reaches neither Docker nor the helper", said == "ran\n", said)
    check("the owner's settings, keys and helper stay", (DEPLOY / "app-updates.sh").read_bytes() == kept and
          (DEPLOY / "secrets/two-factor-key").read_text() == keys and
          (DEPLOY / "settings.env").read_text() == "NULL9_YOUNGEST_AGE=18\n")
    folder, *saved = run(*as_root(), "find", "/deploy/backups", "-exec", "stat", "-c", "%a %s", "{}", ";").splitlines()
    check("there is a private backup", folder.startswith("700 ") and len(saved) == 1 and
          int(saved[0].split()[1]) > 1000, [folder, *saved])
    refused("the same version is not installed twice", "nothing-newer")

    postgres = re.search(r"image: (postgres:\S+)", (DEPLOY / "compose.yaml").read_text())[1]
    # Private messages come back when an update is undone, but not from a backup.
    query = "INSERT INTO direct_devices (session_id, user_id, device_key) SELECT id, user_id, 'kept' FROM sessions"
    database("-c", query)

    # It doesn't start on what is in the database, and its error holds a name from there.
    before = running()
    stand_in(f"null9-server:{WORSE}", f"FROM {postgres}\nLABEL org.opencontainers.image.version={WORSE}",
             "echo while executing migration 7: Kept >&2\nsql 'SELECT name::int FROM servers'\nexit 1\n")
    versions.add(WORSE, pack(work, "worse", f"null9-server:{WORSE}"))
    run("docker", "tag", f"null9-server:{WORSE}", "null9-worse")
    versions.show(WORSE, GOOD)
    seen = update(server)
    check("a version that does not start on a copy is not installed", seen == ["failed", "check-failed", WORSE], seen)
    check("the server never went away for it", running() == before, [before, running()])
    check("the copy is gone after that too", trial_leftovers() == "", trial_leftovers())

    def helper_log():
        name = run("docker", "ps", "-q", "--filter", f"label=com.docker.compose.project={UPDATER}")
        return subprocess.run(["docker", "logs", name], capture_output=True, text=True, check=True).stderr

    said = helper_log()
    check("the helper's log says why, without what is in the database",
          "22P02" in said and "while executing migration 7\n" in said and "Kept" not in said, said)

    # By hand, with the image that was just built.
    def by_hand(*arguments):
        done = subprocess.run(["./try-update.sh", *arguments], cwd=DEPLOY, capture_output=True, text=True, check=False)
        return done.returncode, done.stdout + done.stderr

    code, said = by_hand()
    check("by hand, a version that starts is fine", code == 0 and "It starts" in said, said)
    run("docker", "tag", IMAGE, "null9-not-this")
    run("docker", "tag", "null9-worse", IMAGE)
    code, said = by_hand()
    check("by hand, one that does not start is named", code == 3 and "does not start" in said and "Kept" not in said, [code, said])
    run("docker", "tag", "null9-not-this", IMAGE)
    os.environ["NULL9_TRY_SPARE_MB"] = "999999999"
    code, said = by_hand()
    check("by hand, it says when there is too little space", code == 4 and "space" in said, [code, said])
    del os.environ["NULL9_TRY_SPARE_MB"]
    check("none of that leaves anything or touches the server", trial_leftovers() == "" and running() == before)

    # It starts on the copy, if that has no network and no keys. On the real database it ruins
    # that, and never starts.
    stand_in(f"null9-server:{BAD}", f"FROM {postgres}\nLABEL org.opencontainers.image.version={BAD}", """
if ! is_trial; then sql 'DROP TABLE servers CASCADE'; exit 1; fi
if [ "${1:-}" = healthcheck ]; then sql 'SELECT 1 / count(*) FROM _sqlx_migrations WHERE version = 99999'; exit; fi
if [ -n "$(ls /run/secrets /files /update /nightly 2> /dev/null)" ] || env | grep -Eq 'KEY|SECRET|CODE'; then exit 1; fi
[ "$(sql 'SELECT name FROM servers')" = Kept ] || exit 1
[ "$(sql 'SELECT count(*) FROM call_groups')" = 0 ] || exit 1
sleep 5
sql "INSERT INTO _sqlx_migrations (version, description, success, checksum, execution_time) VALUES (99999, 'x', true, '', 7200000000)"
exec sleep 1000
""")
    files = {name: (DEPLOY / name).read_bytes() for name in ("compose.yaml", "setup.sh", ".env")}
    bad = pack(work, "bad", f"null9-server:{BAD}",
               lambda deploy: (deploy / "Caddyfile").write_text("not a Caddyfile {"))
    versions.add(BAD, bad)
    versions.show(BAD, GOOD)

    def is_back(what, seen, why):
        check(what, seen == ["failed", why, BAD], seen)
        server.wait()
        check("the database, files and version are back", server.ask("GET", "/servers")[0]["name"] == "Kept" and
              server.ask("GET", "/version")["version"] == GOOD and "stranger" in (DEPLOY / "Caddyfile").read_text() and
              files == {name: (DEPLOY / name).read_bytes() for name in files})
        devices = database("-c", "SELECT count(*) FROM direct_devices WHERE device_key = 'kept'")
        check("private messages are back too", devices == "1", devices)
        keeps_override()
        still_follows()
        keeps_backups()

    before = running()
    press(server)
    wait_for("checking")
    container = run("docker", "ps", "-q", "--filter", f"label=com.docker.compose.project={UPDATER}")
    for _ in range(100):
        if trial_leftovers():
            break
        time.sleep(0.1)
    check("the copy is there while it is tried", trial_leftovers() != "")
    run("docker", "kill", container)
    run("docker", "start", container)
    for _ in range(60):
        if status()["state"] == "idle":
            break
        time.sleep(1)
    check("a check that was cut short leaves nothing behind", status()["state"] == "idle" and
          trial_leftovers() == "" and running() == before, [status(), trial_leftovers()])

    is_back("a version that only fails on the real server is undone", update(server), "did-not-start")
    check("the helper's log says why", "servers" in helper_log(), helper_log())
    check("the check had said how long the change takes", status().get("change_seconds") == 8, status())
    listed = run("docker", "run", "--rm", "-v", f"{DEPLOY}/backups:/backups:ro", "--entrypoint", "pg_restore", postgres,
                 "-l", f"/backups/before-{BAD}.backup")
    check("a backup has no groups of private messages", "TABLE DATA public conversations " in listed and
          "TABLE public direct_groups " in listed and "TABLE DATA public direct_" not in listed, listed)
    # As when the machine stops: while it starts the new version, and while it goes back.
    for moment, press_in in (("starting", server), ("going-back", None)):
        press(press_in)
        wait_for(moment)
        container = run("docker", "ps", "-q", "--filter", f"label=com.docker.compose.project={UPDATER}")
        run("docker", "kill", container)
        during = status()
        run("docker", "start", container)
        is_back(f"an update that was cut short is undone ({moment})", finished(during), "interrupted")

    # Without space for a copy, the same button goes on without one.
    os.environ["NULL9_TRY_SPARE_MB"] = "999999999"
    run("./app-updates.sh", "on", "--test-versions", cwd=DEPLOY)
    time.sleep(5)
    before = running()
    seen = update()
    check("too little space for a copy is said before anything stops",
          seen == ["failed", "check-space", BAD] and running() == before and trial_leftovers() == "", seen)
    is_back("another press goes on without the check", update(), "did-not-start")
    seen = update()
    check("but only once", seen == ["failed", "check-space", BAD], seen)
    del os.environ["NULL9_TRY_SPARE_MB"]

    run("./app-updates.sh", "off", cwd=DEPLOY)
    check("it can be turned off", server.ask("GET", "/version")["update"] is None)
    logs = subprocess.run(["docker", "compose", "logs"], cwd=DEPLOY, capture_output=True, text=True, check=True)
    check("no password in the logs", PASSWORD not in logs.stdout + logs.stderr)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--pack"]:
        make_package(Path(sys.argv[2]).absolute())
        sys.exit()
    os.environ["COMPOSE_PROJECT_NAME"] = PROJECT
    refuse_to_replace()
    # An update changes these.
    kept_files = {
        path: path.read_bytes()
        for path in (ROOT / "app/CHANGELOG.md", *(DEPLOY / name for name in (
            "Caddyfile", "backup.sh", "backups.sh", "check.sh", "clear-files.sh", "compose.yaml", "compose.machine.yaml",
            "compose.spare.yaml", "database-setup.sh", "invite.html", "livekit.yaml", "machine.sh", "move.sh", "restore.sh", "setup.sh",
            "spare-parts.sh", "spare.sh", "spares.sql", "try-update.sh") if (DEPLOY / name).exists()))
    }
    with tempfile.TemporaryDirectory() as temporary:
        SECRET = Path(temporary) / "secret"
        SECRET.mkdir()
        (Path(temporary) / "web").mkdir()
        try:
            main(Path(temporary))
        except SystemExit:
            for project in (UPDATER, PROJECT):
                names = run("docker", "ps", "-aq", "--filter", f"label=com.docker.compose.project={project}")
                for name in names.split():
                    subprocess.run(["docker", "logs", "--tail", "60", name], check=False)
            raise
        finally:
            clean_up_spare(Path(temporary))
            clean_up(kept_files)
    print("All good.")
