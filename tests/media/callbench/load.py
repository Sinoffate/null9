"""Fills one call with simulated people and measures the LiveKit server."""

import argparse
import asyncio
import contextlib
import copy
import io
import os
import platform
import re
import secrets
import statistics
import sys
import tarfile
import tempfile
import time
import urllib.request
from dataclasses import dataclass
from pathlib import Path

import yaml

from callbench import downloads, server

# LiveKit's own command-line tool, which plays the people.
VERSION = "2.20.2"
SHA256 = {
    "x86_64": ("amd64", "41c390c706c4423d02c514918bcbcad2da0d1336d06ac7d62f74e04392925c0b"),
    "aarch64": ("arm64", "89a7db39ba371bb64808c8961f892895953ddf0fcd3f514c750d367ec92dfc39"),
}

LISTENERS = 24
TALKERS = 5
# The tool cannot send one 5 Mbps stream. These four add up to a little more than that.
# One of them alone is a little more than a share in its small size.
VIDEOS = 4
# The tool lets nobody receive more videos than this.
MOST_VIDEOS = 25

METRICS_PORT = 6789
METRICS_USER = "loadtest"
SAMPLE_SECONDS = 10
# LiveKit reserves memory in its first minutes. That is not a leak.
WARM_UP_SECONDS = 600
HOUR = 3600


@dataclass(frozen=True)
class Sample:
    seconds: float
    cpu_seconds: float
    memory_mb: float
    packets: float
    sent_bytes: float


@dataclass(frozen=True)
class Result:
    cpu: float
    memory_mb: float
    growth: float | None
    packets_a_second: float
    mbps: float


def total(metrics, name, label=""):
    """Add up every line of one number in Prometheus's text format."""
    lines = re.findall(rf"^{name}(?:{{(.*)}})? (\S+)$", metrics, re.MULTILINE)
    return sum(float(value) for labels, value in lines if label in labels)


def summary(samples, cores):
    first, last = samples[0], samples[-1]
    seconds = last.seconds - first.seconds
    return Result(
        cpu=(last.cpu_seconds - first.cpu_seconds) / seconds / cores,
        memory_mb=max(one.memory_mb for one in samples),
        growth=_growth(samples),
        packets_a_second=(last.packets - first.packets) / seconds,
        mbps=(last.sent_bytes - first.sent_bytes) * 8 / seconds / 1e6,
    )


def _growth(samples):
    """How much memory grew in the last hour, or None when the run was too short."""
    end = samples[-1].seconds
    if end - samples[0].seconds < WARM_UP_SECONDS + HOUR:
        return None

    def around(moment):
        return statistics.median(
            one.memory_mb for one in samples if abs(one.seconds - moment) <= 60
        )

    return around(end) / around(end - HOUR) - 1


def misses(result):
    """The targets in docs/plans/step-2-voice-proof.md that were missed."""
    return [
        name
        for name, missed in {
            "processor": result.cpu > 0.5,
            "memory": result.memory_mb > 1024,
            "memory growth": result.growth is not None and result.growth >= 0.1,
        }.items()
        if missed
    ]


def config(shipped, address, password):
    """The shipped settings, reachable at one address, with LiveKit's own numbers on."""
    changed = copy.deepcopy(shipped)
    changed["bind_addresses"] = list(dict.fromkeys(["127.0.0.1", address]))
    changed["rtc"].update(node_ip=address, enable_loopback_candidate=address == "127.0.0.1")
    changed["prometheus"] = {
        "port": METRICS_PORT, "username": METRICS_USER, "password": password,
    }
    return changed


@dataclass(frozen=True)
class Call:
    """Who is in the call, and what they send."""

    listeners: int = LISTENERS
    cameras: int = 0
    shares: int = 1
    small_shares: int = 0

    @property
    def videos(self):
        return self.cameras or self.shares * VIDEOS + self.small_shares

    @property
    def senders(self):
        """Those who send video talk, too, as far as enough people talk."""
        return max(TALKERS, self.videos)

    @property
    def options(self):
        return [
            "--listeners", str(self.listeners), "--cameras", str(self.cameras),
            "--shares", str(self.shares), "--small-shares", str(self.small_shares),
        ]


