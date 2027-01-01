"""Takes encrypted connections for the test servers, as Caddy does for a real one.

usage: tunnel.py <certificate> <key> <address> <port>=<port behind it>...
"""

import asyncio
import contextlib
import ssl
import sys


async def pass_on(reader, writer):
    with contextlib.suppress(OSError):
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    writer.close()


def to(port):
    async def connected(reader, writer):
        try:
            behind_reader, behind_writer = await asyncio.open_connection("127.0.0.1", port)
        except OSError:
            writer.close()
            return
        await asyncio.gather(pass_on(reader, behind_writer), pass_on(behind_reader, writer))

    return connected


async def main(certificate, key, address, *ports):
    context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    context.load_cert_chain(certificate, key)
    servers = []
    for pair in ports:
        outside, behind = map(int, pair.split("="))
        servers.append(await asyncio.start_server(to(behind), address, outside, ssl=context))
    await asyncio.gather(*(server.serve_forever() for server in servers))


if __name__ == "__main__":
    asyncio.run(main(*sys.argv[1:]))
