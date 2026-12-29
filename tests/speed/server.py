"""Measures how heavy and how fast the Null9 server is. README.md says how to run it."""

import argparse
import asyncio
import base64
import collections
import contextlib
import json
import os
import re
import secrets
import statistics
import subprocess
import tempfile
import time
import urllib.parse
import uuid
from pathlib import Path

PASSWORD = "a long test password"
CALL_SECRET = "test-only-secret-that-is-32-chars-or-more"
CHANNELS = 30
PEOPLE = 100
IN_CALL = 25
TALKERS = 5
HISTORY = 200_000
MESSAGES_A_SECOND = 5
REQUESTS = 100
DATABASE = "null9_speed"


class Http:
    """One connection to the server, kept open, for one person."""

    def __init__(self, port, address="192.0.2.1", token=None):
        self.port, self.address, self.token = port, address, token
        self.streams = None
        self.turn = asyncio.Lock()

    async def ask(self, method, path, body=None):
        async with self.turn:
            if self.streams is None:
                self.streams = await asyncio.open_connection("127.0.0.1", self.port)
            reader, writer = self.streams
            data = b"" if body is None else json.dumps(body).encode()
            head = [
                f"{method} /api/v1{path} HTTP/1.1", "Host: speed", f"Content-Length: {len(data)}",
                "Content-Type: application/json", f"X-Forwarded-For: {self.address}",
            ]
            if self.token:
                head.append(f"Authorization: Bearer {self.token}")
            writer.write("\r\n".join(head).encode() + b"\r\n\r\n" + data)
            status, headers = await read_head(reader)
            content = await reader.readexactly(int(headers.get("content-length", 0)))
        if status >= 300:
            raise RuntimeError(f"{method} {path}: {status} {content[:200]}")
        return json.loads(content) if content else None


async def read_head(reader):
    lines = (await reader.readuntil(b"\r\n\r\n")).decode().split("\r\n")
    fields = (line.split(":", 1) for line in lines[1:] if line)
    return int(lines[0].split()[1]), {name.lower(): value.strip() for name, value in fields}


class Live:
    """A live connection, as every running app has one."""

    def __init__(self, person):
        self.person = person
        self.arrived = {}
        self.kinds = collections.Counter()
        self.bytes = 0
        self.presence = None
        self.ready = asyncio.Event()

    async def open(self):
        self.reader, self.writer = await asyncio.open_connection("127.0.0.1", self.person.port)
        key = base64.b64encode(os.urandom(16)).decode()
        self.writer.write(
            f"GET /api/v1/live HTTP/1.1\r\nHost: speed\r\nUpgrade: websocket\r\n"
            f"Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n"
            f"Authorization: Bearer {self.person.token}\r\n\r\n".encode()
        )
        status, _ = await read_head(self.reader)
        if status != 101:
            raise RuntimeError(f"/live: {status}")
        self.say({"type": "resume", "cursors": {}})
        self.task = asyncio.create_task(self._read())
        await asyncio.wait_for(self.ready.wait(), 30)

    def say(self, message):
        self._frame(1, json.dumps(message).encode())

    def _frame(self, code, data):
        size = len(data)
        length = bytes([0x80 | size]) if size < 126 else b"\xfe" + size.to_bytes(2, "big")
        # The mask may be zero, which leaves the data as it is.
        self.writer.write(bytes([0x80 | code]) + length + bytes(4) + data)

    async def _read(self):
        with contextlib.suppress(asyncio.IncompleteReadError, ConnectionError):
            while True:
                code, size = await self.reader.readexactly(2)
                if size == 126:
                    size = int.from_bytes(await self.reader.readexactly(2), "big")
                elif size == 127:
                    size = int.from_bytes(await self.reader.readexactly(8), "big")
                data = await self.reader.readexactly(size)
                now = time.perf_counter()
                self.bytes += size
                if code & 15 == 9:
                    self._frame(10, data)
                elif code & 15 == 1:
                    message = json.loads(data)
                    kind = message.get("kind") or message["type"]
                    self.kinds[kind] += 1
                    if kind == "message_created":
                        self.arrived[message["message"]["nonce"]] = now
                    elif kind == "presence":
                        self.presence = message
                    elif kind == "ready":
                        self.ready.set()

    async def close(self):
        self.task.cancel()
        self.writer.close()