def people(tool, address, seconds, call=Call()):
    # Cameras go out in three sizes, and everyone asks for the size of a small tile. One
    # share goes out in one size, to everyone.
    kind = ["--video-codec", "h264", "--no-simulcast", "--layout", "5x5"]
    if call.cameras:
        kind = ["--video-codec", "vp8", "--layout", "4x4"]
    return [
        str(tool), "perf", "load-test", "--yes", "--url", f"ws://{address}:7880",
        "--room", "load", "--duration", f"{seconds}s", "--num-per-second", "10",
        "--subscribers", str(call.listeners), "--audio-publishers", str(TALKERS),
        "--video-publishers", str(call.videos), *kind,
    ]


def environment(keys):
    return {
        "LIVEKIT_API_KEY": keys.key,
        "LIVEKIT_API_SECRET": keys.secret,
        "LIVEKIT_LEGACY_AUTH": "1",
    }


@contextlib.contextmanager
def tool():
    architecture, sha256 = SHA256[platform.machine()]
    archive = downloads.fetch(
        f"https://github.com/livekit/livekit-cli/releases/download/v{VERSION}/"
        f"lk_{VERSION}_linux_{architecture}.tar.gz",
        sha256,
    )
    with tempfile.TemporaryDirectory(prefix="null9-load-") as folder:
        program = Path(folder, "lk")
        with tarfile.open(fileobj=io.BytesIO(archive.read_bytes())) as files:
            program.write_bytes(files.extractfile("lk").read())
        program.chmod(0o700)
        yield program


def cores(text):
    """Turn 0,1 or 0-1 into a set of processor cores."""
    found = set()
    for part in text.split(","):
        first, _, last = part.partition("-")
        found.update(range(int(first), int(last or first) + 1))
    return found


class Meter:
    def __init__(self, process, password):
        self._process = Path("/proc", str(process.pid))
        login = urllib.request.HTTPPasswordMgrWithDefaultRealm()
        self._url = f"http://127.0.0.1:{METRICS_PORT}/metrics"
        login.add_password(None, self._url, METRICS_USER, password)
        self._opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}), urllib.request.HTTPBasicAuthHandler(login)
        )

    def metrics(self):
        with self._opener.open(self._url, timeout=5) as response:
            return response.read().decode()

    def people(self):
        return total(self.metrics(), "livekit_participant_total")

    def sample(self):
        metrics = self.metrics()
        # The name before the last bracket can hold spaces. User and system time follow.
        times = (self._process / "stat").read_text().rpartition(")")[2].split()[11:13]
        memory = re.search(r"VmRSS:\s+(\d+) kB", (self._process / "status").read_text())
        return Sample(
            seconds=time.monotonic(),
            cpu_seconds=sum(map(int, times)) / os.sysconf("SC_CLK_TCK"),
            memory_mb=int(memory[1]) / 1024,
            packets=total(metrics, "livekit_packet_total"),
            sent_bytes=total(metrics, "livekit_packet_bytes", 'direction="outgoing"'),
        )


async def until(condition, seconds, problem):
    deadline = time.monotonic() + seconds
    while not await asyncio.to_thread(condition):
        if time.monotonic() > deadline:
            raise TimeoutError(problem)
        await asyncio.sleep(1)


async def measure(meter, seconds, everyone):
    samples = [await asyncio.to_thread(meter.sample)]
    while samples[-1].seconds - samples[0].seconds < seconds:
        await asyncio.sleep(SAMPLE_SECONDS)
        samples.append(await asyncio.to_thread(meter.sample))
        if await asyncio.to_thread(meter.people) < everyone:
            raise RuntimeError("Someone left the call before the test was over")
    return samples


def call_of(options):
    return Call(options.listeners, options.cameras, options.shares, options.small_shares)


