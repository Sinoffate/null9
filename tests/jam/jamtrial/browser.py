"""The sound path of today: the WebRTC engine that the app uses too, in two browsers."""

import asyncio
import contextlib
import os
import secrets
import threading
from dataclasses import asdict, dataclass
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from playwright.async_api import async_playwright

from callbench import server
from jamtrial import network, sound

HERE = Path(__file__).resolve().parent.parent
PACKAGES = HERE.parent / "media"  # The media tests pin the web client.
SMALL_BLOCK = 128
BITRATE = 128000  # As in page/player.js.
SEAL = 30  # What LiveKit's encryption adds to each packet of sound.


@dataclass(frozen=True)
class Settings:
    """The first value of each is how calls work today."""

    frame_ms: int = 20
    direct: bool = False
    no_waiting: bool = False
    small_buffers: bool = False
    cleaning: bool = True


class _Files(SimpleHTTPRequestHandler):
    def translate_path(self, path):
        root = PACKAGES if path.startswith("/node_modules/") else HERE
        self.directory = str(root)
        return super().translate_path(path)

    def log_message(self, *args):
        pass


@contextlib.contextmanager
def _website():
    site = ThreadingHTTPServer(("127.0.0.1", 0), _Files)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    try:
        yield f"http://127.0.0.1:{site.server_port}"
    finally:
        site.shutdown()
        site.server_close()


async def _open(playwright, stack, env, address, settings):
    small = [f"--audio-buffer-size={SMALL_BLOCK}"] if settings.small_buffers else []
    browser = await playwright.chromium.launch(
        executable_path=os.environ.get("CHROMIUM") or None,
        env=env,
        args=["--autoplay-policy=no-user-gesture-required", "--use-fake-ui-for-media-stream", *small],
        ignore_default_args=["--mute-audio"],
    )
    stack.push_async_callback(browser.close)
    page = await browser.new_page()
    await page.goto(f"{address}/page/index.html")
    return page


async def measure(env, settings, net, music, settle_seconds=5):
    """Holds a call, plays the music through it, and returns what `sound.through` does, and the counts."""
    async with contextlib.AsyncExitStack() as stack:
        address = stack.enter_context(_website())
        playwright = await stack.enter_async_context(async_playwright())
        talker, listener = [await _open(playwright, stack, env, address, settings) for _ in range(2)]
        given = {**asdict(settings), "key": secrets.token_urlsafe(32), "server": not settings.direct}
        if settings.direct:
            await talker.evaluate("o => start(o)", {**given, "role": "talk"})
            await listener.evaluate("o => start(o)", {**given, "role": "listen"})
            offer = await talker.evaluate("offer()")
            answer = await listener.evaluate("sdp => answer(sdp)", network.without_addresses(offer))
            listen = f"{network.RELAY}:47100"
            traffic = stack.enter_context(network.relay(listen, network.own_address(answer), net))
            await talker.evaluate("sdp => accept(sdp)", network.only_address(answer, listen))
        else:
            keys = server.Keys.random()
            await stack.enter_async_context(server.running(keys))
            traffic = stack.enter_context(
                network.relay(f"{server.RELAY_IP}:7882", f"{server.SERVER_IP}:7882", net)
            )
            room = "jam-" + secrets.token_hex(4)
            given["url"] = "ws://127.0.0.1:7880"
            for page, role in ((listener, "listen"), (talker, "talk")):
                await page.evaluate("o => start(o)", {**given, "role": role, "token": server.token(keys, role, room)})
        await asyncio.sleep(settle_seconds)
        before = await listener.evaluate("counts()")
        if not before or not before.get("totalSamplesReceived"):
            raise RuntimeError(f"Nothing arrives: {before} {await talker.evaluate('counts()')}")
        sent, heard, info = await asyncio.to_thread(sound.through, env, music)
        after, talking = await listener.evaluate("counts()"), await talker.evaluate("counts()")
    if after["problems"] or talking["problems"]:
        raise RuntimeError(f"Encryption did not work as asked: {after['problems']} {talking['problems']}")
    seal_and_size = settings.frame_ms * BITRATE // 8000 + SEAL
    if after["bytesReceived"] % seal_and_size:
        raise RuntimeError("The bitrate is not constant")
    if traffic["packets"] < after["packetsReceived"] * (1 if settings.direct else 2):
        raise RuntimeError("The call went around the relay, so its network was not tested")
    return sent, heard, {**info, "before": before, "after": after, "talker": talking, "network": traffic}