class FakeMedia:
    """Answers like LiveKit does when it is asked who is in which call."""

    def __init__(self):
        self.calls = {}
        self.asked = 0

    async def start(self):
        self.server = await asyncio.start_server(self._serve, "127.0.0.1", 0)
        return self.server.sockets[0].getsockname()[1]

    async def _serve(self, reader, writer):
        with contextlib.suppress(asyncio.IncompleteReadError, ConnectionError):
            while True:
                head = (await reader.readuntil(b"\r\n\r\n")).decode()
                size = int(re.search(r"content-length: (\d+)", head, re.I)[1])
                body = json.loads(await reader.readexactly(size) or b"{}")
                method = re.search(r"RoomService/(\w+)", head)[1]
                self.asked += 1
                answer = {}
                if method == "ListRooms":
                    answer = {"rooms": [{"name": name} for name in self.calls]}
                elif method == "ListParticipants":
                    answer = {"participants": self.calls.get(body["room"], [])}
                else:
                    raise RuntimeError(f"The server wants to change the call: {method}")
                data = json.dumps(answer).encode()
                writer.write(
                    b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                    + f"Content-Length: {len(data)}\r\n\r\n".encode() + data
                )

    def put_in_call(self, channel, identities, sources):
        self.calls[channel] = [
            {
                "identity": identity, "state": "ACTIVE",
                "tracks": [{"source": "MICROPHONE", "muted": False}],
                "permission": {
                    "can_subscribe": True, "can_publish": True, "can_publish_sources": sources,
                },
            }
            for identity in identities
        ]


class Database:
    """Reads PostgreSQL's own counters through psql, over a connection to another database."""

    def __init__(self, url):
        self.url = url

    def run(self, sql, database="postgres"):
        parts = urllib.parse.urlsplit(self.url)
        url = parts._replace(path=f"/{database}").geturl()
        done = subprocess.run(
            ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", url], input=sql,
            capture_output=True, text=True,
        )
        if done.returncode:
            raise RuntimeError(done.stderr)
        return done.stdout.strip()

    def statements(self):
        """Not transactions, because PostgreSQL counts those up to ten seconds late."""
        return int(self.run(
            "SELECT coalesce(sum(calls), 0) FROM pg_stat_statements s JOIN pg_database d "
            f"ON d.oid = s.dbid WHERE datname = '{DATABASE}'"
        ))

    def busiest(self, limit=12):
        rows = self.run(
            "SELECT json_agg(t) FROM (SELECT calls, round(total_exec_time::numeric, 1) AS ms, "
            "regexp_replace(query, '\\s+', ' ', 'g') AS query FROM pg_stat_statements s "
            f"JOIN pg_database d ON d.oid = s.dbid WHERE datname = '{DATABASE}' "
            f"ORDER BY calls DESC LIMIT {limit}) t"
        )
        return json.loads(rows or "[]") or []


def cpu_seconds(pid):
    """More exact than /proc/<pid>/stat, which counts in steps of 10 ms."""
    total = 0
    # A process of the database, or a thread, can end at any moment.
    with contextlib.suppress(FileNotFoundError, ProcessLookupError):
        for task in Path(f"/proc/{pid}/task").iterdir():
            with contextlib.suppress(FileNotFoundError, ProcessLookupError):
                total += int((task / "schedstat").read_text().split()[0])
    return total / 1e9


def memory_mb(pid, field="VmRSS"):
    status = Path(f"/proc/{pid}/status").read_text()
    return int(re.search(rf"{field}:\s+(\d+) kB", status)[1]) / 1024


def database_pids():
    found = []
    for folder in Path("/proc").iterdir():
        if folder.name.isdigit():
            with contextlib.suppress(OSError):
                if (folder / "comm").read_text().strip() == "postgres":
                    found.append(int(folder.name))
    return found


def percentile(values, share):
    values = sorted(values)
    return values[min(len(values) - 1, int(share * len(values)))]


