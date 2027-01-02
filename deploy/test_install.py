"""Sets up a throwaway server with install.sh, stops it on the way, and tries what must not work.

  sudo python3 -I deploy/test_install.py

It needs Docker 28, root and the ports that test.sh needs, and refuses to run where a server is
set up. It signs its own versions with throwaway keys and serves them on this machine. So it runs a copy of
install.sh in which only the keys and the addresses are others. NULL9_TEST_PACKAGE can name a package
of `test_updates.py --pack`.
"""

import contextlib
import functools
import hashlib
import http.server
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

DEPLOY = Path(__file__).resolve().parent
ROOT = DEPLOY.parent
sys.path[:0] = [str(ROOT / "release"), str(DEPLOY)]

import sign  # noqa: E402

PROJECT = "null9-install-test"
UPDATER = "null9-install-updater"
ARCHIVE = sign.FILES["server-linux-x64"]
PORT = "18480"
OLDER, GOOD, NEWER = "0.3.0-test.6", "0.3.0-test.7", "0.3.0-test.10"
# The name, a proxy and its port, who runs it, backups and updates from the app.
ANSWERS = ["localhost", "yes", PORT, 'Ann "A" $HOME \\', "ann@example.org", "yes", "yes"]
SCRIPT = (DEPLOY / "install.sh").read_text()
ENV = {**os.environ, "COMPOSE_PROJECT_NAME": PROJECT, "NULL9_UPDATER": UPDATER, "NULL9_TEST_PAUSE": "0", "LC_ALL": "C.UTF-8"}


def run(*command, ok=True, **options):
    options = {"stdin": subprocess.DEVNULL, "env": ENV, "timeout": 1200, **options}
    if "input" in options:
        del options["stdin"]
    done = subprocess.run([str(part) for part in command], text=True, capture_output=True, check=False, **options)
    if ok and done.returncode:
        sys.exit(f"FAIL: {' '.join(map(str, command))}\n{done.stdout}{done.stderr}")
    return done


def check(what, is_right, seen=""):
    if not is_right:
        sys.exit(f"FAIL: {what}. {seen}")
    print(f"ok: {what}", flush=True)


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def copyfile(self, source, outputfile):
        # install.sh takes no more of a file than the list says, and some runs are ended early.
        with contextlib.suppress(ConnectionError):
            super().copyfile(source, outputfile)


class Versions:
    """Stands in for GitHub."""

    def __init__(self, work):
        self.folder, self.keys = work / "web", work / "keys"
        self.keys.mkdir()
        (self.folder / "download").mkdir(parents=True)
        # The program that install.sh gets, with the same hash.
        address = re.search(r"^minisign=(\S+)$", SCRIPT, re.M)[1]
        run("curl", "-fsSL", "-o", self.folder / "minisign", address)
        run("tar", "-xzf", self.folder / "minisign", "-C", work, "--strip-components", "2", "minisign-linux/x86_64/minisign")
        self.minisign = work / "minisign"
        for key in ("test", "other"):
            run(self.minisign, "-G", "-W", "-p", self.keys / f"{key}.pub", "-s", self.keys / f"{key}.key")
        handler = functools.partial(Quiet, directory=self.folder)
        self.web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=self.web.serve_forever, daemon=True).start()
        self.address = f"http://127.0.0.1:{self.web.server_port}"

    def public(self, key="test"):
        return (self.keys / f"{key}.pub").read_text().split()[-1]

    def script(self, to, **others):
        """install.sh with our keys and addresses."""
        text = SCRIPT
        for name, value in {
            "test_signer": self.public(), "minisign": f"{self.address}/minisign", "releases": f"{self.address}/releases",
            "downloads": f"{self.address}/download", "protocol": "=http", **others,
        }.items():
            text, count = re.subn(rf"^{name}=.*$", f"{name}='{value}'", text, flags=re.M)
            if count != 1:
                sys.exit(f"FAIL: install.sh has {count} lines with {name}")
        to.write_text(text)

    def show(self, *tags):
        releases = [{"tag_name": tag, "draft": False, "prerelease": "-" in tag, "body": 'Not "tag_name": "9.9.9-test.99"'} for tag in tags]
        (self.folder / "releases").write_text(json.dumps(releases, indent=2))

    def add(self, tag, archive, key="test", signed_as=None, kind="-H"):
        folder = self.folder / "download" / tag
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir()
        # write_list names the files of every system.
        for name in sign.FILES.values():
            (folder / name).write_bytes(b"x")
        shutil.copy(archive, folder / ARCHIVE)
        sign.write_list(folder, signed_as or tag)
        run(self.minisign, "-S", kind, "-s", self.keys / f"{key}.key", "-m", folder / sign.LIST, "-x", folder / sign.SIGNATURE)
        self.show(tag)
        return folder