async def run(options):
    keys = server.Keys.random()
    password = secrets.token_urlsafe(16)
    shipped = yaml.safe_load(server.SHIPPED_CONFIG.read_text(encoding="utf-8"))
    address = options.listen or "127.0.0.1"
    seconds = options.minutes * 60
    call = call_of(options)
    everyone = call.listeners + call.senders
    # They stay a little longer than the measurement takes.
    stay = seconds + 60
    held_to = ["taskset", "--cpu-list", options.server_cores]
    async with server.running(keys, config(shipped, address, password), held_to) as process:
        meter = Meter(process, password)
        if options.listen:
            settings = " ".join(f"{name}={value}" for name, value in environment(keys).items())
            print("Run this on the other machine, in tests/media. Its keys only fit this test:")
            print(f"{settings} .venv/bin/python -m callbench.load --join {address} "
                  f"--minutes {options.minutes} {' '.join(call.options)}", flush=True)
            await until(lambda: meter.people() >= everyone, 1800, "Nobody joined")
            return await measure(meter, seconds, everyone)
        with tool() as program:
            others = os.sched_getaffinity(0) - cores(options.server_cores)
            if not others:
                raise SystemExit("The people need processor cores of their own. Use --listen.")
            joined = await asyncio.create_subprocess_exec(
                "taskset", "--cpu-list", ",".join(map(str, sorted(others))),
                *people(program, address, stay, call),
                env={**os.environ, **environment(keys)},
                stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL,
            )
            try:
                await until(
                    lambda: meter.people() >= everyone, 60, "Not everyone could join"
                )
                return await measure(meter, seconds, everyone)
            finally:
                if joined.returncode is None:
                    joined.terminate()
                await joined.wait()


def lines(result, seconds, core_count):
    growth = "not measured, needs 70 minutes" if result.growth is None else f"{result.growth:.1%}"
    return [
        f"Measured for {seconds / 60:.0f} minutes on {core_count} processor cores",
        f"  Processor        {result.cpu:.0%} (target: 50% or less)",
        f"  Most memory      {result.memory_mb:.0f} MB (target: 1024 MB or less)",
        f"  Growth in 1 hour {growth} (target: under 10%)",
        f"  Packets          {result.packets_a_second:,.0f} a second, in and out",
        f"  Sent             {result.mbps:.0f} Mbps",
    ]


def arguments():
    parser = argparse.ArgumentParser(prog="callbench.load", description=__doc__)
    parser.add_argument("--minutes", type=int, default=10,
                        help="how long to measure. Memory growth needs 70")
    parser.add_argument("--cameras", type=int, default=0, metavar="NUMBER",
                        help="this many people with a camera, in place of the screen share")
    parser.add_argument("--shares", type=int, default=1, metavar="NUMBER",
                        help="this many screen shares in their full size")
    parser.add_argument("--small-shares", type=int, default=0, metavar="NUMBER",
                        help="this many more in the small size that tiles get")
    parser.add_argument("--listeners", type=int, default=LISTENERS, metavar="NUMBER",
                        help="how many people receive everything")
    parser.add_argument("--server-cores", default="0,1", metavar="LIST",
                        help="processor cores that the server may use, such as 0,1")
    where = parser.add_mutually_exclusive_group()
    where.add_argument("--listen", metavar="ADDRESS",
                       help="wait at this address of this machine for people from another one")
    where.add_argument("--join", metavar="ADDRESS",
                       help="send the people to a server that another machine runs")
    return parser.parse_args()


def main():
    options = arguments()
    if call_of(options).videos > MOST_VIDEOS:
        raise SystemExit(f"One person can receive {MOST_VIDEOS} videos at most, and a share in "
                         f"its full size is {VIDEOS}.")
    if options.join:
        with tool() as program:
            return asyncio.run(_join(program, options))
    samples = asyncio.run(run(options))
    core_count = len(cores(options.server_cores))
    result = summary(samples, core_count)
    print("\n".join(lines(result, samples[-1].seconds - samples[0].seconds, core_count)))
    missed = misses(result)
    if missed:
        print("Missed:", ", ".join(missed))
    return 1 if missed else 0


async def _join(program, options):
    # Its own table at the end shows the packets that each person lost.
    process = await asyncio.create_subprocess_exec(
        *people(program, options.join, options.minutes * 60 + 60, call_of(options))
    )
    return await process.wait()


if __name__ == "__main__":
    sys.exit(main())
