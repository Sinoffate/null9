"""Holds a call in Chromium, which uses the same WebRTC engine as the app."""

import asyncio
import base64
import contextlib
import functools
import http.server
import io
import os
import secrets
import threading
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np
from playwright.async_api import async_playwright
from scipy.io import wavfile

from callbench import analysis, server
from callbench.impair import UdpRelay
from callbench.sounds import RATE

# Chromium plays about 16 streams at once and leaves any others silent without an
# error. Each call uses two.
CALLS_PER_BROWSER = 6

ROOT = Path(__file__).resolve().parent.parent


@dataclass(frozen=True)
class Profile:
    """The Opus settings that a caller sends with."""

    bitrate: int = 96000
    channels: int = 1
    constant: bool = False  # Constant bitrate: every packet has the same size.
    frame_ms: int = 20
    silence_detection: bool = False  # DTX: send almost nothing during pauses.


@dataclass
class Heard:
    sent: np.ndarray
    received: np.ndarray
    test_delay_ms: float
    stats: dict


class _Files(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, sound, **kwargs):
        self._sound = sound
        super().__init__(*args, directory=ROOT, **kwargs)

    def do_GET(self):
        if self.path != "/sound.wav":
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(self._sound)))
        self.end_headers()
        self.wfile.write(self._sound)
        return None

    def log_message(self, *args):
        pass


@contextlib.contextmanager
def _website(sound):
    wav = io.BytesIO()
    wavfile.write(wav, RATE, sound.astype(np.float32))
    site = http.server.ThreadingHTTPServer(
        ("127.0.0.1", 0), functools.partial(_Files, sound=wav.getvalue())
    )
    threading.Thread(target=site.serve_forever, daemon=True).start()
    try:
        yield f"http://127.0.0.1:{site.server_port}"
    finally:
        site.shutdown()
        site.server_close()


@contextlib.asynccontextmanager
async def _browser():
    async with async_playwright() as playwright:
        browser = await playwright.chromium.launch(
            executable_path=os.environ.get("CHROMIUM") or None,
            args=["--autoplay-policy=no-user-gesture-required"],
        )
        try:
            yield browser
        finally:
            await browser.close()


async def hold(keys, sound, profile, impairment, calls=1, encrypted=True):
    """Play `sound` into calls through a running server and return what each one heard.

    The calls run side by side, each in its own room.
    """
    relay = await UdpRelay.start(
        (server.RELAY_IP, 7882), (server.SERVER_IP, 7882), impairment
    )
    try:
        with _website(sound) as address:
            groups = [
                min(CALLS_PER_BROWSER, calls - first)
                for first in range(0, calls, CALLS_PER_BROWSER)
            ]
            outcomes = await asyncio.wait_for(
                asyncio.gather(*(
                    _calls_in_one_browser(size, address, keys, profile, encrypted)
                    for size in groups
                )),
                timeout=len(sound) / RATE + 60,
            )
        if not relay.received:
            raise RuntimeError("The call went around the relay, so its network was not tested")
        same, changed = relay.resent()
        if changed:
            raise RuntimeError(f"{changed} packets were sent again with other contents")
    finally:
        await relay.close()
    outcomes = [outcome for group in outcomes for outcome in group]
    for outcome in outcomes:
        outcome["network"] = {"packets": relay.received, "dropped": relay.dropped, "resent": same}
    return [_heard(outcome) for outcome in outcomes]


async def _calls_in_one_browser(calls, *details):
    async with _browser() as browser:
        return await asyncio.gather(*(_one_call(browser, *details) for _ in range(calls)))


async def _one_call(browser, address, keys, profile, encrypted):
    room = "test-" + secrets.token_hex(4)
    page = await browser.new_page()
    await page.goto(f"{address}/page/index.html")
    outcome = await page.evaluate(
        "options => runCall(options)",
        {
            "url": "ws://127.0.0.1:7880",
            "tokens": [server.token(keys, name, room) for name in ("a", "b")],
            "sound": "/sound.wav",
            "profile": asdict(profile),
            "key": secrets.token_urlsafe(32) if encrypted else None,
        },
    )
    if outcome["errors"] or outcome["encrypted"] != encrypted:
        raise RuntimeError(f"Encryption did not work as asked: {outcome['errors']}")
    return outcome


def _heard(outcome):
    sent, received, direct = (
        np.frombuffer(base64.b64decode(part), dtype=np.float32).astype(np.float64)
        for part in outcome.pop("recording")
    )
    begin = int(np.argmax(np.abs(sent) > 1e-4))
    sent, received, direct = (part[begin:] for part in (sent, received, direct))
    added = analysis.summary(analysis.delays_ms(sent, direct, RATE))
    return Heard(sent, received, added["median"], outcome)
