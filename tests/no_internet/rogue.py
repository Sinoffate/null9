"""A device that took the server's address. It writes down everything that it gets."""

import socket
import ssl
import sys
from pathlib import Path

certificate, key, log, *port = sys.argv[1:]
context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
context.load_cert_chain(certificate, key)
asked = []
context.sni_callback = lambda _, name, __: asked.append(name)
listener = socket.create_server(("0.0.0.0", int(*port or [443])))
result = Path(log)
result.write_text("nobody came")
while True:
    plain, _ = listener.accept()
    plain.settimeout(5)
    try:
        with context.wrap_socket(plain, server_side=True) as secure:
            got = f"{len(secure.recv(65536))} bytes of the request"
    except OSError as error:
        got = f"nothing but the name, and then: {error}"
    result.write_text(f"names {asked}, {got}")