def install(where, answers=ANSWERS, path=None, **options):
    env = {**ENV, "PATH": f"{path}:{ENV['PATH']}"} if path else ENV
    return run("sh", where / "install.sh", ok=False, cwd=where, env=env, input="".join(f"{line}\n" for line in answers), **options)


def nothing_there(where):
    """Nothing of a version was unpacked, loaded or started."""
    return (not (where / "null9/deploy").exists() and not list(where.glob("null9/setting-up/work/new"))
            and not run("docker", "image", "ls", "-q", f"{PROJECT}-server").stdout
            and not run("docker", "ps", "-aq", "--filter", f"label=com.docker.compose.project={PROJECT}").stdout)


def refuses(work, versions, good):
    where = work / "refused"
    where.mkdir()
    versions.script(where / "install.sh")

    def refused(what, why):
        done = install(where)
        check(what, done.returncode and why in done.stderr and nothing_there(where), done.stdout + done.stderr)

    folder = versions.add(GOOD, good)
    with (folder / ARCHIVE).open("r+b") as file:
        file.seek(1000)
        file.write(b"changed")
    refused("a changed package is refused", "not what Null9 signed")
    folder = versions.add(GOOD, good)
    (folder / sign.LIST).write_text((folder / sign.LIST).read_text().replace('"size": 1,', '"size": 2,', 1))
    refused("a changed list is refused", "no version with Null9's signature")
    versions.add(GOOD, good, key="other")
    refused("another key is refused", "no version with Null9's signature")
    versions.add(GOOD, good, signed_as=OLDER)
    refused("a list of an older version is refused", "no version with Null9's signature")
    folder = versions.add(GOOD, good)
    shutil.copy(versions.add(OLDER, work / "older.tar.gz") / ARCHIVE, folder / ARCHIVE)
    versions.show(GOOD)
    refused("an older package than the one named is refused", "not what Null9 signed")
    versions.add(GOOD, good, kind="-l")
    refused("the old kind of signature is refused", "no version with Null9's signature")
    (versions.add(GOOD, good) / sign.SIGNATURE).unlink()
    refused("a list without a signature is refused", "no version with Null9's signature")
    versions.add("0.3.0", good)
    refused("the test key counts for no stable version", "no version with Null9's signature")
    versions.show()
    refused("without any version it says so", "no version with Null9's signature")

    versions.add(GOOD, good)
    versions.script(where / "install.sh", channel="stable")
    refused("once there are stable versions, it takes no test version", "no version with Null9's signature")
    versions.add("0.3.0", good)
    refused("nor one that the test key signed", "no version with Null9's signature")
    versions.script(where / "install.sh", minisign=f"{versions.address}/download/0.3.0/{ARCHIVE}")
    refused("another program for checking signatures is not used", "not the file that it should be")