def spread(values):
    return {
        "median_ms": round(statistics.median(values) * 1000, 2),
        "p95_ms": round(percentile(values, 0.95) * 1000, 2),
    }


class Null9:
    def __init__(self, program, database, media_port, folder, cores):
        self.program, self.cores = program, cores
        parts = urllib.parse.urlsplit(database)
        self.port = 18090
        self.environment = {
            "DATABASE_URL": parts._replace(path=f"/{DATABASE}").geturl(),
            "NULL9_LISTEN": f"127.0.0.1:{self.port}",
            "NULL9_TRUSTED_PROXIES": "127.0.0.1",
            "NULL9_FILES_DIR": str(folder),
            "LIVEKIT_PUBLIC_URL": "wss://calls.example",
            "LIVEKIT_URL": f"http://127.0.0.1:{media_port}",
            "LIVEKIT_API_KEY": "test-key",
            "LIVEKIT_API_SECRET": CALL_SECRET,
            "NULL9_CALL_SIGNING_KEY": secrets.token_hex(32),
            "NULL9_TWO_FACTOR_KEY": secrets.token_hex(32),
            "NULL9_DOMAIN": "voice.example.org",
            "RUST_LOG": "error",
        }

    def make_admin(self):
        subprocess.run(
            [self.program, "create-admin", "ann"], input=PASSWORD, text=True, check=True,
            env=self.environment, stdout=subprocess.DEVNULL,
        )

    async def start(self):
        """Returns how long it took until the server answered."""
        began = time.perf_counter()
        self.process = subprocess.Popen(
            ["taskset", "-c", self.cores, self.program], env=self.environment
        )
        while True:
            with contextlib.suppress(OSError):
                reader, writer = await asyncio.open_connection("127.0.0.1", self.port)
                writer.write(b"GET /healthz HTTP/1.0\r\n\r\n")
                status, _ = await read_head(reader)
                writer.close()
                if status == 200:
                    return time.perf_counter() - began
            if self.process.poll() is not None:
                raise RuntimeError("The server stopped")
            await asyncio.sleep(0.002)

    def stop(self):
        self.process.terminate()
        self.process.wait(10)


async def fill(server, database):
    """A server with 100 people, 30 channels, some roles, and a long history."""
    server.make_admin()
    await server.start()
    ann = Http(server.port)
    signed_in = await ann.ask("POST", "/sign-in", {"username": "ann", "password": PASSWORD})
    ann.token = signed_in["token"]
    home = await ann.ask("POST", "/servers", {"name": "Speed"})
    server_id = home["id"]
    path = f"/servers/{server_id}"
    groups = [await ann.ask("POST", f"{path}/groups", {"name": f"Group {i}"}) for i in range(5)]
    for i in range(CHANNELS - 2):
        await ann.ask("POST", f"{path}/channels", {
            "name": f"channel-{i}", "kind": "voice" if i % 4 == 0 else "text",
            "group_id": groups[i % 5]["id"],
        })
    roles = [
        await ann.ask(
            "POST", f"{path}/roles", {"name": f"Role {i}", "permissions": ["add_reactions"]}
        )
        for i in range(5)
    ]
    invite = (await ann.ask("POST", f"{path}/invites", {"max_uses": PEOPLE}))["code"]

    async def join(number):
        # From their own address each, because one address may only register a few people.
        person = Http(server.port, f"198.51.100.{number}")
        made = await person.ask("POST", "/register", {
            "invite": invite, "username": f"person{number}", "password": PASSWORD,
        })
        person.token, person.id = made["token"], made["account"]["id"]
        await ann.ask("PUT", f"{path}/members/{person.id}/roles/{roles[number % 5]['id']}")
        return person

    people = []
    for start in range(0, PEOPLE, 10):
        people += await asyncio.gather(*(join(n) for n in range(start, start + 10)))
        await asyncio.sleep(0.4)
    for person in people:
        sessions = await person.ask("GET", "/me/sessions")
        person.session = next(one["id"] for one in sessions if one["current"])
    details = await ann.ask("GET", path)
    text = [c["id"] for c in details["channels"] if c["kind"] == "text"]
    voice = next(c["id"] for c in details["channels"] if c["kind"] == "voice")
    members = ",".join(f"'{p.id}'::uuid" for p in people)
    channels = ",".join(f"'{c}'::uuid" for c in text)
    # Straight into the database, because the server lets nobody write this much.
    database.run(f"""
        INSERT INTO messages (id, channel_id, seq, author_id, body, nonce, created_at)
        SELECT gen_random_uuid(), (ARRAY[{channels}])[1 + n % {len(text)}], n - {HISTORY + 1},
            (ARRAY[{members}])[1 + n % {PEOPLE}],
            (SELECT string_agg('word' || ((n::bigint * 7919 + w * w * 104729) % 5000), ' ')
                FROM generate_series(1, 12) w),
            gen_random_uuid(), now() - make_interval(secs => {HISTORY} - n)
        FROM generate_series(1, {HISTORY}) n;
        VACUUM ANALYZE;
    """, DATABASE)
    server.stop()
    return server_id, people, text, voice


