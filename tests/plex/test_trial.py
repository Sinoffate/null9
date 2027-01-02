#!/usr/bin/env python3
"""Checks the trial against a made-up Plex. Needs no network."""
import json
import os
import sys
import unittest
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import trial  # noqa: E402

HOME = "https://10-0-0-5.secret.plex.direct:32400"
ACCOUNT, SHARED = "account-token", "shared-token"


class FakePlex:
    def __init__(self, shared_opens=False, same=False, path=""):
        self.sent = []
        self.first = b"session/a-1/base/index.m3u8\n"
        self.shared_opens = shared_opens
        self.server_token = ACCOUNT if same else SHARED
        self.uri = HOME + path

    def send(self, origin, path, headers, method="GET", most=0):
        token = headers.get("X-Plex-Token")
        self.sent.append((method, origin, path, token))
        at = urllib.parse.urlsplit(path).path
        if origin == trial.PLEX:
            return self.plex(method, at, token)
        films = [{"ratingKey": "123", "title": "Secret film", "Media": [{
            "container": "mkv", "videoCodec": "hevc", "audioCodec": "eac3",
            "Part": [{"key": "/library/parts/9/1700000000/file.mkv"}]}]}]
        if at == "/library/sections":
            return 200, json.dumps({"MediaContainer": {"Directory": [
                {"key": "1", "type": "movie", "title": "Secret library"}]}}).encode()
        if at == "/library/sections/1/all":
            return 200, json.dumps({"MediaContainer": {"Metadata": films}}).encode()
        if at.startswith("/library/parts/"):
            return 206, b"x" * 1000
        if at.endswith("/decision"):
            return 200, b'{"generalDecisionCode": 1001, "title": "Secret film"}'
        if at.endswith("start.m3u8"):
            if not headers.get("X-Plex-Platform"):
                return 400, b""
            return 200, b"#EXTM3U\n#EXT\n" + self.first
        if at.endswith("/session/a-1/base/index.m3u8"):
            return 200, b"#EXTM3U\n00000.ts\n"
        if at.endswith("/session/a-1/base/00000.ts"):
            return 200, b"\x47abc"
        return 200, b""

    def plex(self, method, at, token):
        if at == "/api/v2/pins":
            return 201, b'{"id": 5, "code": "abc", "expiresIn": 100}'
        if at == "/api/v2/pins/5":
            return 200, json.dumps({"authToken": ACCOUNT}).encode()
        if method == "DELETE":
            return 204, b""
        if token == SHARED and not self.shared_opens:
            return 401, b"{}"
        if at == "/api/v2/resources":
            return 200, json.dumps([{
                "provides": "server", "name": "Secret server", "owned": False,
                "clientIdentifier": "a1" * 20, "accessToken": self.server_token,
                "connections": [{"uri": self.uri, "local": True, "relay": False}]}]).encode()
        return 200, b'{"email": "secret@example.org"}'


def run(plex):
    lines = []
    worked = trial.Trial(plex, lines.append, open_page=lambda _: True, pause=0).run()
    return worked, "\n".join(lines)


class TrialTest(unittest.TestCase):
    def test_passes_and_tells_nothing_private(self):
        plex = FakePlex()
        worked, text = run(plex)
        self.assertTrue(worked, text)
        self.assertIn("its token does not open the account", text)
        self.assertIn("hevc 1", text)
        self.assertIn("general 1001", text)
        self.assertIn("ok   gives the film as H.264 and AAC", text)
        for private in ("ecret", ACCOUNT, SHARED, "plex.direct", "a1a1", "123"):
            self.assertNotIn(private, text)
        self.assertEqual(plex.sent[-1][0], "DELETE")

    def test_the_account_token_goes_only_to_plex(self):
        for plex in (FakePlex(), FakePlex(shared_opens=True), FakePlex(same=True)):
            run(plex)
            for _, origin, path, token in plex.sent:
                if origin != trial.PLEX:
                    self.assertEqual(token, SHARED)
                self.assertNotIn("token", path.lower())

    def test_says_if_the_design_does_not_hold(self):
        worked, text = run(FakePlex(shared_opens=True))
        self.assertFalse(worked)
        self.assertIn("FAIL its token opens /api/v2/user", text)
        worked, text = run(FakePlex(same=True))
        self.assertFalse(worked)
        self.assertIn("FAIL someone else's server has a token of its own", text)

    def test_follows_no_list_to_another_place(self):
        for first in (b"https://example.org/a.ts", b"//example.org/a.ts", b"/a.ts", b"../a.ts", b""):
            plex = FakePlex()
            plex.first = first
            worked, text = run(plex)
            self.assertFalse(worked)
            self.assertIn("FAIL gives the film", text)
            self.assertFalse([path for _, _, path, _ in plex.sent if path.endswith(".ts")])
            starts = sum("start.m3u8" in path for _, _, path, _ in plex.sent)
            self.assertEqual(starts, sum("/stop?" in path for _, _, path, _ in plex.sent))

    def test_leaves_out_addresses_with_more_than_a_host(self):
        plex = FakePlex(path="/elsewhere")
        worked, _ = run(plex)
        self.assertFalse(worked)
        self.assertTrue(all(origin == trial.PLEX for _, origin, _, _ in plex.sent))
        for wrong in ("http://a.b", "https://u@a.b", "https://a.b/?q", "https://a.b:x", "https://"):
            self.assertFalse(trial.is_origin(wrong), wrong)


if __name__ == "__main__":
    unittest.main()