def looks_first(work, versions):
    """Machines on which something is missing, each from a made-up program."""
    where = work / "look"
    where.mkdir()
    versions.script(where / "install.sh")
    real = shutil.which("docker")
    docker = f'#!/bin/sh\ncase "$*" in\n    %s\nesac\nexec {real} "$@"\n'

    def machine(what, tool, script, says, answers=(), types=""):
        tools = Path(tempfile.mkdtemp(dir=work))
        (tools / tool).write_text(script)
        (tools / tool).chmod(0o755)
        done = install(where, answers, path=tools)
        said = done.stdout + done.stderr
        check(what, done.returncode and says in said and types in said and not (where / "null9").exists(), said)
        return said

    done = run("sh", where / "install.sh", ok=False, cwd=where, env={**ENV, "PATH": str(no_docker(work))})
    check("without Docker it says what to type", done.returncode and "Docker is not installed" in done.stderr
          and "1 of 5" not in done.stdout and not (where / "null9").exists(), done.stdout + done.stderr)
    machine("Docker that does not run", "docker", docker % 'version*) echo "Cannot connect" >&2; exit 1 ;;', "does not run",
            types="systemctl enable --now docker")
    machine("someone without the right to use Docker", "docker",
            docker % 'version*) echo "permission denied" >&2; exit 1 ;;', "You may not use Docker", types="sudo sh install.sh")
    machine("an old Docker", "docker", docker % '"version --format"*) echo 24.0.7; exit ;;', "Docker 24.0.7 is too old")
    machine("an old Compose", "docker", docker % '"compose version"*) echo 2.23.3; exit ;;', "Compose 2.23.3 is too old")
    machine("a full disk", "df", "#!/bin/sh\nprintf 'a\\nx 1 1 2500000 1%% /\\n'\n", "Only 2 GB are free", types="docker system df")
    machine("another processor", "uname", '#!/bin/sh\n[ "$1" = -m ] && echo aarch64 || echo Linux\n', "this kind of processor")

    blocker = subprocess.Popen([sys.executable, "-I", "-c", "import socket, time; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)\n"
                                "s.bind(('', 3478)); print('on', flush=True); time.sleep(600)"], stdout=subprocess.PIPE, text=True)
    try:
        blocker.stdout.readline()
        done = install(where)
        check("a port that is taken is named before any question", done.returncode and "port 3478 (udp)" in done.stderr and
              "sport = :3478" in done.stderr and "1 of 5" not in done.stdout, done.stdout + done.stderr)
    finally:
        blocker.kill()
        blocker.wait()

    def name(what, address, says, *more):
        machine(what, "getent", f'#!/bin/sh\n{f"echo {address} STREAM x" if address else "exit 2"}\n', says, ["HTTPS://Voice.example.org/", *more])

    name("a name that leads nowhere", "", "voice.example.org leads nowhere yet")
    name("an address that providers share", "100.70.1.2", "share such addresses between customers")
    name("an address that nobody can reach", "127.0.0.1", "no other machine can reach")
    name("a private address asks for the public one", "192.168.1.5", "2 of 5", "10.0.0.1", "203.0.113.7")
    name("a private address is enough at home", "192.168.1.5", "2 of 5", "")
    name("a public address goes on", "203.0.113.7", "2 of 5", "yes")
    name("a port that Null9 needs itself is not for the proxy", "203.0.113.7", "Null9 needs port 7881 itself", "yes", "yes", "7881")

    share = work / "user/appdata"
    share.mkdir(parents=True)
    usual = (where / "install.sh").read_text()
    (where / "install.sh").write_text(usual.replace("/etc/unraid-version", str(share)).replace("/mnt/user/appdata", str(share)))
    done = install(where, [])
    check("on Unraid it goes to the folder for apps", f"a Null9 server in {share}/null9." in done.stdout, done.stdout)
    machine("Unraid without Compose names its own way", "docker", docker % '"compose version"*) exit 1 ;;', "Compose Manager Plus")
    (where / "install.sh").write_text(usual)

    with (where / "install.sh").open() as script:
        done = run("sh", ok=False, cwd=where, stdin=script)
    check("piped into a shell, it asks for a terminal", done.returncode and "download it first" in done.stderr and
          not (where / "null9").exists(), done.stdout + done.stderr)
    text = (where / "install.sh").read_text()
    done = run("sh", "-c", text[:text.rindex("main")], ok=False, cwd=where)
    check("a script that was cut short does nothing", not done.stdout and not (where / "null9").exists(), done.stdout)


def no_docker(work):
    """All programs of this machine but Docker."""
    tools = work / "no-docker"
    tools.mkdir()
    for folder in ("/usr/bin", "/bin", "/usr/sbin", "/sbin"):
        for program in Path(folder).iterdir():
            if not program.name.startswith("docker") and not (tools / program.name).exists():
                (tools / program.name).symlink_to(program)
    return tools


def contents(folder):
    """Every file with what is in it, and when it changed."""
    return {str(path): (path.stat().st_mtime_ns, path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest())
            for path in sorted(folder.rglob("*")) if not {"update", "nightly"} & set(path.parts)}


def containers():
    return run("docker", "ps", "-a", "--no-trunc", "--filter", f"label=com.docker.compose.project={PROJECT}",
               "--format", "{{.ID}} {{.Names}} {{.CreatedAt}}").stdout


