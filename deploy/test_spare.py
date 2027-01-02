"""Keeps a copy of a throwaway server on a second one, and tries what must not work.

  python3 -I deploy/test_spare.py

All run on this machine, and meet only at private addresses that the test makes. Each has an
address inside the machine of its own in place of 127.0.0.1, so they don't see each other. It needs Docker 28, openssl, root and the ports that test.sh needs, and refuses to
run where a server is set up. The numbers in brackets are those in docs/spare-server.md.
"""

import base64
import hmac
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

DEPLOY = Path(__file__).resolve().parent
MAIN = "null9-test"
SPARE = "null9-spare-test"
AGAIN = "null9-again-test"
ADDRESS = "10.123.45.1"
INTERFACE = "null9-private"
# What setup.sh gets on the other machines.
PUBLIC = "203.0.113.5"
PASSWORD = "only for this test"
LEFT = ("secrets", "files", "nightly", "update", "spare", "move", "games", "game-servers.conf", ".env")
GHOSTUNNEL = re.search(r"image: (ghostunnel/\S+)", (DEPLOY / "compose.spare.yaml").read_text())[1]
POSTGRES = re.search(r"image: (postgres:\S+)", (DEPLOY / "compose.yaml").read_text())[1]
OUTSIDE = "null9-outside-test"


def run(*command, ok=True, **options):
    options = {"capture_output": True, "timeout": 300, **options}
    if "input" not in options and "stdin" not in options:
        options["stdin"] = subprocess.DEVNULL
    done = subprocess.run([str(part) for part in command], text=True, check=False, **options)
    if ok and done.returncode:
        sys.exit(f"FAIL: {' '.join(map(str, command))}\n{done.stdout or ''}{done.stderr or ''}")
    return done


def check(what, is_right, seen=""):
    if not is_right:
        sys.exit(f"FAIL: {what}. {seen}")
    print(f"ok: {what}", flush=True)


def wait_for(what, is_true, seconds=60):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if is_true():
            return check(what, True)
        time.sleep(0.5)
    return check(what, False, f"not within {seconds} seconds")