async def watch(server, database, seconds, work=None):
    """What the server and its database use while `work` goes on."""
    await asyncio.sleep(1)
    pid = server.process.pid
    database.run("SELECT pg_stat_statements_reset()")
    postgres = {p: cpu_seconds(p) for p in database_pids()}
    began, used = time.perf_counter(), cpu_seconds(pid)
    if work:
        await work(began + seconds)
    await asyncio.sleep(max(0, began + seconds - time.perf_counter()))
    elapsed = time.perf_counter() - began
    used = cpu_seconds(pid) - used
    database_used = sum(max(0, cpu_seconds(p) - postgres[p]) for p in postgres)
    memory, own_memory = memory_mb(pid), memory_mb(pid, "RssAnon")
    statements = database.statements()
    return {
        "server_cpu_percent_of_a_core": round(100 * used / elapsed, 2),
        "database_cpu_percent_of_a_core": round(100 * database_used / elapsed, 2),
        "memory_mb": round(memory, 1),
        # Without the parts of the program's file, whose number depends on the disk cache.
        "own_memory_mb": round(own_memory, 1),
        "statements_a_second": round(statements / elapsed, 1),
        "busiest_statements": database.busiest(),
    }


async def connect(people):
    lives = [Live(person) for person in people]
    for start in range(0, len(lives), 10):
        await asyncio.gather(*(live.open() for live in lives[start:start + 10]))
    return lives


async def chat(lives, channel, until):
    """Sends messages at a steady pace. Returns the delays until the apps have them."""
    sent, tasks = {}, []

    async def say(person, nonce):
        await person.ask(
            "POST", f"/channels/{channel}/messages", {"body": "hello there", "nonce": nonce}
        )

    number = 0
    while (now := time.perf_counter()) < until:
        nonce = str(uuid.uuid4())
        sent[nonce] = now
        tasks.append(asyncio.create_task(say(lives[number % len(lives)].person, nonce)))
        number += 1
        await asyncio.sleep(max(0, now + 1 / MESSAGES_A_SECOND - time.perf_counter()))
    await asyncio.gather(*tasks)
    await asyncio.sleep(0.5)
    each = [live.arrived[nonce] - start for nonce, start in sent.items() for live in lives]
    last = [max(live.arrived[nonce] for live in lives) - start for nonce, start in sent.items()]
    return {"messages": len(sent), "one_app": spread(each), "last_app": spread(last)}


async def talk(lives, channel, until):
    """A few people take turns, as in a lively call. Each change goes to every app."""
    turn = 0
    while time.perf_counter() < until:
        for number in range(TALKERS):
            talking = (turn + number) % TALKERS < 2
            lives[number].say({"type": "talking", "channel_id": channel, "talking": talking})
        turn += 1
        await asyncio.sleep(1)