def stop_when(where, what, is_time):
    """Ends the whole run like a power cut, once something is there."""
    with (where / "said").open("w") as said:
        going = subprocess.Popen(["sh", "install.sh"], cwd=where, env=ENV, stdin=subprocess.PIPE, stdout=said, stderr=said,
                                 text=True, start_new_session=True)
        going.stdin.write("".join(f"{line}\n" for line in ANSWERS))
        going.stdin.close()
        for _ in range(6000):
            if is_time():
                break
            if going.poll() is not None:
                sys.exit(f"FAIL: it ended before {what}.\n{(where / 'said').read_text()}")
            time.sleep(0.02)
        os.killpg(going.pid, signal.SIGKILL)
        going.wait()
    check(f"it was stopped {what}", is_time() and going.returncode == -signal.SIGKILL)


def sets_up(work, versions, good):
    where = work / "a home"
    where.mkdir()
    versions.script(where / "install.sh")
    versions.add(OLDER, work / "older.tar.gz")
    versions.add(GOOD, good)
    # Ten comes after seven.
    versions.show(OLDER, GOOD, "0.3.0-test.07", "webrtc-1", "../../x")
    home, deploy = where / "null9", where / "null9/deploy"
    going = home / "setting-up"
    keys = deploy / "secrets/livekit-keys.yaml"

    stop_when(where, "while it unpacks", lambda: (going / "work/new/deploy").exists())
    stop_when(where, "before it makes the keys", lambda: (going / "version").exists())
    stop_when(where, "once the keys are there", keys.exists)
    made = keys.read_text()
    stop_when(where, "while it starts", lambda: bool(containers()))
    # Enter keeps each answer. A newer version that came out meanwhile has to wait for an update.
    versions.add(NEWER, work / "newer.tar.gz")
    done = install(where, [""] * len(ANSWERS))
    said = done.stdout + done.stderr
    check("it goes on and gets to the end", done.returncode == 0 and f"Null9 {GOOD} runs" in said and
          "does not answer yet" not in said and "could not be turned on" not in said, said)
    check("with the keys from before", keys.read_text() == made)
    check("it says how to take out an answer", "from last time, type -" in said, said)
    check("it shows the setup code", (deploy / "secrets/setup-code").read_text().strip() in said, said)
    check("it says what to enter in the proxy", re.search(rf"http, \d+\.\d+\.\d+\.\d+, {PORT}\n", said), said)
    check("it leaves looking at the proxy for later", "&& ./check.sh" in said and "The setup of this Null9" not in said, said)
    check("nothing is left of setting it up", not going.exists())

    def compose(*command):
        return run("docker", "compose", *command, cwd=deploy).stdout

    about = json.loads(run("curl", "-fsS", f"http://127.0.0.1:{PORT}/api/v1/about").stdout)
    check("people see who runs it, exactly as typed", (about["host_name"], about["host_contact"]) == tuple(ANSWERS[3:5]), about)
    check("nobody else can read the keys", keys.stat().st_mode & 0o77 == 0 and (deploy / ".env").stat().st_mode & 0o77 == 0)

    tracked = run("git", "-c", f"safe.directory={ROOT}", "ls-files", "deploy", cwd=ROOT).stdout.split()
    missing = [name for name in tracked if "/test" not in name and name not in ("deploy/install.sh", "deploy/check_forwarding.py")
               and (not (home / name).is_file() or (home / name).read_bytes() != (ROOT / name).read_bytes()
                    or os.access(home / name, os.X_OK) != os.access(ROOT / name, os.X_OK))]
    check("the folder has the same files as one from Git", not missing, missing)

    before = contents(home), containers()
    for place in (where, work / "elsewhere"):
        place.mkdir(exist_ok=True)
        if place != where:
            shutil.copy(where / "install.sh", place)
        done = install(place)
        check("on a machine with a server it changes nothing", done.returncode and "has a Null9 server already" in done.stdout and
              (contents(home), containers()) == before and (place == where or not (place / "null9").exists()),
              done.stdout + done.stderr)

    # What people do with a server later.
    # The first one and its test may still be going on.
    for _ in range(60):
        done = run("./backups.sh", "now", cwd=deploy, ok=False)
        if "already running" not in done.stdout + done.stderr:
            break
        time.sleep(2)
    check("the nightly backups work", done.returncode == 0 and list((deploy / "nightly/backups").iterdir()), done.stdout + done.stderr)
    done = run("./move.sh", "receive", cwd=deploy, ok=False)
    check("another server can move here", done.returncode == 0, done.stdout + done.stderr)
    run("./move.sh", "cancel", cwd=deploy, input="yes\n")
    done = run("./spare.sh", "status", cwd=deploy, ok=False)
    check("it can have a spare", "Error" not in done.stderr, done.stdout + done.stderr)

    run("./app-updates.sh", "on", "--test-versions", cwd=deploy, env={**ENV, "NULL9_PROJECT": PROJECT, "NULL9_TEST_SOURCE": versions.address})
    time.sleep(5)
    (deploy / "update/request/now").write_text("")
    shown = {}
    for _ in range(600):
        shown = json.loads((deploy / "update/status/status.json").read_text())
        if shown["state"] in ("done", "failed"):
            break
        time.sleep(0.5)
    check("it can be updated from the app", (shown["state"], shown["version"]) == ("done", NEWER), shown)

    compose("down")
    done = install(work / "elsewhere")
    check("a server that is stopped is found too", done.returncode and "has a Null9 server already" in done.stdout and
          not (work / "elsewhere/null9").exists(), done.stdout + done.stderr)
    shutil.copytree(home / "app", work / "other/null9/app")
    shutil.copy(where / "install.sh", work / "other")
    run("docker", "volume", "rm", f"{PROJECT}_database")
    done = install(work / "other")
    check("it leaves a folder alone that has something in it", done.returncode and "there is something in" in done.stderr,
          done.stdout + done.stderr)


