"""Moves a throwaway server to another machine, and tries what must not work.

  python3 -I deploy/test_move.py

Both machines are folders and projects of their own on this one, as in test_spare.py. They have
only one name, and each has its own idea of where that leads. It needs Docker 28, openssl, curl, root
and the ports 80, 443 and those that test.sh needs. The numbers in brackets are those in docs/move-server.md.
"""

import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

DEPLOY = Path(__file__).resolve().parent
sys.path.insert(0, str(DEPLOY))

import test_spare  # noqa: E402
from test_spare import Machine, Person, check, code_from, has, run, serves, wait_for, write  # noqa: E402

DOMAIN = "move.example.org"
OLD, NEW, THIRD = "null9-spare-test", "null9-again-test", "null9-test"
BUILT = "null9-move-test-server"
PASSWORD = test_spare.PASSWORD
# A file of these would be in neither list of spare-parts.sh.
KEYS = "livekit-keys.yaml livekit-api-key livekit-api-secret call-signing-key setup-code two-factor-key spare-key"
# Stands in for Docker, and for the power: it goes out right after the command that has these words.
DOCKER = """#!/bin/sh
{real} "$@"
result=$?
case "$*" in *"$CUT_AFTER"*)
    running=$({real} ps -q --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME")
    echo "$running" > "$CUT_NOTE"
    {real} kill $running > /dev/null 2>&1
    kill -9 "-$(ps -o pgid= -p $$ | tr -d ' ')"
esac
exit $result
"""


class Mover(Machine):
    @classmethod
    def made(cls, work, name, project, place):
        machine = cls.another(work / name / "deploy", project, place, BUILT)
        folder = machine.folder
        machine.name = f"spare{place}.example.org"
        # Straight to the server. What people get through the web proxy is in door() below.
        machine.site = f"http://127.0.0.{place}:7879/api/v1"
        (folder / "settings.env").unlink()
        caddy = (folder / "Caddyfile").read_text()
        caddy = caddy.replace("\tadmin off\n", f"\tadmin off\n\tdefault_bind {machine.address}\n")
        caddy = caddy.replace("{$NULL9_SITE} {\n", "{$NULL9_SITE} {\n\ttls /test/cert.pem /test/cert.key\n")
        (folder / "Caddyfile").write_text(caddy)
        for file in ("cert.pem", "cert.key"):
            shutil.copy(work / file, folder / file)
            (folder / file).chmod(0o644)
        machine.sees(machine)
        # What belongs to this machine alone, and never moves.
        (folder / "compose.override.yaml").write_text(json.dumps({"services": {
            "server": {
                "environment": {"NULL9_MOVE_ROOTS": "/test/cert.pem", "LIVEKIT_URL": f"http://127.0.0.{place}:7880"},
                "volumes": ["./cert.pem:/test/cert.pem:ro", "./hosts:/etc/hosts:ro"],
            },
            "caddy": {"volumes": ["./cert.pem:/test/cert.pem:ro", "./cert.key:/test/cert.key:ro"]},
        }}))
        return machine

    def sees(self, other):
        """Where the server's name leads for this machine."""
        with (self.folder / "hosts").open("w") as hosts:
            hosts.write(f"127.0.0.1 localhost\n{other.address} {DOMAIN}\n")
        (self.folder / "hosts").chmod(0o644)

    def set_up(self, domain=DOMAIN):
        self("./setup.sh", domain, self.address)

    def door(self):
        """What people get at this machine: 401 from a server that is open, 0 if nobody answers."""
        said = run("curl", "-s", "--max-time", "8", "--noproxy", "*", "--cacert", self.folder / "cert.pem", "--resolve", f"{DOMAIN}:443:{self.address}",
                   f"https://{DOMAIN}/api/v1/servers", "-w", "\n%{http_code}", ok=False).stdout
        text, _, code = said.rpartition("\n")
        return int(code), text

    def is_open(self):
        return self.door()[0] == 401

    def move(self, *command, typed="", ok=True, **options):
        return self("./move.sh", *command, input="".join(f"{line}\n" for line in typed), ok=ok, **options)

    def refuses(self, what, why, *command, typed=()):
        done = self.move(*command, typed=typed, ok=False)
        check(what, done.returncode == 1 and why in done.stderr, done.stdout + done.stderr)
        return done

    def cut(self, words, *command, typed=()):
        """The same, but the power of this machine goes out once Docker did what has these words."""
        tools = self.folder.parent / "tools"
        tools.mkdir(exist_ok=True)
        (tools / "docker").write_text(DOCKER.replace("{real}", shutil.which("docker")))
        (tools / "docker").chmod(0o755)
        note = tools / "running"
        note.unlink(missing_ok=True)
        env = {**self.env, "PATH": f"{tools}:{os.environ['PATH']}", "CUT_AFTER": words, "CUT_NOTE": str(note)}
        done = subprocess.run(["./move.sh" if command[0] != "remove" else "./spare.sh", *map(str, command)], cwd=self.folder, env=env, text=True,
                              input="".join(f"{line}\n" for line in typed), capture_output=True, start_new_session=True, timeout=600)
        if done.returncode != -9:
            sys.exit(f"FAIL: the power did not go out after {words}: {done.stdout}{done.stderr}")
        # The power is back. Docker starts again what ran, and nothing that was stopped before.
        for container in note.read_text().split():
            run("docker", "start", container, ok=False)
        print(f"    the power went out after: {words}", flush=True)


