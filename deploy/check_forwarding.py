"""Check that the media server's address helper refuses to forward traffic.

An app may borrow an address from it, but every attempt to reach another machine
through that address must be refused. The file is the server's answer to a join.
"""

import hashlib
import hmac
import ipaddress
import os
import re
import socket
import struct
import sys

MAGIC = 0x2112A442
ALLOCATE, REFRESH, CREATE_PERMISSION, CHANNEL_BIND = 0x003, 0x004, 0x008, 0x009
SUCCESS, ERROR = 0x100, 0x110
USERNAME, INTEGRITY, ERROR_CODE, CHANNEL = 0x006, 0x008, 0x009, 0x00C
PEER, REALM, NONCE, TRANSPORT = 0x012, 0x014, 0x015, 0x019
# The server also gives the first of these for a wrong password.
REFUSED = (401, 403)
# A public address, this machine, home networks, and the address cloud machines use
# to hand out their own secrets.
TARGETS = ["192.0.2.1", "9.9.9.9", "127.0.0.1", "10.0.0.1", "172.17.0.1", "192.168.1.1",
           "169.254.169.254"]


def attribute(kind, value):
    return struct.pack("!HH", kind, len(value)) + value + bytes(-len(value) % 4)


def peer(address):
    number = int(ipaddress.IPv4Address(address)) ^ MAGIC
    return attribute(PEER, struct.pack("!BBHI", 0, 1, 9 ^ (MAGIC >> 16), number))


class Helper:
    def __init__(self, host, port, username, password):
        self.socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.socket.connect((host, port))
        self.socket.settimeout(1)
        self.username, self.password = username, password
        self.realm = self.nonce = None

    def ask(self, method, body):
        """Return None when the request was granted, or the error's number."""
        if self.realm:
            body += (attribute(USERNAME, self.username) + attribute(REALM, self.realm)
                     + attribute(NONCE, self.nonce))
        identifier = os.urandom(12)

        def header(length):
            return struct.pack("!HHI", method, length, MAGIC) + identifier

        if self.realm:
            key = hashlib.md5(b":".join([self.username, self.realm, self.password])).digest()
            signed = header(len(body) + 24) + body
            body += attribute(INTEGRITY, hmac.new(key, signed, hashlib.sha1).digest())
        for _ in range(5):
            self.socket.send(header(len(body)) + body)
            try:
                answer = self.socket.recv(2048)
            except TimeoutError:
                continue
            if answer[4:20] == header(0)[4:20]:
                break
        else:
            sys.exit("FAIL: the address helper does not answer")
        kind, length = struct.unpack("!HH", answer[:4])
        found, at = {}, 20
        while at < 20 + length:
            name, size = struct.unpack("!HH", answer[at:at + 4])
            found[name] = answer[at + 4:at + 4 + size]
            at += 4 + size + -size % 4
        if kind == method | SUCCESS:
            return None
        self.realm = found.get(REALM, self.realm)
        self.nonce = found.get(NONCE, self.nonce)
        return found[ERROR_CODE][2] * 100 + found[ERROR_CODE][3]


def main():
    answer = open(sys.argv[1], "rb").read()
    given = re.search(rb"turn:([0-9.]+):(\d+)\?transport=udp\x12(.)", answer, re.DOTALL)
    if not given:
        sys.exit("FAIL: the join's answer names no address helper")
    at = given.end()
    username = answer[at:at + given[3][0]]
    at += len(username)
    password = answer[at + 2:at + 2 + answer[at + 1]]
    helper = Helper(given[1].decode(), int(given[2]), username, password)

    udp = attribute(TRANSPORT, bytes([17, 0, 0, 0]))
    helper.ask(ALLOCATE, udp)
    refused = helper.ask(ALLOCATE, udp)
    if refused:
        sys.exit(f"FAIL: could not borrow an address, so nothing was tested: {refused}")
    for number, target in enumerate(TARGETS):
        channel = attribute(CHANNEL, struct.pack("!HH", 0x4000 + number, 0))
        for method, body in [(CREATE_PERMISSION, peer(target)),
                             (CHANNEL_BIND, channel + peer(target))]:
            result = helper.ask(method, body)
            if result is None:
                sys.exit(f"FAIL: the server would forward traffic to {target}")
            if result not in REFUSED:
                sys.exit(f"FAIL: expected a refusal for {target}, got error {result}")
            # So it was the address that was refused, and not the password.
            if helper.ask(REFRESH, b"") is not None:
                sys.exit("FAIL: the borrowed address was lost, so the refusal says nothing")


main()