def pack(work, name, version, package, key):
    """The package as another version, with our key for the helper."""
    folder = work / name
    folder.mkdir()
    run("tar", "-C", folder, "-xzf", package)
    inside = folder / "null9-server"
    loaded = run("docker", "load", "-q", "-i", inside / "image.tar").stdout.split("Loaded image: ")[1].strip()
    image = f"null9-server:{version}"
    run("docker", "build", "-q", "-t", image, "-", input=f"FROM {loaded}\nLABEL org.opencontainers.image.version={version}\n")
    run("docker", "save", "-o", inside / "image.tar", image)
    run("docker", "image", "rm", "-f", image, loaded)
    (inside / "first/app/release-keys/test.pub").write_text(key)
    archive = work / f"{name}.tar.gz"
    run("tar", "-C", folder, "-czf", archive, "null9-server")
    return archive


def clean_up(work):
    for project in (PROJECT, UPDATER):
        ids = run("docker", "ps", "-aq", "--filter", f"label=com.docker.compose.project={project}").stdout.split()
        if ids:
            run("docker", "rm", "-f", *ids, ok=False)
        names = run("docker", "volume", "ls", "-q", "--filter", f"label=com.docker.compose.project={project}").stdout.split()
        if names:
            run("docker", "volume", "rm", *names, ok=False)
    run("docker", "image", "rm", "-f", f"{PROJECT}-server", f"{PROJECT}-server:before", UPDATER, ok=False)
    shutil.rmtree(work, ignore_errors=True)


def main(work):
    package = os.environ.get("NULL9_TEST_PACKAGE")
    if not package:
        import test_updates  # noqa: PLC0415
        package = work / "package.tar.gz"
        test_updates.make_package(package)
    versions = Versions(work)
    public = (versions.keys / "test.pub").read_text()
    for name, version in (("older", OLDER), ("good", GOOD), ("newer", NEWER)):
        pack(work, name, version, package, public)
    good = work / "good.tar.gz"
    looks_first(work, versions)
    refuses(work, versions, good)
    sets_up(work, versions, good)


if __name__ == "__main__":
    if os.geteuid():
        sys.exit("Error: run this as root.")
    if run("docker", "ps", "-aq", "--filter", "label=com.docker.compose.project=null9").stdout:
        sys.exit("Error: a Null9 server is on this machine.")
    TEMPORARY = Path(tempfile.mkdtemp(prefix="null9-install-"))
    try:
        main(TEMPORARY)
    finally:
        clean_up(TEMPORARY)
    print("All good.")