class Machine:
    """A folder like the one that a host has, and a project of its own in Docker."""

    def __init__(self, folder, project, place=1):
        self.folder, self.project, self.place = folder, project, place
        self.address = f"10.123.45.{place}"
        self.name = "localhost" if place == 1 else f"spare{place}.example.org"
        self.port = 18479 + place
        self.site = f"http://127.0.0.{place}:{self.port}/api/v1"
        self.env = {**os.environ, "COMPOSE_PROJECT_NAME": project, "NULL9_SPARE_KEEP": "64MB"}

    @classmethod
    def another(cls, folder, project, place, image=f"{MAIN}-server"):
        """Another machine with the same Null9. What would listen in the same place moves."""
        shutil.copytree(DEPLOY, folder, ignore=shutil.ignore_patterns(*LEFT, "backups", "compose.override.yaml"))
        for path in (folder / name for name in ("compose.yaml", "compose.spare.yaml", "Caddyfile", "livekit.yaml",
                                                "spare-parts.sh")):
            text = path.read_text().replace("127.0.0.1", f"127.0.0.{place}")
            # The tunnel program takes no other address for one inside the machine.
            text = text.replace(f"client --listen 127.0.0.{place}", f"client --unsafe-listen --listen 127.0.0.{place}")
            path.write_text(re.sub(r"(tcp_port|udp_port): (788\d|3478)$", rf"\1: {place}\2", text, flags=re.M))
        (folder / "settings.env").write_text(f"LIVEKIT_URL=http://127.0.0.{place}:7880\n")
        run("docker", "tag", image, f"{project}-server")
        return cls(folder, project, place)

    def set_up(self, domain="localhost"):
        self("./setup.sh", "--proxy-port", str(self.port), domain, PUBLIC)

    def __call__(self, *command, **options):
        command = self.as_root(command)
        return run(*command, cwd=self.folder, env=self.env, **options)

    def as_root(self, command):
        """test_updates.py runs as anyone, but spare.sh doesn't."""
        if os.geteuid() == 0 or command[0] not in ("./spare.sh", "./move.sh"):
            return command
        ours = [f"{name}={value}" for name, value in self.env.items() if name.startswith(("NULL9_", "COMPOSE_"))]
        return ["sudo", "-n", "env", *ours, *command]

    def compose(self, *command, **options):
        return self("docker", "compose", *command, **options)

    def sql(self, query, database="null9", user="postgres"):
        return self.compose("exec", "-T", "database", "psql", "-qAtX", "-U", user, "-d", database,
                            "-v", "ON_ERROR_STOP=1", "-c", query).stdout.strip()

    def start(self, *command, **options):
        """A command that waits for something, such as another machine."""
        self.env.update(options)
        command = self.as_root(command)
        for name in options:
            self.env.pop(name)
        return subprocess.Popen(command, cwd=self.folder, env={**self.env, **options}, text=True,
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def files(self):
        return {path.name for path in (self.folder / "files").glob("??/*")}

    def of_reports(self):
        return {path.name for path in (self.folder / "files/kept").glob("*")}


def code_of(waiting):
    said = ""
    for line in waiting.stdout:
        said += line
        if line.startswith("null9:"):
            return line
    sys.exit(f"FAIL: spare.sh showed no code: {said}")


def ended(waiting):
    said = waiting.communicate(timeout=120)[0]
    return waiting.returncode, said


def begin(main, *arguments, **options):
    """Asks for a code, as "add" or "renew" does."""
    waiting = main.start("./spare.sh", *arguments, **options)
    if arguments[0] == "add":
        answer(waiting, "yes")
    return waiting, code_of(waiting)


def answer(waiting, text):
    waiting.stdin.write(text + "\n")
    waiting.stdin.flush()


def fingerprint_of(waiting):
    for line in waiting.stdout:
        if re.fullmatch("    [0-9a-f]{4}( [0-9a-f]{4}){7}\n", line):
            return line
    sys.exit("FAIL: spare.sh showed no fingerprint")


def use(spare, code):
    joining = spare.start("./spare.sh", "join", spare.name, spare.address)
    answer(joining, code.strip())
    return joining, fingerprint_of(joining)


def join(main, spare):
    """The whole way from the code to a fresh copy."""
    waiting, code = begin(main, "add", main.address)
    joining, shown = use(spare, code)
    check("both machines show the same fingerprint", fingerprint_of(waiting) == shown)
    so_far = (spare.folder / "spare/joining/answer").read_text()
    check("nothing goes out before a yes", not so_far.replace("wait\n", ""), so_far)
    joined = spare.folder / "spare/joining"
    old = run("openssl", "s_client", "-connect", f"{main.address}:7887", "-tls1_2", "-cert", joined / "certificate",
              "-key", joined / "key", ok=False, timeout=10, input="").stderr
    check("TLS 1.2 is refused on port 7887", "alert protocol version" in old, old)
    answer(waiting, "yes")
    (result, said), (copied, more) = ended(waiting), ended(joining)
    check("a spare joins", (result, copied) == (0, 0) and "follows machine" in more, said + more)


def make_private_network():
    network_tool("link", "add", INTERFACE, "type", "bridge")
    for place in (1, 2, 3):
        network_tool("addr", "add", f"10.123.45.{place}/32", "dev", INTERFACE)
    network_tool("link", "set", INTERFACE, "up")


class Person:
    def __init__(self, machine, token=None):
        self.machine, self.token = machine, token

    def at(self, machine):
        return Person(machine, self.token)

    def ask(self, method, path, body=None):
        raw = isinstance(body, bytes)
        request = urllib.request.Request(self.machine.site + path, method=method, data=body if raw else body and json.dumps(body).encode())
        request.add_header("Content-Type", "application/octet-stream" if raw else "application/json")
        if self.token:
            request.add_header("Authorization", f"Bearer {self.token}")
        with urllib.request.urlopen(request, timeout=10) as answer:
            return json.loads(answer.read() or "null")

    def share(self, channel, content):
        file = self.ask("POST", f"/channels/{channel}/files", {"name": "a.txt", "size": len(content)})["id"]
        self.ask("PUT", f"/files/{file}/content", content)
        message = self.ask("POST", f"/channels/{channel}/messages", {"nonce": str(uuid.uuid4()), "file_ids": [file]})
        return file, message["id"]


def serves(machine):
    """Whether it is open for everyone, and not only waits."""
    try:
        Person(machine).ask("GET", "/servers")
    except urllib.error.HTTPError as error:
        # That one comes from the server itself, which wants a sign-in.
        return error.code == 401
    except (urllib.error.URLError, ConnectionError, TimeoutError):
        return False


def wait_for_server(machine, what="the server answers", seconds=60):
    wait_for(what, lambda: serves(machine), seconds)


def network_tool(*command, ok=True):
    return run("docker", "run", "--rm", "--network", "host", "--cap-add", "NET_ADMIN", "--entrypoint", "ip",
               GHOSTUNNEL, *command, ok=ok).stdout


def certificate(folder, name):
    run("openssl", "req", "-x509", "-newkey", "ed25519", "-nodes", "-days", "9", "-subj", "/CN=null9",
        "-keyout", folder / f"{name}.key", "-out", folder / f"{name}.pem")
    (folder / f"{name}.key").chmod(0o644)


def listening():
    """Every address and port that something on this machine listens on, without IPv6."""
    found = set()
    for line in Path("/proc/net/tcp").read_text().splitlines()[1:]:
        local, state = line.split()[1], line.split()[3]
        if state == "0A":
            address, port = local.split(":")
            found.add((".".join(str(part) for part in reversed(bytes.fromhex(address))), int(port, 16)))
    return found


BEFORE = listening()


def attack(main, spare, work):
    """[6] What others in the private network can do, and a spare that turned bad."""
    certificate(work, "stranger")
    noted = spare.folder / "spare/tunnel"

    def tls(*arguments, port=7885):
        done = run("openssl", "s_client", "-ign_eof", "-connect", f"{ADDRESS}:{port}", *arguments, ok=False, timeout=10,
                   input="GET / HTTP/1.0\r\n\r\n")
        return done.stdout + done.stderr

    # The other way round first, to know that a failure below means something.
    good = ("-cert", noted / "cert.pem", "-key", noted / "key.pem")
    listing = tls("-tls1_3", "-quiet", *good, port=7886)
    check("[6] the noted certificate gets an answer", "HTTP/1.0 404" in listing, listing)
    for port in (7885, 7886, 7888):
        for what, arguments in (
            ("without a certificate", ("-tls1_3",)),
            ("with a stranger's certificate", ("-tls1_3", "-cert", work / "stranger.pem", "-key", work / "stranger.key")),
            ("with TLS 1.2", ("-tls1_2", *good)),
        ):
            said = tls(*arguments, port=port)
            reason = "alert protocol version" if "1.2" in what else "alert"
            check(f"[6] nobody comes in {what} on port {port}", reason in said and "HTTP/" not in said, said)

    password = (spare.folder / "spare/password").read_text()
    network = f"{SPARE}_copying"

    def sign_in(user, how, secret, query="SELECT 1"):
        done = run("docker", "run", "--rm", "--network", network, "-e", f"PGPASSWORD={secret}", "-e", "PGCONNECT_TIMEOUT=5",
                   POSTGRES, "psql", "-qAtX", f"host=spare-way port=7885 user={user} {how}", "-c", query, ok=False)
        return done.returncode, (done.stdout + done.stderr).strip()

    copier = "null9_copy_4"
    result, said = sign_in(copier, "replication=true", password, "IDENTIFY_SYSTEM")
    check("[6] a noted spare can copy", result == 0, said)
    before = main.sql("SELECT count(*) FROM users"), main.sql("SELECT rolname FROM pg_roles ORDER BY 1")
    tries = [(user, how, secret) for secret in ("", password)
             for user, how in (("null9", "dbname=null9"), ("postgres", "dbname=postgres"), (copier, "dbname=null9"),
                               (copier, "dbname=spares"), ("postgres", "replication=true"),
                               ("null9", "replication=true"), (copier, "dbname=null9 replication=database"))]
    tries += [(copier, "replication=true", ""), (copier, "replication=true", "wrong")]
    for user, how, secret in tries:
        result, said = sign_in(user, how, secret, "IDENTIFY_SYSTEM" if "replication" in how else "SELECT 1")
        # With the right password too, there is no rule for anything else.
        refused = "no pg_hba.conf entry" if secret == password else "password authentication failed|no password supplied|no pg_hba"
        refused = re.search(refused, said)
        if result == 0 or not refused:
            sys.exit(f"FAIL: [6] {user} came in with {how}: {said}")
    check("[6] but it can sign in to no database, as nobody", True)
    for query in ("SELECT * FROM users", "DROP TABLE users", "BASE_BACKUP (TARGET 'server', TARGET_DETAIL '/tmp/x')"):
        result, said = sign_in(copier, "replication=true", password, query)
        if result == 0:
            sys.exit(f"FAIL: [6] while copying, this worked: {query}: {said}")
    check("[6] it can run no queries and make the main write no files", before == (
        main.sql("SELECT count(*) FROM users"), main.sql("SELECT rolname FROM pg_roles ORDER BY 1")))
    sign_in(copier, "replication=true", password, "CREATE_REPLICATION_SLOT other PHYSICAL RESERVE_WAL")
    wait_for("a place that belongs to no spare goes again",
             lambda: main.sql("SELECT count(*) FROM pg_replication_slots WHERE slot_name = 'other'") == "0")

    file = min(main.files())
    kept = (DEPLOY / "files" / file[-2:] / file).read_bytes()
    for method in ("PUT", "DELETE", "POST"):
        said = run("docker", "run", "--rm", "--network", f"{SPARE}_sharing", "--entrypoint", "sh", GHOSTUNNEL, "-c",
                   f"curl -s -o /dev/null -w '%{{http_code}}' -X {method} "
                   f"http://spare-files-way:7886/{file[-2:]}/{file}").stdout
        check(f"[6] files can't be changed with {method}", said == "405" and
              (DEPLOY / "files" / file[-2:] / file).read_bytes() == kept, said)
    said = run("docker", "run", "--rm", "--network", f"{SPARE}_sharing", "--entrypoint", "sh", GHOSTUNNEL, "-c",
               "curl -s --path-as-is http://spare-files-way:7886/../etc/passwd http://spare-files-way:7886/").stdout
    check("[6] only the folder with the files can be read, and it shows no list", "root:" not in said and
          "href" not in said, said)

    # [7] What listens where.
    ours = {(address, port) for address, port in listening() - BEFORE if port in (5432, 7885, 7886, 7887, 7888, 8080, *range(7891, 7895))}
    check("[7] the tunnel listens only on the private address and inside the machine",
          ours == {(address, port) for address in (ADDRESS, spare.address, "127.0.0.1", "127.0.0.2")
                   for port in (7885, 7886, 7888)} | {("127.0.0.1", 7891), ("127.0.0.2", 7891)}, ours)
    inner = run("docker", "inspect", "--format", f'{{{{(index .NetworkSettings.Networks "{MAIN}_copying").IPAddress}}}}',
                f"{MAIN}-database-1").stdout.strip()
    direct = run("timeout", "3", "bash", "-c", f"</dev/tcp/{inner}/5432", ok=False)
    check("[7] not even the machine itself reaches the database", direct.returncode != 0 and inner, inner)
    out = main.compose("exec", "-T", "database", "sh", "-c", f"nc -z -w 3 {ADDRESS} 7885; echo $?; ip route").stdout
    check("[7] and the database reaches nothing outside", out.startswith("1") and "default" not in out, out)
    attached = run("docker", "network", "inspect", f"{MAIN}_copying", "--format",
                   "{{range .Containers}}{{.Name}} {{end}}").stdout.split()
    check("only the two ends of the tunnel are in the database's network",
          sorted(attached) == [f"{MAIN}-{name}-1" for name in ("database", "spare-tunnel", "spare-way")], attached)
    mounts = "".join(run("docker", "inspect", "--format", "{{range .Mounts}}{{.Destination}} {{end}}",
                         f"{MAIN}-{name}-1").stdout for name in ("spare-tunnel", "spare-files-tunnel", "spare-door",
                                                                 "spare-files", "spare-way", "spare-ask"))
    check("the tunnel never gets the database's socket", "postgresql" not in mounts, mounts)


def refuses_public_addresses(main):
    parts = ("docker", "run", "--rm", "--network", "host", "-v", f"{DEPLOY}/spare-parts.sh:/spare-parts.sh:ro",
             "--entrypoint", "sh", GHOSTUNNEL, "/spare-parts.sh")
    for address in ("203.0.113.5", "8.8.8.8", "0.0.0.0", "127.0.0.1", "172.32.0.1", "192.169.1.1", "100.128.0.1",
                    "010.0.0.1", "10.0.0.256", "example.org"):
        for command in (("check-address", address), ("door", address, "7885")):
            done = run(*parts, *command, ok=False, timeout=15)
            if done.returncode == 0 or "not a private address" not in done.stderr:
                sys.exit(f"FAIL: [7] the tunnel would listen on {address}: {done.stderr}")
    check("[7] the tunnel refuses public addresses", True)
    done = main("./spare.sh", "add", "10.123.45.77", input="yes\n", ok=False)
    check("spare.sh refuses an address of another machine", "doesn't have" in done.stderr and
          not (DEPLOY / "spare/settings").exists(), done.stderr)
    network_tool("addr", "add", "100.99.0.7/32", "dev", INTERFACE)
    done = main("./spare.sh", "add", "100.99.0.7", input="yes\n", ok=False)
    check("spare.sh refuses an internet provider's shared address", "not from Tailscale" in done.stderr, done.stderr)


def same_programs():
    found = {}
    for file in DEPLOY.glob("compose*.yaml"):
        for name, version in re.findall(r"image: (postgres|caddy|ghostunnel/ghostunnel):(\S+)", file.read_text()):
            found.setdefault(name, set()).add(version)
    check("all parts use the same versions", len(found) == 3 and all(len(seen) == 1 for seen in found.values()), found)


def make_image(name):
    """The image that compose.yaml would build, or the one in a package of `test_updates.py --pack`."""
    package = os.environ.get("NULL9_TEST_PACKAGE")
    if package:
        with tempfile.TemporaryDirectory() as folder:
            unpack(package, folder)
            # One that compose.yaml builds says no version.
            text = f'FROM {load_image(folder)}\nLABEL org.opencontainers.image.version=""\n'
        run("docker", "build", "-q", "-t", name, "-", input=text)
    elif not run("docker", "image", "inspect", "null9-server:trial", ok=False).returncode and "NULL9_TEST_TRIAL" in os.environ:
        run("docker", "tag", "null9-server:trial", name)
    else:
        run("docker", "build", "-t", name, "-f", "server/Dockerfile", ".", cwd=DEPLOY.parent, timeout=1200,
            capture_output=False)


def unpack(package, folder):
    run("tar", "-C", folder, "-xzf", package)
    for file in (Path(folder) / "null9-server/deploy").iterdir():
        if file.read_bytes() != (DEPLOY / file.name).read_bytes():
            sys.exit(f"FAIL: the package was made from another {file.name}")


def load_image(folder):
    return run("docker", "load", "-q", "-i", Path(folder) / "null9-server/image.tar").stdout.split("Loaded image: ")[1].strip()


def main_test(work):
    same_programs()
    main = Machine(DEPLOY, MAIN)
    make_image(f"{MAIN}-server")

    spare = Machine.another(work / "deploy", SPARE, 2)
    other = Machine.another(work / "again", AGAIN, 3)
    main("./setup.sh", "--proxy-port", "18480", "localhost")
    main.compose("up", "-d", "--no-build", "--wait")
    wait_for_server(main)
    ann = Person(main)
    code = (DEPLOY / "secrets/setup-code").read_text().strip()
    ann.token = ann.ask("POST", "/setup", {"code": code, "username": "ann", "password": PASSWORD})["token"]
    server = ann.ask("POST", "/servers", {"name": "Test"})["id"]
    channel = ann.ask("POST", f"/servers/{server}/channels", {"name": "files", "kind": "text"})["id"]
    early, _ = ann.share(channel, b"from before\n")
    networks = run("docker", "inspect", "--format", "{{.HostConfig.NetworkMode}}", f"{MAIN}-database-1").stdout.strip()
    check("without a spare, the database has no network", networks == "none", networks)

    make_private_network()
    refuses_public_addresses(main)
    stranger = run("docker", "run", "--rm", "--user", "1000", "-v", f"{DEPLOY}:/deploy:ro", "--entrypoint", "sh", POSTGRES,
                   "/deploy/spare.sh", "add", ok=False)
    check("spare.sh runs only as root", "run this as root" in stranger.stderr, stranger.stderr)
    done = main("./spare.sh", "add", ADDRESS, input="no\n", ok=False)
    check("spare.sh changes nothing without a yes", done.returncode == 1 and not (DEPLOY / "spare/settings").exists())

    # A code that nobody uses.
    waiting, late = begin(main, "add", ADDRESS, NULL9_TEST_SECONDS="12")
    spare.set_up("other.example.org")
    joining = spare("./spare.sh", "join", spare.name, spare.address, input=late, ok=False)
    check("a machine that is set up for another server is told so", "have to be the" in joining.stderr, joining.stderr)
    result, said = ended(waiting)
    check("the code ends when no machine joins", result == 1 and "no machine joined" in said, said)
    check("its place is gone too", main.sql("SELECT count(*) FROM pg_roles WHERE rolname LIKE 'null9_copy%'") == "1")
    wait_for_server(main)
    check("nobody has to sign in again", ann.ask("GET", "/servers")[0]["name"] == "Test")

    spare.set_up()
    other.set_up()
    for name, why in (("localhost", "a name of its own"), ("spare", "not a public name"), ("a.example.org b", "not a public name")):
        done = spare("./spare.sh", "join", name, spare.address, input=late, ok=False)
        check(f"a spare can't be called {name}", why in done.stderr, done.stderr)
    own = {name: (spare.folder / "secrets" / name).read_text() for name in
           ("call-signing-key", "livekit-keys.yaml", "setup-code", "two-factor-key")}

    waiting, code = begin(main, "add")
    for wrong in (late, "nonsense\n", code[:-9] + "\n"):
        done = spare("./spare.sh", "join", spare.name, spare.address, input=wrong, ok=False)
        if done.returncode == 0 or (spare.folder / "spare/settings").exists():
            sys.exit(f"FAIL: a wrong code worked: {done.stdout}{done.stderr}")
    check("an old code, half a code and nonsense do nothing", waiting.poll() is None)
    joining, shown = use(spare, code)
    fingerprint_of(waiting)
    done = other("./spare.sh", "join", other.name, other.address, input=code, ok=False)
    check("[6] of two machines with one code, the second gets nothing", "used already" in done.stderr, done.stderr)
    run("docker", "restart", "-t", "0", f"{MAIN}-spare-join-1", f"{MAIN}-spare-join-tunnel-1")
    time.sleep(2)
    done = other("./spare.sh", "join", other.name, other.address, input=code, ok=False)
    check("[6] a restart doesn't bring the code back", "used already" in done.stderr, done.stderr)
    answer(waiting, "no")
    (result, said), (failed, more) = ended(waiting), ended(joining)
    check("[6] without a yes, the machine gets nothing", (result, failed) == (1, 1) and
          own["two-factor-key"] == (spare.folder / "secrets/two-factor-key").read_text() and
          not (spare.folder / "spare/settings").exists(), said + more)
    del own["two-factor-key"]
    channel_for_calls = ann.ask("POST", f"/servers/{server}/channels", {"name": "calls", "kind": "voice"})["id"]
    (DEPLOY / "secrets/login-client-secret").write_text("made up: $1 'x'\n")
    (DEPLOY / "secrets/ai-key").write_text("made up too\n")
    join(main, spare)
    given = spare.folder / "secrets/login-client-secret"
    check("it gets the secret for the login service", given.read_text() == "made up: $1 'x'" and
          given.stat().st_mode & 0o777 == 0o600)
    check("it gets the key of the host's own AI", (spare.folder / "secrets/ai-key").read_text() == "made up too")
    follow(main, spare, ann, server, channel, early, own)
    attack(main, spare, work)
    take_over(main, spare, ann, server, channel, channel_for_calls)
    several(main, spare, other, ann)


def refusal(person, method, path, body=None):
    try:
        return 200, person.ask(method, path, body)
    except urllib.error.HTTPError as error:
        said = error.read()
        return error.code, said.startswith(b"{") and json.loads(said)["error"]["code"]


def follow(main, spare, ann, server, channel, early, own):
    """[8] and [9]"""
    wait_for("files from before arrive", lambda: early in spare.files())
    found = (spare.folder / "files" / early[-2:] / early)
    check("they are the same, and private", found.read_bytes() == b"from before\n" and
          (found.stat().st_mode & 0o777, found.stat().st_uid) == (0o600, 65532), found.stat())
    for name, before in own.items():
        check(f"the spare keeps its own {name}", (spare.folder / "secrets" / name).read_text() == before and
              (DEPLOY / "secrets" / name).read_text() != before)
    for name in ("two-factor-key", "spare-key"):
        path = spare.folder / "secrets" / name
        check(f"it has the main's {name}", path.read_text() == (DEPLOY / "secrets" / name).read_text() and
              path.stat().st_mode & 0o777 == 0o600)
    check("nothing of the joining is left", not (DEPLOY / "spare/joining").exists() and
          not (spare.folder / "spare/joining").exists())
    running = spare.compose("ps", "--services").stdout.split()
    parts = ["caddy", "database", "livekit", "server", "spare-ask", "spare-beat", "spare-door", "spare-fetch",
             "spare-files", "spare-files-tunnel", "spare-files-way", "spare-tunnel", "spare-way"]
    check("both machines run the same parts", sorted(running) == parts and
          sorted(main.compose("ps", "--services").stdout.split()) == parts, running)
    check("but the spare serves nobody", refusal(ann.at(spare), "GET", "/servers") == (503, "not_in_charge"))
    said = Person(spare).ask("GET", "/takeover")
    check("it says how fresh its copy is", said["state"] == "waiting" and said["machine"] == 4 and said["follows"], said)

    file, message = ann.share(channel, b"soon gone\n")
    wait_for("a new file arrives", lambda: file in spare.files())
    here = f"SELECT (SELECT count(*) FROM messages WHERE id = '{message}' AND deleted_at IS NULL) || ' ' || (SELECT count(*) FROM users)"
    invite = ann.ask("POST", f"/servers/{server}/invites", {"expires_in_hours": 24, "max_uses": 5})["code"]
    bob = Person(main)
    bob.token = bob.ask("POST", "/register", {"invite": invite, "username": "bob", "password": PASSWORD})["token"]
    wait_for("messages and accounts are copied", lambda: spare.sql(here) == "1 2", 10)
    reported, _ = ann.share(channel, b"reported\n")
    bob.ask("POST", f"/servers/{server}/reports", {"file_id": reported, "reason": "harm_to_child", "words": ""})
    code = main.sql("SELECT code FROM reports")
    wait_for("a reported file arrives like any other", lambda: reported in spare.files() and not spare.of_reports())
    main.compose("exec", "-T", "server", "/null9-server", "report", code, "hide")
    wait_for("once its message is hidden, the spare has it where only the report finds it",
             lambda: spare.of_reports() == {reported} and reported not in spare.files())
    found = spare.folder / "files/kept" / reported
    check("it is the same, and private", found.read_bytes() == b"reported\n" and
          (found.stat().st_mode & 0o777, found.stat().st_uid) == (0o600, 65532), found.stat())
    check("the spare is not waiting for it", "not here yet: 0" in spare("./spare.sh", "status").stdout)
    main.compose("exec", "-T", "server", "/null9-server", "report", code, "show-again")
    wait_for("and back in its place with the message", lambda: reported in spare.files() and not spare.of_reports())
    main.compose("exec", "-T", "server", "/null9-server", "report", code, "hide")
    wait_for("and again", lambda: spare.of_reports() == {reported})
    main.sql("DELETE FROM reports")
    wait_for("it is gone with the report", lambda: not spare.of_reports())
    ann.ask("DELETE", f"/messages/{message}")
    main.compose("exec", "-T", "server", "/null9-server", "delete-account", "bob", input="bob\n")
    wait_for("[8] a deleted message, file and account are gone from the spare within a minute",
             lambda: spare.sql(here) == "0 1" and file not in spare.files())
    check("other files stay", early in spare.files())
    said = spare("./spare.sh", "status").stdout
    check("the spare says that it follows", "It follows. The copy is" in said and "not here yet: 0" in said, said)
    said = main("./spare.sh", "status").stdout
    check("the main says so too", "Spare 4 (spare2.example.org): follows" in said and "Spare 2 " not in said, said)
    done = main.compose("exec", "-T", "--user", "postgres", "database", "psql", "-U", "null9", "-d", "spares", "-c",
                        "DELETE FROM machines", ok=False)
    check("the Null9 server's role can't change the list of spares", "permission denied" in done.stderr, done.stderr)

    # The copy of a backup, restoring and running setup.sh again work as before.
    main.compose("exec", "-T", "database", "sh", "-c", "pg_dump -U null9 -Fc null9 > /dev/null")
    main("./setup.sh", "--proxy-port", "18480", "localhost")
    main.compose("up", "-d", "--no-build", "--wait")
    check("setup.sh keeps the spare", f"NULL9_MACHINE_ADDRESS={ADDRESS}" in (DEPLOY / ".env").read_text())
    # As after an update.
    spare.set_up()
    done = spare("./setup.sh", "--proxy-port", "18481", "other.example.org", PUBLIC, ok=False)
    check("a server with a spare keeps its name", "has to stay localhost" in done.stderr, done.stderr)
    spare.compose("up", "-d", "--no-build", "--force-recreate", "--wait")
    wait_for("the spare follows again after an update of it", lambda: spare("./spare.sh", "status", ok=False).returncode == 0)
    main.compose("up", "-d", "--no-build", "--force-recreate", "--wait")
    wait_for_server(main)
    wait_for("and after one of the main", lambda: spare("./spare.sh", "status", ok=False).returncode == 0)

    away(main, spare, ann)


def away(main, spare, ann):
    spare.compose("stop")
    done = spare("./spare.sh", "status", ok=False)
    check("a spare that is off says so", done.returncode == 1, done.stdout)
    wait_for("the main sees that it is away", lambda: "Spare 4 (spare2.example.org): AWAY since" in main("./spare.sh", "status").stdout)

    # The helper calls it too, so these are rolled back.
    def beat_after(how_long, told):
        return main.sql(f"BEGIN; UPDATE machines SET last_seen = now() - interval '{how_long}', told = {told} WHERE number = 4; "
                        "SELECT beat(1); ROLLBACK", "spares")

    check("the host is not told at once", beat_after("50 minutes", 0) == "", "")
    check("the host is told after an hour", "Spare 4 has been away since" in beat_after("61 minutes", 0))
    check("only once", beat_after("61 minutes", 1) == "")
    check("and after a day", "Spare 4 has been away since" in beat_after("25 hours", 1))
    said = main.sql("BEGIN; UPDATE machines SET last_seen = now() - interval '6 days 23 hours'; UPDATE sign_of_life SET at = "
                    "now() - interval '9 days'; SELECT beat(1); SELECT now() - last_seen < interval '1 minute' FROM machines "
                    "WHERE number = 4; ROLLBACK", "spares")
    check("time that the main itself was off doesn't count", said == "t", said)
    main.sql("UPDATE machines SET last_seen = now() - interval '7 days 1 minute' WHERE number = 4", "spares")
    wait_for("[9] after 7 days the main drops the place of the spare",
             lambda: main.sql("SELECT count(*) FROM pg_replication_slots") == "0")
    said = main("./spare.sh", "status").stdout
    check("it says what to do", "Spare 4 (spare2.example.org): has to copy everything again" in said, said)
    logs = main.compose("logs", "spare-beat").stdout
    check("so does its log", 'Run "spare.sh copy" on it' in logs, logs)
    # A new copy has its place before it follows, so a check of the main can fall in between.
    said = main.sql("BEGIN; SELECT 1 FROM pg_create_physical_replication_slot('machine_4', true); SELECT beat(1); "
                    "SELECT dropped_at IS NULL AND last_seen > now() - interval '1 minute' FROM machines WHERE number = 4; "
                    "ROLLBACK; SELECT count(*) FROM pg_replication_slots WHERE slot_name = 'machine_4'; "
                    "SELECT pg_drop_replication_slot('machine_4')", "spares")
    check("a new place for a spare that was away for long is kept", said.split() == ["1", "t", "1"], said)
    spare.compose("start")
    time.sleep(3)
    done = spare("./spare.sh", "status", ok=False)
    check("a copy that lost its place doesn't look fine", "does NOT follow" in done.stdout, done.stdout + done.stderr)
    # It tries again every 5 seconds, and looks like one that follows until the main refuses it.
    looks = spare("sh", "-c", "timeout 12 yes \"SELECT follows() FROM pg_stat_wal_receiver WHERE status = 'streaming';\" | "
                  "docker compose exec -T database psql -qAtX -U postgres -d spares | sort | uniq -c").stdout
    check("not even while it tries again", " t\n" not in looks, looks)
    spare("./spare.sh", "copy")
    check("the spare copies everything again", spare("./spare.sh", "status").returncode == 0)
    wait_for("and the main knows", lambda: "Spare 4 (spare2.example.org): follows" in main("./spare.sh", "status").stdout)

    # [9] The limit is 64 MB in this test, and 5 GB on a real server.
    spare.compose("stop")
    # Otherwise it keeps old files of its log around to use them again.
    main.sql("ALTER SYSTEM SET max_wal_size = '64MB'")
    main.sql("SELECT pg_reload_conf()")
    before = int(main.sql("SELECT pg_current_wal_lsn() - '0/0'"))
    main.sql("CREATE TABLE filler (what text)", "spares")
    for _ in range(40):
        # Each of these fills 16 MB.
        main.sql("INSERT INTO filler VALUES ('x'); SELECT pg_switch_wal()", "spares")
    main.sql("DROP TABLE filler", "spares")
    for _ in range(3):
        main.sql("CHECKPOINT")
    main.sql("ALTER SYSTEM RESET max_wal_size")
    written = int(main.sql("SELECT pg_current_wal_lsn() - '0/0'")) - before
    held = int(main.sql("SELECT sum(size) FROM pg_ls_waldir()"))
    check("[9] a spare that is away can't fill the disk", written > 600_000_000 and held < 300_000_000, (written, held))
    wait_for("its lost place is dropped", lambda: main.sql("SELECT count(*) FROM pg_replication_slots") == "0")
    ann.ask("GET", "/servers")
    spare("./spare.sh", "copy")


def write(person, channel, text):
    return person.ask("POST", f"/channels/{channel}/messages", {"nonce": str(uuid.uuid4()), "body": text})["id"]


def has(machine, message):
    return machine.sql(f"SELECT count(*) FROM messages WHERE id = '{message}'") == "1"


def power_cut(machine, *parts):
    """All of it, or only some parts."""
    ids = machine.compose("ps", "-q", *parts).stdout.split()
    run("docker", "kill", *ids)


def power_on(machine):
    machine.compose("up", "-d", "--no-build", "--no-recreate")


def copies_again(machine, main, *said):
    """The way back for a machine that was in charge."""
    aside = machine.folder / "spare/aside"
    before = set(aside.iterdir())
    done = machine("./spare.sh", "copy", input="no\n", ok=False)
    check("a machine that was in charge is not replaced without a yes", done.returncode == 1 and
          set(aside.iterdir()) == before and "nothing was changed" in done.stderr, done.stdout + done.stderr)
    done = machine("./spare.sh", "copy", input="yes\n")
    check("with one, it follows the other", "follows machine" in done.stdout and all(what in done.stdout for what in said), done.stdout)
    kept, = set(aside.iterdir()) - before
    check("its old database is set aside for root only", kept.stat().st_mode & 0o777 == 0o600 and kept.stat().st_uid == 0 and
          kept.read_bytes()[:5] == b"PGDMP", kept.stat())
    wait_for("the one in charge knows", lambda: ": follows" in main("./spare.sh", "status").stdout)


def is_in_charge(machine, term, planned):
    """[17] However it got there, nothing is left out or done twice."""
    machine_number = Person(machine).ask("GET", "/takeover")["machine"]
    found = machine.sql(f"SELECT machine || ' ' || planned || ' ' || (SELECT count(*) FROM call_groups) FROM takeovers WHERE term = {term}")
    check(f"machine {machine_number} is in charge with term {term}, without old call groups",
          found == f"{machine_number} {str(planned).lower()} 0", found)


def take_over(main, spare, ann, server, channel, calls):
    groups = f"INSERT INTO call_groups (channel_id, state) VALUES ('{calls}', '\\x01') ON CONFLICT DO NOTHING"
    there = ann.at(spare)

    # A planned change.
    main.sql(groups)
    before = write(ann, channel, "before the change")
    done = main("./spare.sh", "take-over", ok=False)
    check("the machine in charge can't take over", "in charge already" in done.stderr, done.stderr)
    began = time.monotonic()
    said = spare("./spare.sh", "take-over").stdout
    check("the command takes over while both run", "is in charge now" in said and "spare.sh copy" in said, said)
    wait_for_server(spare, "the spare serves", 10)
    print(f"    after {time.monotonic() - began:.1f} seconds")
    check("nothing is lost, and nobody signs in again", has(spare, before) and there.ask("GET", "/servers")[0]["id"] == server)
    is_in_charge(spare, 1, True)
    check("the old main serves nobody", refusal(ann, "GET", "/servers") == (503, "not_in_charge"))
    call = there.ask("POST", f"/channels/{calls}/call")
    check("[15] calls go to the media server of the spare", call["url"] == "wss://spare2.example.org:443", call["url"])
    check("a login service sends people back to the spare",
          "NULL9_ADDRESS: https://spare2.example.org:443\n" in spare.compose("config").stdout)
    known = there.ask("GET", "/machines")["machines"]
    check("apps learn where both are", [(m["number"], m["address"]) for m in known] ==
          [(1, "https://localhost"), (4, "https://spare2.example.org")], known)
    main.compose("restart")
    time.sleep(12)
    check("[16] it stays shut after a restart", refusal(ann, "GET", "/servers") == (503, "not_in_charge"))
    said = main("./spare.sh", "status", ok=False)
    check("it says what to do", said.returncode == 1 and "Machine 4 is in charge" in said.stdout and "spare.sh copy" in said.stdout, said.stdout)
    for command in (("add",), ("remove", "4")):
        done = main("./spare.sh", *command, input="yes\n", ok=False)
        check(f"it can't {command[0]} a spare", "Do this on machine 4" in done.stderr, done.stderr)
    after = write(there, channel, "after the change")
    file, _ = there.share(channel, b"on the spare\n")
    copies_again(main, spare, "nothing of that is missing")
    check("it has what was written since", has(main, after))
    wait_for("and the files", lambda: file in main.files())
    check("a copy that follows is not set aside", "Type yes" not in main("./spare.sh", "copy").stdout)

    # The machine in charge loses its power, and then the other one, in the middle of each step.
    in_charge, waiting = spare, main
    for term, pause in enumerate((0.2, 0.7, 1.2, None), 2):
        here, there = ann.at(in_charge), ann.at(waiting)
        in_charge.sql(groups)
        before = write(here, channel, f"term {term}")
        wait_for("the copy has the message", lambda: has(waiting, before))
        event = int(waiting.sql(f"SELECT last_event FROM servers WHERE id = '{server}'"))
        power_cut(in_charge)
        done = waiting("./spare.sh", "take-over", ok=False)
        check("a machine that can't be reached stops the command", done.returncode == 1 and
              "--main-is-off" in done.stderr, done.stdout + done.stderr)
        done = waiting("./spare.sh", "take-over", "--main-is-off", input="no\n", ok=False)
        check("and nothing happens without a yes", "nothing was changed" in done.stderr, done.stderr)
        if pause is None:
            body = {"username": "ann", "password": PASSWORD}
            check("the button asks whether the other one is off", refusal(there, "POST", "/takeover/start", body) == (409, "main_not_reached"))
            check("and works", refusal(there, "POST", "/takeover/start", {**body, "main_is_off": True})[0] == 200)
        else:
            command = waiting.start("./spare.sh", "take-over", "--main-is-off")
            answer(command, "yes")
            wait_for("it takes over", lambda: (waiting.folder / "spare/takeover/takeover").exists() or
                     waiting.sql(f"SELECT count(*) FROM takeovers WHERE term = {term}") == "1", 20)
            time.sleep(pause)
            power_cut(waiting)
            command.communicate(timeout=120)
            power_on(waiting)
        wait_for_server(waiting, "[17] it serves")
        is_in_charge(waiting, term, False)
        check("what was there is there", has(waiting, before) and there.ask("GET", "/servers")[0]["id"] == server)
        now = int(waiting.sql(f"SELECT last_event FROM servers WHERE id = '{server}'"))
        check("[14] no number of an event is used again, and it is raised once", 1_000_000 <= now - event < 2_000_000, now - event)
        power_on(in_charge)
        time.sleep(3)
        check("[16] the one that was off doesn't open its door", not serves(in_charge) and
              refusal(here, "GET", "/servers")[0] in (502, 503))
        wait_for("it knows who is in charge", lambda: refusal(here, "GET", "/servers") == (503, "not_in_charge") and
                 (in_charge.folder / "spare/takeover/record").read_text() == (waiting.folder / "spare/takeover/record").read_text(), 40)
        copies_again(in_charge, waiting)
        in_charge, waiting = waiting, in_charge

    # [2] The line between the two is cut, and both serve for a while.
    check("the first machine waits again", waiting is main)
    here, there = ann.at(in_charge), ann.at(waiting)
    addresses = (main.address, spare.address)
    for address in addresses:
        network_tool("addr", "del", f"{address}/32", "dev", INTERFACE)
    time.sleep(3)
    done = waiting("./spare.sh", "take-over", "--main-is-off", input="yes\n")
    wait_for_server(waiting, "it takes over while the line is cut")
    lost = write(here, channel, "only on the old one")
    check("both serve", serves(in_charge) and not has(waiting, lost))
    kept = write(there, channel, "only on the new one")
    record = (waiting.folder / "spare/takeover/record").read_text()
    made_up = record[:-6] + ("aaaaaa" if record[-6:] != "aaaaaa" else "bbbbbb")
    check("[3] a made-up record changes nothing", refusal(here, "POST", "/takeover/record", {"record": made_up})[0] == 422 or
          serves(in_charge))
    check("[2] an app that shows the record stops the old one", refusal(here, "POST", "/takeover/record", {"record": record})[0] == 200)
    wait_for("it serves nobody", lambda: refusal(here, "GET", "/servers") == (503, "not_in_charge"), 10)
    for address in addresses:
        network_tool("addr", "add", f"{address}/32", "dev", INTERFACE)
    copies_again(in_charge, waiting, " messages and ")
    check("[2] nothing of it is mixed in", has(in_charge, kept) and not has(in_charge, lost) and not has(waiting, lost))
    is_in_charge(main, 6, False)
    wait_for("the spare follows", lambda: spare("./spare.sh", "status", ok=False).returncode == 0)


def code_from(key):
    """What an authenticator app shows now."""
    while time.time() % 30 > 25:
        time.sleep(1)
    moment = struct.pack(">Q", int(time.time()) // 30)
    digest = hmac.digest(base64.b32decode(key + "=" * (-len(key) % 8)), moment, "sha1")
    return f"{(int.from_bytes(digest[digest[-1] & 15:][:4]) & 0x7fffffff) % 1000000:06}"


def work_key(main, key):
    """What someone with that key and the database could open. They would seal it with their own."""
    mine = DEPLOY / "spare/old-key"
    mine.write_text(key)
    mine.chmod(0o644)
    try:
        return main.compose("run", "--rm", "--no-deps", "-T", "-e", "NULL9_TWO_FACTOR_KEY_FILE=/old-key", "-v",
                            f"{mine}:/old-key:ro", "server", "reseal-two-factor", input="cd" * 32).stdout
    finally:
        mine.unlink()


def several(main, spare, other, ann):
    join(main, other)
    wait_for("both follow", lambda: main("./spare.sh", "status").stdout.count(": follows") == 2)
    app = ann.ask("POST", "/me/two-factor", {"password": PASSWORD})["key"]
    ann.ask("POST", "/me/two-factor/confirm", {"code": code_from(app)})
    main.sql("UPDATE two_factor SET last_step = 0")

    key = (DEPLOY / "secrets/two-factor-key").read_text()
    spare_key = (DEPLOY / "secrets/spare-key").read_text()
    refused = spare("./backups.sh", "on", ok=False)
    check("a spare makes no nightly backups", refused.returncode == 1 and "is a spare" in refused.stderr, refused.stderr)
    # A part without a health check must not be in the way of a removal.
    main("./backups.sh", "on")
    done = main("./spare.sh", "remove", "4", input="yes\n")
    check("the host hears what is left to do at the login service", "client secret there" in done.stdout, done.stdout)
    check("a spare can be removed", "Spare 4 is shut out" in done.stdout and "renew 5" in done.stdout, done.stdout)
    wait_for_server(main)
    check("nobody has to sign in again after that", ann.ask("GET", "/servers")[0]["name"] == "Test")
    fresh = (DEPLOY / "secrets/two-factor-key").read_text()
    check("the keys that it had are replaced", fresh != key and re.fullmatch("[0-9a-f]{64}", fresh) and
          spare_key != (DEPLOY / "secrets/spare-key").read_text() and
          not (DEPLOY / "secrets/new-two-factor-key").exists())
    body = {"username": "ann", "password": PASSWORD, "code": code_from(app)}
    check("authenticator apps still work", ann.ask("POST", "/sign-in", body)["token"])
    old = work_key(main, key)
    check("[6] the old key opens nothing on the main", "Sealed 0 keys" in old, old)
    check("the database forgot it", main.sql("SELECT string_agg(rolname, ' ') FROM pg_roles WHERE rolname LIKE "
                                             "'null9_copy%'") in ("null9_copy_1 null9_copy_5", "null9_copy_5 null9_copy_1"))
    wait_for("[6] the removed one is cut off", lambda: "does NOT follow" in spare("./spare.sh", "status", ok=False).stdout, 30)
    refused = run("openssl", "s_client", "-ign_eof", "-connect", f"{ADDRESS}:7886", "-tls1_3", "-cert",
                  spare.folder / "spare/tunnel/cert.pem", "-key", spare.folder / "spare/tunnel/key.pem", ok=False, timeout=10,
                  input="GET / HTTP/1.0\r\n\r\n")
    check("[6] its certificate is refused", "HTTP/" not in refused.stdout, refused.stdout)

    check("the other one still has the old key", (other.folder / "secrets/two-factor-key").read_text() == key)
    waiting, code = begin(main, "renew", "5")
    stolen = spare("./spare.sh", "join", input=code, ok=False)
    result, said = ended(waiting)
    check("another machine can't get the new keys", result == 1 and stolen.returncode == 1 and "got nothing" in said and
          (spare.folder / "secrets/two-factor-key").read_text() == key, said + stolen.stderr)
    waiting, code = begin(main, "renew", "5")
    said = other("./spare.sh", "join", input=code).stdout
    check("it gets the new ones with a new code", ended(waiting)[0] == 0 and "has the new keys" in said and
          (other.folder / "secrets/two-factor-key").read_text() == fresh, said)
    wait_for("and follows all the while", lambda: other("./spare.sh", "status", ok=False).returncode == 0)

    # As after a power cut in the middle.
    following = "ab" * 32
    (DEPLOY / "secrets/new-two-factor-key").write_text(following)
    settings = (DEPLOY / "spare/settings").read_text()
    main("./spare.sh", "remove", "5", input="yes\n")
    wait_for_server(main)
    running = main.compose("ps", "--services", "--status", "running").stdout.split()
    check("the nightly backups go on", {"backup", "backup-check"} <= set(running), running)
    check("a new key that was cut short is used by the next run",
          (DEPLOY / "secrets/two-factor-key").read_text() == following)
    main.compose("up", "-d", "--no-build", "--force-recreate", "server")
    wait_for_server(main, "without a spare, the server can still read who is in charge")
    left = main.compose("ps", "--services").stdout
    check("and nothing of the tunnel runs any more", "spare-" not in left and "ADDRESS" not in (DEPLOY / "spare/settings").read_text(), left)
    # As if there never was a takeover, and the spare was still there.
    (DEPLOY / "spare/settings").write_text(settings)
    main("./setup.sh", "--proxy-port", "18480", "localhost")
    main.compose("stop", "server")
    (DEPLOY / "spare/takeover/record").unlink()
    main.compose("up", "-d", "--no-build")
    main.sql("UPDATE machines SET removed_at = NULL WHERE number = 5", "spares")
    main("./spare.sh", "remove", "5", input="yes\n")
    wait_for_server(main)
    networks = run("docker", "inspect", "--format", "{{.HostConfig.NetworkMode}}", f"{MAIN}-database-1").stdout.strip()
    check("without a spare, the database has no network again", networks == "none" and not [
        port for address, port in listening() if port in (7885, 7886, 7887, 7888) and address == ADDRESS], networks)
    done = main.compose("logs").stdout + spare.compose("logs").stdout
    secrets = [(spare.folder / "spare/password").read_text(), key, fresh, spare_key, app, code.split(":")[3].strip()]
    check("no key, code or password is in the logs", not [secret for secret in secrets if secret in done])


def clean_up(work):
    for folder, project in ((DEPLOY, MAIN), (work / "deploy", SPARE), (work / "again", AGAIN)):
        if (folder / ".env").exists():
            Machine(folder, project).compose("--profile", "joining", "--profile", "backups", "down", "--volumes",
                                             "--remove-orphans", ok=False)
    run("docker", "image", "rm", *(f"{project}-server" for project in (MAIN, SPARE, AGAIN)), ok=False)
    network_tool("link", "del", INTERFACE, ok=False)
    for name in LEFT:
        path = DEPLOY / name
        shutil.rmtree(path) if path.is_dir() else path.unlink(missing_ok=True)


def show_logs(work):
    for folder, project in ((DEPLOY, MAIN), (work / "deploy", SPARE), (work / "again", AGAIN)):
        if (folder / ".env").exists():
            print(f"--- {project}", Machine(folder, project).compose("logs", "--tail", "30", ok=False).stdout, flush=True)


if __name__ == "__main__":
    if os.geteuid():
        sys.exit("Error: run this as root. spare.sh needs it.")
    if any((DEPLOY / name).exists() for name in LEFT):
        sys.exit("Error: a server is already set up here. This test would replace it.")
    if run("docker", "ps", "-q", "--filter", "label=com.docker.compose.project=null9").stdout:
        sys.exit("Error: a Null9 server is running on this machine. Stop it first.")
    with tempfile.TemporaryDirectory() as temporary:
        # The containers' own user has to get to the folders in there.
        Path(temporary).chmod(0o755)
        try:
            main_test(Path(temporary))
        except SystemExit:
            show_logs(Path(temporary))
            raise
        finally:
            clean_up(Path(temporary))
    print("All good.")
