"""Runs the pinned LiveKit server with the settings that Null9 ships."""

import asyncio
import contextlib
import copy
import io
import os
import platform
import secrets
import tarfile
import tempfile
import time
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

import jwt
import yaml

from callbench import downloads

VERSION = "1.14.1"
SHA256 = {
    "x86_64": ("amd64", "29343c0fec9fd0ef87e68fd339eb7aae4b8c9c22217db7b5695bb0290f91eb54"),
    "aarch64": ("arm64", "b1c0e69aee187f43b31bf819abd269458a1d592cea10a6b2e7b839739740d21b"),
}
SHIPPED_CONFIG = Path(__file__).resolve().parents[3] / "deploy/livekit.yaml"

# The server listens on one loopback address and tells clients to use another,
# where the relay is. Nothing else listens there, so no call can go around it.
# LiveKit needs an address that a network interface really has, and every machine
# has 127.0.0.1. The relay's sockets work with any address that starts with 127.
SERVER_IP = "127.0.0.1"
RELAY_IP = "127.0.0.2"
TOKEN_SECONDS = 300


@dataclass(frozen=True)
class Keys:
    key: str
    secret: str = field(repr=False)

    @classmethod
    def random(cls):
        return cls("test" + secrets.token_hex(4), secrets.token_urlsafe(32))


def token(keys, identity, room):
    now = int(time.time())
    claims = {
        "iss": keys.key,
        "sub": identity,
        "nbf": now,
        "exp": now + TOKEN_SECONDS,
        "video": {"roomJoin": True, "room": room},
    }
    return jwt.encode(claims, keys.secret, algorithm="HS256")


def local_config(shipped):
    config = copy.deepcopy(shipped)
    config["rtc"].update(
        node_ip=RELAY_IP,
        advertise_internal_ip=False,
        tcp_port=0,
        enable_loopback_candidate=True,
        ips={"includes": [f"{SERVER_IP}/32"]},
    )
    return config


def binary():
    architecture, sha256 = SHA256[platform.machine()]
    archive = downloads.fetch(
        f"https://github.com/livekit/livekit/releases/download/v{VERSION}/"
        f"livekit_{VERSION}_linux_{architecture}.tar.gz",
        sha256,
    )
    with tarfile.open(fileobj=io.BytesIO(archive.read_bytes())) as files:
        return files.extractfile("livekit-server").read()


@contextlib.asynccontextmanager
async def running(keys, config=None, before=()):
    """Start the server and yield its process. `before` goes in front of the command."""
    if config is None:
        config = local_config(yaml.safe_load(SHIPPED_CONFIG.read_text(encoding="utf-8")))
    with tempfile.TemporaryDirectory(prefix="null9-media-") as folder:
        program = Path(folder, "livekit-server")
        program.write_bytes(binary())
        program.chmod(0o700)
        settings = Path(folder, "livekit.yaml")
        settings.write_text(yaml.safe_dump(config), encoding="utf-8")
        with open(Path(folder, "log"), "w+", encoding="utf-8") as log:
            process = await asyncio.create_subprocess_exec(
                *before, program, "--config", settings,
                env={**os.environ, "LIVEKIT_KEYS": f"{keys.key}: {keys.secret}"},
                stdout=log, stderr=log,
            )
            try:
                await _answering(process, config["port"])
                yield process
            except Exception as error:
                log.seek(0)
                error.add_note(f"The LiveKit server's log ends with:\n{log.read()[-2000:]}")
                raise
            finally:
                await _stop(process)


async def _stop(process):
    if process.returncode is None:
        process.terminate()
    try:
        await asyncio.wait_for(process.wait(), timeout=5)
    except TimeoutError:  # It can hang when stopped just after it started.
        process.kill()
        await process.wait()


async def _answering(process, port):
    for _ in range(100):
        if process.returncode is not None:
            raise RuntimeError("The LiveKit server stopped")
        with contextlib.suppress(OSError):
            await asyncio.to_thread(
                lambda: urllib.request.urlopen(f"http://127.0.0.1:{port}", timeout=1).close()
            )
            return
        await asyncio.sleep(0.1)
    raise RuntimeError("The LiveKit server did not answer within 10 seconds")