def check_in(said):
    found = re.findall(r"^    ([0-9a-f]{4}(?: [0-9a-f]{4}){7})$", said, re.M)
    if len(found) != 1:
        sys.exit(f"FAIL: there is no check, or more than one: {said}")
    return found[0]


def check_of(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()[:32]


def receive(new):
    said = new.move("receive").stdout
    request = new.folder / "move-request"
    shown = check_in(said)
    check("the new machine shows the check of its request", shown.replace(" ", "") == check_of(request), said)
    check("the key is only for root", (new.folder / "move/key").stat().st_mode & 0o777 == 0o600 and
          (new.folder / "move/key").stat().st_uid == 0)
    return request, shown


def pack(old, request, shown, disk):
    said = old.move("pack", request, disk, typed=(shown, DOMAIN)).stdout
    return packed(old, disk, said)


def packed(old, disk, said):
    file = max(disk.glob("*.age"))
    shown = check_in(said)
    check("the locked file is there, and only that", shown.replace(" ", "") == check_of(file) and
          not list(disk.glob("*.part")), list(disk.iterdir()))
    check("[9] nothing unlocked is left", not (old.folder / "move/packing").exists())
    code, text = old.door()
    check("the old server says that it moved", code == 503 and "This server moved to another machine." in text, (code, text))
    return file, shown


def remake(new, file, disk, change):
    """The same file with something else in it, locked for the same machine by someone who knew its key."""
    age, = (new.folder / "move").glob("age-v*/age")
    key = new.folder / "move/key"
    plain = subprocess.run([age, "-d", "-i", key, file], capture_output=True, check=True).stdout
    parts = []
    with tarfile.open(fileobj=io.BytesIO(plain)) as tar:
        for entry in tar:
            parts.append((entry, tar.extractfile(entry).read()))
    parts = change(parts)
    made = io.BytesIO()
    with tarfile.open(fileobj=made, mode="w", format=tarfile.GNU_FORMAT) as tar:
        for entry, content in parts:
            entry.size = len(content)
            tar.addfile(entry, io.BytesIO(content))
    recipient = run(f"{age}-keygen", "-y", key).stdout.strip()
    out = disk / "changed.age"
    subprocess.run([age, "-r", recipient, "-o", out], input=made.getvalue(), check=True)
    return out


def only_zeros_last(new, file):
    """The same file with a longer end, so that the last block that age locks holds nothing else."""
    age, = (new.folder / "move").glob("age-v*/age")
    key = new.folder / "move/key"
    plain = subprocess.run([age, "-d", "-i", key, file], capture_output=True, check=True).stdout
    recipient = run(f"{age}-keygen", "-y", key).stdout.strip()
    plain += bytes(-len(plain) % 65536 + 1000)
    return subprocess.run([age, "-r", recipient], input=plain, capture_output=True, check=True).stdout


def noted(**changes):
    def change(parts):
        for index, (entry, content) in enumerate(parts):
            if entry.name == "note":
                text = content.decode()
                for name, value in changes.items():
                    text = re.sub(rf"(?m)^{name}=.*$", f"{name}={value}", text)
                parts[index] = entry, text.encode()
        return parts
    return change


def with_entry(name, kind=tarfile.REGTYPE, link=""):
    def change(parts):
        entry = tarfile.TarInfo(name)
        entry.type, entry.linkname = kind, link
        return [*parts, (entry, b"")]
    return change


def bad_files(new, file, shown, disk):
    """[2] and [7]"""
    other = "0000 " * 7 + "0000"
    new.refuses("[2] another check opens nothing", "another check", "open", file, typed=(other,))
    content = bytearray(file.read_bytes())
    content[len(content) // 2] ^= 1
    changed = disk / "changed.age"
    changed.write_bytes(content)
    new.refuses("[2] a file with one changed bit is refused", "another check", "open", changed, typed=(shown,))
    new.refuses("[2] also if someone types its check", "the file is damaged", "open", changed, typed=(check_of(changed),))
    changed.write_bytes(file.read_bytes()[:-2000])
    new.refuses("[2] and one that was cut off", "another check", "open", changed, typed=(shown,))
    new.refuses("[2] also with its check", "the file is damaged", "open", changed, typed=(check_of(changed),))
    changed.write_bytes(only_zeros_last(new, file)[:-500])
    new.refuses("[2] also if only the empty end is missing", "the file is damaged", "open", changed, typed=(check_of(changed),))
    now = int(time.time())
    for what, why, change in (
        ("[7] a file from the day before yesterday", "too old", noted(packed=now - 48 * 3600)),
        ("a file from tomorrow", "in the future", noted(packed=now + 90000)),
        ("a file that says it counts for a year", "not one that Null9 made", noted(hours=9000)),
        ("[7] a file from a newer Null9", "older than the server", noted(migration=99999)),
        ("a file for a server with another name", "setup.sh with that name", noted(domain="other.example.org")),
        ("a note with a command in it", "not one that Null9 made", noted(moved="1 $(touch /tmp/null9-was-here)")),
        ("a record for another number", "does not fit", noted(to="7")),
        ("a path out of the folder", "does not put there", with_entry("files/ab/../../../evil")),
        ("a link", "does not put there", with_entry("files/ab/00000000-0000-0000-0000-0000000000ab", tarfile.SYMTYPE, "/etc/passwd")),
        ("a second note", "twice", with_entry("note")),
        ("a file that is not in the list", "not complete", with_entry("files/ab/00000000-0000-0000-0000-0000000000ab")),
        ("a file without the database", "not complete", lambda parts: [part for part in parts if part[0].name != "database"]),
    ):
        made = remake(new, file, disk, change)
        new.refuses(f"{what} is refused", why, "open", made, typed=(check_of(made),))
    changed.unlink()
    check("[2] and nothing of it was put in place", not (new.folder / "spare/takeover/record").exists() and
          not (new.folder / "move/placing").exists() and not list((new.folder / "files").rglob("*-*")) and
          not Path("/tmp/null9-was-here").exists())


def at_most_one(*machines):
    """[3] and [5] However far it got."""
    time.sleep(2)
    found = [machine.is_open() for machine in machines]
    check("there are never two", sum(found) <= 1, found)
    return found


# What a host with a login service and an AI of their own has. The server only uses it once settings.env names them.
LOGIN = {"login-client-secret": "made up: $1 'x'\n", "login-ca.pem": "made up\n" * 700, "ai-key": "a made up key\n"}


def begin(old):
    """A server with a bit of everything."""
    old.set_up()
    old.compose("up", "-d", "--no-build", "--wait", "server", "database", "livekit", "caddy")
    test_spare.wait_for_server(old)
    ann = Person(old)
    code = (old.folder / "secrets/setup-code").read_text().strip()
    ann.token = ann.ask("POST", "/setup", {"code": code, "username": "ann", "password": PASSWORD})["token"]
    server = ann.ask("POST", "/servers", {"name": "Test"})["id"]
    channel = ann.ask("POST", f"/servers/{server}/channels", {"name": "files", "kind": "text"})["id"]
    calls = ann.ask("POST", f"/servers/{server}/channels", {"name": "calls", "kind": "voice"})["id"]
    ann.app = ann.ask("POST", "/me/two-factor", {"password": PASSWORD})["key"]
    ann.ask("POST", "/me/two-factor/confirm", {"code": code_from(ann.app)})
    ann.file, _ = ann.share(channel, b"soon on another machine\n")
    # One that only a report still holds.
    kept = old.folder / "files/kept"
    kept.mkdir(exist_ok=True)
    (kept / "00000000-0000-4000-8000-0000000000ab").write_bytes(b"kept\n")
    run("chown", "-R", "--reference", old.folder / "secrets/livekit-keys.yaml", kept)
    with (old.folder / "settings.env").open("a") as settings:
        settings.write("NULL9_HOST_NAME=Ann\nNULL9_PRIVACY_URL=https://192.168.7.7/privacy\n")
    for name, text in LOGIN.items():
        (old.folder / "secrets" / name).write_text(text)
    old.compose("up", "-d", "--no-build", "--wait", "server")
    old.sql(f"INSERT INTO call_groups (channel_id, state) VALUES ('{calls}', '\\x01'); "
            "INSERT INTO conversations (id, kind, last_number) VALUES (gen_random_uuid(), 'own', 7); "
            "INSERT INTO direct_devices (session_id, user_id, device_key) SELECT id, user_id, sha256(id::text::bytea) FROM sessions")
    ann.channel, ann.server = channel, server
    return ann


def everything_is_there(ann, machine, message):
    person = ann.at(machine)
    check("[1] nobody signs in again", person.ask("GET", "/servers")[0]["name"] == "Test")
    check("[1] messages are there", has(machine, message))
    found = machine.folder / "files" / ann.file[-2:] / ann.file
    check("[1] shared files too, for nobody else on the machine", found.read_bytes() == b"soon on another machine\n" and
          (found.stat().st_mode & 0o777, found.stat().st_uid) == (0o600, 65532), found.stat())
    kept = machine.folder / "files/kept/00000000-0000-4000-8000-0000000000ab"
    check("also those that only a report holds", kept.read_bytes() == b"kept\n")
    said = machine.sql("SELECT (SELECT count(*) FROM call_groups) || ' ' || (SELECT count(*) FROM direct_devices) || ' ' || "
                       "(SELECT max(last_number) FROM conversations)")
    check("[1] private messages go on, and nobody is in an old call", said == "0 1 7", said)
    machine.sql("UPDATE two_factor SET last_step = 0")
    body = {"username": "ann", "password": PASSWORD, "code": code_from(ann.app)}
    check("[1] authenticator apps work", person.ask("POST", "/sign-in", body)["token"])
    for name, text in LOGIN.items():
        there = machine.folder / "secrets" / name
        check(f"{name} for the login service came along", there.read_text() == text and there.stat().st_uid == 65532)
    check("the settings came along", person.ask("GET", "/about")["host_name"] == "Ann")


def stays_off(old, backup):
    """[4] Whatever someone does with the old machine."""
    old.compose("up", "-d", "--no-build")
    check("[4] it stays shut when all is started by hand", not old.is_open() and not serves(old))
    old("./restore.sh", backup, timeout=300)
    check("[4] and after a backup is restored", not old.is_open() and not serves(old))
    old.set_up()
    old.compose("up", "-d", "--no-build", "--force-recreate")
    wait_for("[4] and after setup.sh and new containers, as in an update", lambda: old.door()[0] == 503)
    settings = {name: (old.folder / name).read_text() for name in (".env", "spare/settings")}
    (old.folder / "spare/settings").unlink()
    old.set_up()
    old.compose("up", "-d", "--no-build", "--remove-orphans")
    time.sleep(8)
    logs = old.compose("logs", "--tail", "20", "server").stdout
    check("[4] without its settings, it does not even start", not old.is_open() and not serves(old) and
          "Set NULL9_MACHINE_NUMBER" in logs, logs)
    for name, text in settings.items():
        (old.folder / name).write_text(text)
    old.compose("up", "-d", "--no-build")
    wait_for("and with them, it says again that it moved", lambda: old.door()[0] == 503)


def word_of(old):
    said = old.move("status").stdout
    return re.search(r"^    ([0-9a-f]{4}-[0-9a-f]{4})$", said, re.M)[1]


def wipe(machine):
    """As new, for the next round."""
    machine.compose("--profile", "backups", "down", "--volumes", "--remove-orphans")
    for name in (*test_spare.LEFT, "settings.env", "settings.env.before-move", "move-request"):
        path = machine.folder / name
        shutil.rmtree(path) if path.is_dir() else path.unlink(missing_ok=True)


def lists_are_whole():
    """[10] Whoever adds a key has to say whether it goes along."""
    parts = DEPLOY / "spare-parts.sh"
    copied, own = (run("sh", parts, name).stdout.split() for name in ("moved-keys", "own-keys"))
    check("a move takes all that a spare gets", {*run("sh", parts, "copied-keys").stdout.split()} <= {*copied})
    made = re.findall(r"> secrets/(?!new-)([a-z-]+)|mv secrets/new-\S+ secrets/([a-z.-]+)", (DEPLOY / "setup.sh").read_text())
    made = {name for pair in made for name in pair if name}
    used = {name for file in DEPLOY.glob("compose*.yaml") for name in re.findall(r"\./secrets/([a-z0-9.-]+)", file.read_text())}
    check("each key is in one of the two lists", made | used <= {*copied, *own} and not {*copied} & {*own} and len(made) > 4,
          (made | used, copied, own))
    return copied, own


def first_round(old, new, ann, disk):
    """Mistakes, and a server that is turned on again."""
    new.set_up("other.example.org")
    request, shown = receive(new)
    old.refuses("pack refuses a machine that is set up for another name", "set up as other.example.org", "pack", request, disk, typed=(shown,))
    new.move("cancel")
    new.set_up()
    request, shown = receive(new)
    check("asking again shows the same", receive(new)[1] == shown)
    done = old.refuses("[2] another check packs nothing", "another check", "pack", request, disk, typed=("1234 " * 8,))
    check("and the right one is not shown", shown not in done.stdout + done.stderr)
    swapped = disk / "request"
    swapped.write_text(request.read_text().replace("age1pq1", "age1pq1q"))
    old.refuses("[2] a request with another key is refused", "another check", "pack", swapped, disk, typed=(shown,))
    small = disk / "small"
    small.mkdir()
    run("mount", "-t", "tmpfs", "-o", "size=1m", "null9-test", small)
    try:
        old.refuses("[9] too little room is noticed before anything stops", "MB free", "pack", request, small, typed=(shown,))
    finally:
        run("umount", small)
    done = old.refuses("without the server's name, nothing happens", "Nothing was changed", "pack", request, disk, typed=(shown, "yes"))
    check("settings with an address nearby are named, without it", "NULL9_PRIVACY_URL" in done.stdout and "192.168" not in done.stdout, done.stdout)
    check("and the server never stopped", old.is_open() and not (old.folder / "spare/settings").exists())

    # A server that would not look at a record.
    override = old.folder / "compose.override.yaml"
    right = override.read_text()
    override.write_text(right.replace('"NULL9_MOVE_ROOTS"', '"NULL9_MACHINE_NUMBER": "", "NULL9_MOVE_ROOTS"'))
    old.refuses("[4] a server that doesn't look at a record is not moved", "does not say that it is in charge", "pack", request, disk,
                typed=(shown, DOMAIN))
    override.write_text(right)
    wait_for("[4] and goes on", old.is_open)
    old.compose("up", "-d", "--no-build")
    check("without a file", not list(disk.glob("*.age*")))

    for words in ("sign-move", "pg_dump -U null9 -Fc"):
        old.cut(words, "pack", request, disk, typed=(shown, DOMAIN))
        check("[3] no file is left that someone could use", not list(disk.glob("*.age")))
        at_most_one(old, new)
        old.compose("up", "-d", "--no-build")
        wait_for("[3] and the old server can go on", old.is_open)
    for words in ("keep-record", "up -d --no-build database server caddy"):
        old.cut(words, "pack", request, disk, typed=(shown, DOMAIN))
        check("[3] no file is left that someone could use", not list(disk.glob("*.age")))
        check("[3] the old server is off from here on", at_most_one(old, new) == [False, False])
        said = old.move("undo", typed=("never",)).stdout
        check("it can be turned on again", "on again" in said and not list(disk.glob("*.part")), said)
        wait_for("and people get in", old.is_open)
    old.cut("keep-record", "pack", request, disk, typed=(shown, DOMAIN))
    file, _ = packed(old, disk, old.move("pack").stdout)
    return file, shown


def undone(old, new, file, disk):
    """[5] Undoing before the new door opens, at different moments."""
    right = check_of(file)
    check("a server that moved says so", "OFF" in old.move("status").stdout)
    old.move("undo", typed=("never",))
    wait_for("[5] the old server goes on", old.is_open)
    new.refuses("[5] and the file is worthless", "turned on again", "open", file, typed=(right,))
    new.move("cancel")

    for name_leads_to_new in (False, True):
        request, shown = receive(new)
        file.unlink()
        file, shown = pack(old, request, shown, disk)
        new.refuses("the door stays shut without a yes", "the door stays shut", "open", file, typed=(shown, "no"))
        check("[3] nobody is served meanwhile", at_most_one(old, new) == [False, False])
        for machine in (old, new):
            machine.sees(new if name_leads_to_new else old)
        new.compose("restart", "server")
        time.sleep(8)
        check("[5] also after a restart", not serves(new))
        old.move("undo", typed=("never",))
        wait_for("[5] the old server goes on", old.is_open)
        new.refuses("[5] and the new one stays shut", "turned on again", "open", typed=("yes",))
        check("[5] there is one", at_most_one(old, new) == [True, False])
        new.move("cancel", typed=("yes",))
        check("everything of it is gone", not (new.folder / "spare/takeover/record").exists() and not (new.folder / "move").exists() and
              not list((new.folder / "files").rglob("*-*")), list(new.folder.iterdir()))
    for machine in (old, new):
        machine.sees(old)


def without_the_old_one(old, new, ann, disk):
    """[5] and [6]"""
    request, shown = receive(new)
    file, shown = pack(old, request, shown, disk)
    word = word_of(old)
    old.compose("stop")
    on = word[::-1]
    new.refuses("[5] the wrong word opens nothing", "not the word", "open", file, typed=(shown, "yes", on))
    check("[5] the door is shut", not serves(new))
    new.refuses("[5] and saying nothing neither", "not the word", "open", typed=("yes", ""))
    new.move("open", typed=("yes", "gone", "yes"))
    wait_for("[5] it opens if the old machine is gone", new.is_open)
    check("[8] the key is gone", not (new.folder / "move").exists() and not (new.folder / "move-request").exists())
    new.refuses("[7] a second opening is refused", "no key", "open", file, typed=(shown,))
    new.refuses("and so is giving up now", "nothing to cancel", "cancel")
    new.refuses("the new machine can't receive another server", "has a server already", "receive")

    # The old one was not gone.
    old.compose("start")
    wait_for("it says that it moved", lambda: old.door()[0] == 503)
    old.sees(new)
    old.refuses("[6] undo is refused while the new one answers", "the new server answers", "undo", typed=("lost",))
    old.sees(old)
    lost = write(ann.at(new), ann.channel, "only on the new one")
    old.refuses("undo needs one of two words", "nothing was changed", "undo", typed=("yes",))
    old.move("undo", typed=("lost",))
    wait_for("[6] if the host insists, the new one hears of it and shuts", lambda: not serves(new) and new.door()[0] == 503)
    check("[6] so exactly one is left", at_most_one(old, new) == [True, False])
    said = old.sql("SELECT (SELECT count(*) FROM sessions) || ' ' || (SELECT count(*) FROM direct_devices)")
    check("[6] without old sign-ins and private groups, and without what was written since", said == "0 0" and not has(old, lost), said)
    body = {"username": "ann", "password": PASSWORD, "code": code_from(ann.app)}
    old.sql("UPDATE two_factor SET last_step = 0")
    ann.token = ann.ask("POST", "/sign-in", body)["token"]
    old.sql("INSERT INTO direct_devices (session_id, user_id, device_key) SELECT id, user_id, sha256(id::text::bytea) FROM sessions; "
            "UPDATE conversations SET last_number = 7")
    file.unlink()
    wipe(new)
    new.set_up()


def for_good(old, new, ann, disk):
    """[3] The move itself, with the power going out on the new machine again and again."""
    message = write(ann, ann.channel, "before the move")
    old.compose("exec", "-T", "database", "sh", "-c", "pg_dump -U null9 -Fc null9 > /dev/null")
    backup = disk / "by-hand.backup"
    with backup.open("w") as out:
        subprocess.run(["docker", "compose", "exec", "-T", "database", "pg_dump", "-U", "null9", "-Fc", "null9"], cwd=old.folder,
                       env=old.env, stdout=out, check=True, stdin=subprocess.DEVNULL)
    groups = "INSERT INTO call_groups (channel_id, state) SELECT id, '\\x01' FROM channels WHERE kind = 'voice' ON CONFLICT DO NOTHING"
    old.sql(groups)
    new("sh", "-c", "echo NULL9_HOST_NAME=Nobody > settings.env")
    request, shown = receive(new)
    file, shown = pack(old, request, shown, disk)
    own = {name: (new.folder / "secrets" / name).read_text() for name in
           ("call-signing-key", "livekit-keys.yaml", "livekit-api-key", "livekit-api-secret", "setup-code")}
    key = (new.folder / "move/key").read_text().split("\n")[-2]
    bad_files(new, file, shown, disk)
    stays_off(old, backup)

    for words in ("who-answers", "server arrive", "pg_restore -U null9", "ALTER DATABASE null9_restored", "setval("):
        new.cut(words, "open", file, typed=(shown,))
        check("[3] nobody is served", at_most_one(old, new) == [False, False])
    new.cut("up -d --no-build database livekit server", "open", file, typed=(shown, "yes"))
    time.sleep(8)
    check("[3] the door stays shut when Docker starts the server again", at_most_one(old, new) == [False, False] and not serves(new))
    new.cut("open-door", "open", typed=("yes",))
    check("[3] there is never more than one", at_most_one(old, new)[0] is False)
    said = new.move("open").stdout
    check("it opens", "is open. Left for you" in said, said)
    wait_for("and people get in", new.is_open)
    for machine in (old, new):
        machine.sees(new)
    everything_is_there(ann, new, message)
    last = ann.at(new).ask("GET", "/machines/last-takeover")["takeover"]
    check("apps can say that the server moved, and when", last["moved"] and last["planned"] and last["copied_until"], last)
    for name, before in own.items():
        check(f"the new machine keeps its own {name}", (new.folder / "secrets" / name).read_text() == before and
              (old.folder / "secrets" / name).read_text() != before)
    check("[8] the key is gone", not (new.folder / "move").exists() and not (new.folder / "move-request").exists())
    check("its settings from before are kept aside", (new.folder / "settings.env.before-move").read_text() == "NULL9_HOST_NAME=Nobody\n")
    person = ann.at(new)
    check("[9] the old machine is no spare", person.ask("GET", "/about")["spares"] == 0)
    listed = person.ask("GET", "/machines")
    check("[9] and members don't learn where it is", old.address not in json.dumps(listed) and
          all(machine["address"] == f"https://{DOMAIN}" for machine in listed["machines"]), listed)
    return file, key


def a_spare_comes_and_goes(old, new, third, ann):
    """[9] The server that moved gets a spare, and loses it again."""
    third.set_up()
    test_spare.join(new, third)
    check("[9] with a spare, the server goes on", new.is_open() and ann.at(new).ask("GET", "/about")["spares"] == 1)
    wait_for("the spare says that it waits", lambda: Person(third).ask("GET", "/takeover")["state"] == "waiting")
    request = third.folder / "request"
    request.write_text(f"null9-move-request-1\nkey=age1pq1{'q' * 1950}\ndomain={DOMAIN}\nmigration=99999\n")
    new.refuses("[9] a server with a spare is not moved", "has a spare", "pack", request, third.folder, typed=(check_of(request),))
    check("[9] and nothing stopped", new.is_open())
    number = next(machine["number"] for machine in ann.at(new).ask("GET", "/machines")["machines"] if machine["address"].startswith("https://spare"))
    record, keys = (new.folder / "spare/takeover/record").read_text(), (new.folder / "secrets/spare-key").read_text()
    for words in ("pg_drop_replication_slot", "reseal-two-factor", "sign-record-again", "DROP ROLE", "--remove-orphans"):
        # The last but one runs in psql, which gets that by its input.
        new.cut({"pg_drop_replication_slot": "number="}.get(words, words), "remove", str(number), typed=("yes", ""))
        new.compose("up", "-d", "--no-build")
        wait_for("[9] the server opens its door again", new.is_open)
    said = new("./spare.sh", "remove", str(number), input="yes\n\n").stdout
    check("[9] in the end the spare is gone", "no spares now" in said and not (new.folder / "spare/removing").exists(), said)
    new.compose("restart")
    wait_for("[9] and the server still opens after a restart", new.is_open)
    check("[9] the record is signed with a new key", (new.folder / "spare/takeover/record").read_text() != record and
          (new.folder / "secrets/spare-key").read_text() != keys)
    networks = run("docker", "inspect", "--format", "{{.HostConfig.NetworkMode}}", f"{NEW}-database-1").stdout.strip()
    check("the database has no network again", networks == "none", networks)
    check("[9] a record with the key from before counts for nothing",
          test_spare.refusal(Person(new), "POST", "/takeover/record", {"record": record})[0] in (400, 422))
    wipe(third)


def once_more(new, third, ann, disk):
    """[9] To a third machine."""
    third.set_up()
    third.sees(new)
    message = write(ann.at(new), ann.channel, "before the second move")
    request, shown = receive(third)
    file, shown = pack(new, request, shown, disk)
    third.move("open", file, typed=(shown, "yes"))
    for machine in (new, third):
        machine.sees(third)
    wait_for("[9] a server that moved can move once more", third.is_open)
    check("and it has everything", has(third, message))
    numbers = [(machine["number"], machine.get("moved", False)) for machine in ann.at(third).ask("GET", "/machines")["machines"]]
    check("no number is used twice", len({number for number, _ in numbers}) == len(numbers) and
          [moved for _, moved in numbers].count(False) == 1, numbers)
    return file


def erased(old, new):
    old.sees(old)
    old.refuses("nothing is erased unless the new server answers", "nothing is erased", "erase", typed=(DOMAIN,))
    old.sees(new)
    old.refuses("or without the server's name", "Nothing was changed", "erase", typed=("yes",))
    # As with game-servers.sh, whose project is not that of the server.
    helper = f"{old.project}-game-servers"
    (old.folder / "game-servers.conf").write_text("[ours]\nname = Ours\nask = minecraft 192.0.2.7:25565\n")
    run("docker", "create", "--label", f"com.docker.compose.project={helper}", BUILT)
    old.cut("volume ls -q", "erase", typed=(DOMAIN,))
    said = old.move("erase").stdout
    left = [name for name in (*test_spare.LEFT, "settings.env") if (old.folder / name).exists() and name != "spare"]
    docker = run("docker", "ps", "-aq", "--filter", f"label=com.docker.compose.project={old.project}").stdout + \
        run("docker", "ps", "-aq", "--filter", f"label=com.docker.compose.project={helper}").stdout + \
        run("docker", "volume", "ls", "-q", "--filter", f"label=com.docker.compose.project={old.project}").stdout
    check("the old machine is erased, also if that was cut short", not left and not docker and "could not reach" in said, (left, docker, said))
    check("and the new server is not touched", new.is_open())


def nothing_leaks(machines, said, file, key, disk):
    """[10]"""
    logs = "".join(machine.compose("logs").stdout for machine in machines) + said
    secrets = [key, PASSWORD, "before the move", "soon on another machine", LOGIN["login-client-secret"].strip(), LOGIN["ai-key"].strip()]
    for machine in machines:
        secrets += [(machine.folder / "secrets" / name).read_text().strip() for name in ("two-factor-key", "spare-key", "call-signing-key")
                    if (machine.folder / "secrets" / name).exists()]
    check("[10] no key, message or password is in the logs", not [secret for secret in secrets if secret in logs])
    content = file.read_bytes()
    check("[10] nor in the locked file", not [secret for secret in secrets if secret.encode() in content] and b"null9-move-1" not in content)
    check("nothing else is on the disk that someone carries", sorted(path.suffix for path in disk.iterdir() if path.name not in ("small", "request")) ==
          [".age", ".age", ".backup"], list(disk.iterdir()))


def main_test(work):
    lists_are_whole()
    test_spare.make_image(BUILT)
    run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "9", "-subj", f"/CN={DOMAIN}",
        "-addext", f"subjectAltName=DNS:{DOMAIN}", "-addext", "basicConstraints=critical,CA:FALSE", "-keyout", work / "cert.key", "-out", work / "cert.pem")
    disk = work / "disk"
    disk.mkdir()
    test_spare.make_private_network()
    old, new, third = (Mover.made(work, *names) for names in (("old", OLD, 2), ("new", NEW, 3), ("third", THIRD, 1)))
    new.sees(old)
    ann = begin(old)
    check("the server answers at its name", old.is_open())
    file, _ = first_round(old, new, ann, disk)
    undone(old, new, file, disk)
    for left in disk.glob("*.age"):
        left.unlink()
    without_the_old_one(old, new, ann, disk)
    file, key = for_good(old, new, ann, disk)
    said = old.compose("logs").stdout
    erased(old, new)
    a_spare_comes_and_goes(old, new, third, ann)
    once_more(new, third, ann, disk)
    nothing_leaks((new, third), said, file, key, disk)


def machines_in(work):
    for name, project in (("old", OLD), ("new", NEW), ("third", THIRD)):
        if (work / name / "deploy/.env").exists():
            yield Machine(work / name / "deploy", project)


def clean_up(work):
    for project in (OLD, NEW, THIRD):
        for kind, remove in (("ps -aq", "rm -f -v"), ("volume ls -q", "volume rm"), ("network ls -q", "network rm")):
            found = run("docker", *kind.split(), "--filter", f"label=com.docker.compose.project={project}").stdout.split()
            if found:
                run("docker", *remove.split(), *found, ok=False)
    run("docker", "image", "rm", BUILT, *(f"{project}-server" for project in (OLD, NEW, THIRD)), ok=False)
    test_spare.network_tool("link", "del", test_spare.INTERFACE, ok=False)
    run("umount", work / "disk/small", ok=False)


if __name__ == "__main__":
    if os.geteuid():
        sys.exit("Error: run this as root. move.sh needs it.")
    if run("docker", "ps", "-q", "--filter", "label=com.docker.compose.project=null9").stdout:
        sys.exit("Error: a Null9 server is running on this machine. Stop it first.")
    with tempfile.TemporaryDirectory() as temporary:
        # The containers' own user has to get to the folders in there.
        Path(temporary).chmod(0o755)
        try:
            main_test(Path(temporary))
        except SystemExit:
            for machine in machines_in(Path(temporary)):
                print(f"--- {machine.project}", machine.compose("logs", "--tail", "30", ok=False).stdout, flush=True)
            raise
        finally:
            clean_up(Path(temporary))
    print("All good.")