async def time_requests(people, asks):
    """Goes from person to person, so that nobody asks for more than the server allows."""
    found = {}
    for name, (method, path, body) in asks.items():
        taken = []
        size = 0
        for number in range(REQUESTS):
            person = people[number % len(people)]
            began = time.perf_counter()
            answer = await person.ask(method, path, body(number) if body else None)
            taken.append(time.perf_counter() - began)
            size = len(json.dumps(answer))
        found[name] = {**spread(taken[10:]), "answer_kb": round(size / 1024, 1)}
    return found


async def measure(options):
    database = Database(options.database)
    database.run(f"DROP DATABASE IF EXISTS {DATABASE} WITH (FORCE)")
    database.run(f"CREATE DATABASE {DATABASE}")
    database.run("CREATE EXTENSION IF NOT EXISTS pg_stat_statements")
    media = FakeMedia()
    media_port = await media.start()
    program = str(Path(options.program).resolve())
    result = {"program_mb": round(os.path.getsize(program) / 1e6, 2)}
    with tempfile.TemporaryDirectory(prefix="null9-speed-") as folder:
        server = Null9(program, options.database, media_port, folder, options.cores)
        result["first_start_ms"] = round(await server.start() * 1000)
        server.stop()
        server_id, people, text, voice = await fill(server, database)
        starts = []
        for _ in range(10):
            starts.append(await server.start())
            server.stop()
        result["start"] = spread(starts)

        # A fresh process, so that nothing from filling it counts.
        await server.start()
        for person in people:
            person.streams = None
        seconds = options.seconds
        scenes = result["scenes"] = {}
        try:
            scenes["nobody"] = await watch(server, database, seconds)

            lives = await connect(people[:IN_CALL])
            scenes["25 apps"] = await watch(server, database, seconds)
            sources = ["MICROPHONE", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]
            identities = [f"{p.id}:{p.session}" for p in people[:IN_CALL]]
            media.put_in_call(voice, identities, sources)

            async def talking(until):
                await talk(lives, voice, until)

            scenes["25 apps, all in one call"] = await watch(server, database, seconds, talking)
            if not all(live.kinds["talking"] and live.kinds["presence"] for live in lives):
                raise RuntimeError("Not every app heard of the call")
            media.calls.clear()

            lives += await connect(people[IN_CALL:])
            scenes["100 apps"] = await watch(server, database, seconds)
            delays = {}

            async def chatting(until):
                delays.update(await chat(lives, text[0], until))

            busy = scenes["100 apps, 5 messages a second"] = await watch(
                server, database, seconds, chatting
            )
            busy["delay"] = delays
            media.put_in_call(voice, identities, sources)
            scenes["100 apps, 25 in one call"] = await watch(server, database, seconds, talking)

            async def moving(until):
                while time.perf_counter() < until:
                    here = len(media.calls[voice]) == IN_CALL
                    media.put_in_call(voice, identities[1:] if here else identities, sources)
                    await asyncio.sleep(1)

            scenes["100 apps, someone joins or leaves the call each second"] = await watch(
                server, database, seconds, moving
            )
            media.calls.clear()

            result["requests"] = await time_requests(people, {
                "open the server": ("GET", f"/servers/{server_id}", None),
                "members": ("GET", f"/servers/{server_id}/members", None),
                "newest 50 messages": ("GET", f"/channels/{text[0]}/messages", None),
                "search 200,000 messages": (
                    "POST", f"/servers/{server_id}/search",
                    lambda n: {"query": f"word{n * 37 % 5000}"},
                ),
            })
            result["peak_memory_mb"] = round(memory_mb(server.process.pid, "VmHWM"), 1)
            for live in lives:
                await live.close()
        finally:
            server.stop()
    database.run(f"DROP DATABASE {DATABASE} WITH (FORCE)")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", help="the null9-server to measure")
    parser.add_argument("--database", required=True, help="address of a PostgreSQL for tests only")
    parser.add_argument("--seconds", type=float, default=6, help="how long to watch each scene")
    parser.add_argument("--cores", default="0,1", help="the processor cores for the server")
    parser.add_argument("--out", help="also write the result to this file")
    options = parser.parse_args()
    result = asyncio.run(measure(options))
    text = json.dumps(result, indent=1)
    if options.out:
        Path(options.out).write_text(text + "\n", encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
