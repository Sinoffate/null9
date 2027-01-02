#!/usr/bin/env python3
"""Tries what watching Plex together needs from Plex. See README.md.

Needs only Python 3.9 or newer. It writes plex-trial.txt, without names, addresses or tokens.
"""
import http.client
import json
import re
import secrets
import ssl
import sys
import time
import urllib.parse
import uuid
import webbrowser
from collections import Counter

PLEX = "https://plex.tv"
SERVER_ID = re.compile(r"[0-9a-f]{40}")
FILM_ID = re.compile(r"[0-9]{1,10}")
PART = re.compile(r"/library/parts/[0-9]+/[0-9]+/file\.[A-Za-z0-9]{1,8}")
MOST_BYTES = 32 * 1024 * 1024


ENTRY = re.compile(r"[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*\.(m3u8|ts)")
PROFILE = ("add-transcode-target(type=videoProfile&context=streaming&protocol=hls"
           "&container=mpegts&videoCodec=h264&audioCodec=aac)")
OWN = {"X-Plex-Version": "1", "X-Plex-Platform": "Generic", "X-Plex-Platform-Version": "1",
       "X-Plex-Device": "PC"}
# Each way to ask: its name, more headers and more of the query.
WAYS = (
    ("with its system and a profile", {**OWN, "X-Plex-Client-Profile-Name": "generic",
                                       "X-Plex-Client-Profile-Extra": PROFILE}, {}),
    ("with its system and a profile in the address", OWN, {
        "X-Plex-Platform": "Generic", "X-Plex-Client-Profile-Name": "generic",
        "X-Plex-Client-Profile-Extra": PROFILE}),
    ("with only its system", OWN, {}),
    ("with the system that other open programs name", {"X-Plex-Platform": "Chrome"},
     {"X-Plex-Platform": "Chrome"}),
)


class Problem(Exception):
    """Something that ends one part of the trial. Its text holds nothing private."""


class Web:
    """Sends requests over HTTPS with a checked certificate, and follows no redirect."""

    def __init__(self):
        self.tls = ssl.create_default_context()

    def send(self, origin, path, headers, method="GET", most=MOST_BYTES):
        """Answers with the status and at most `most` bytes."""
        where = urllib.parse.urlsplit(origin)
        line = http.client.HTTPSConnection(
            where.hostname, where.port or 443, timeout=10, context=self.tls)
        try:
            line.request(method, path, headers=headers)
            answer = line.getresponse()
            return answer.status, answer.read(most)
        except ssl.SSLCertVerificationError:
            raise Problem("the certificate is not valid") from None
        except (OSError, http.client.HTTPException) as error:
            # Its own text could name the address.
            raise Problem(f"no connection ({type(error).__name__})") from None
        finally:
            line.close()


def plain(kind):
    """The name of a kind of file, picture or sound, in letters that can't hold anything else."""
    return re.sub(r"[^a-z0-9-]", "?", str(kind or "?").lower())[:12]


def needs_change(film):
    """Whether a film has one file, and its picture or sound isn't the kind that we ask for."""
    media = film.get("Media", [])
    return bool(media) and (media[0].get("videoCodec") != "h264"
                            or media[0].get("audioCodec") != "aac")


def entry(playlist):
    """The first address in a list of pieces, if it stays below the list's own folder."""
    for line in playlist.decode("utf-8", "replace").splitlines():
        if line.strip() and not line.startswith("#"):
            return line.strip() if ENTRY.fullmatch(line.strip()) else None
    return None


def is_origin(text):
    """Whether an address from Plex is only HTTPS, a host and a port, as the app asks too."""
    try:
        at = urllib.parse.urlsplit(text)
        port = at.port
    except ValueError:
        return False
    return (at.scheme == "https" and bool(at.hostname) and at.username is None
            and at.path in ("", "/") and not at.query and not at.fragment
            and (port is None or port > 0))


class Trial:
    def __init__(self, web, say, open_page=webbrowser.open, pause=2):
        self.web, self.say, self.open_page, self.pause = web, say, open_page, pause
        self.failed = False
        self.token = None
        self.client = secrets.token_hex(16)

    def check(self, is_right, text):
        self.failed |= not is_right
        self.say(f"{'ok  ' if is_right else 'FAIL'} {text}")
        return is_right

    def headers(self, token=None, **more):
        known = {
            "Accept": "application/json",
            "X-Plex-Product": "Null9 trial",
            "X-Plex-Client-Identifier": self.client,
            "X-Plex-Device-Name": "Null9 trial",
        }
        return {**known, **({"X-Plex-Token": token} if token else {}), **more}

    def ask(self, origin, path, token=None, method="GET", expect=(200,)):
        status, body = self.web.send(origin, path, self.headers(token), method)
        if status not in expect:
            raise Problem(f"answer {status}")
        try:
            return json.loads(body)
        except ValueError:
            raise Problem("the answer is no JSON") from None

    def sign_in(self):
        pin = self.ask(PLEX, "/api/v2/pins?strong=true", method="POST", expect=(201,))
        page = "https://app.plex.tv/auth#?" + urllib.parse.urlencode({
            "clientID": self.client, "code": pin["code"],
            "context[device][product]": "Null9 trial"})
        print(f"\nSign in on Plex's page. If none opened, open this one:\n{page}\n")
        self.open_page(page)
        until = time.monotonic() + min(pin["expiresIn"], 900)
        while time.monotonic() < until:
            time.sleep(self.pause)
            try:
                self.token = self.ask(PLEX, f"/api/v2/pins/{int(pin['id'])}").get("authToken")
            except Problem:
                continue
            if self.token:
                return
        raise Problem("nobody signed in")

    def opens_account(self, token):
        """Whether a token lets its holder read the account. It asks only Plex."""
        opened = []
        for path in ("/api/v2/user", "/api/v2/resources", "/api/v2/devices"):
            status, body = self.web.send(PLEX, path, self.headers(token))
            self.say(f"     {path} answers {status}")
            if status == 200 and body.strip() not in (b"", b"[]", b"{}"):
                opened.append(path)
        return opened

    def servers(self):
        listed = self.ask(PLEX, "/api/v2/resources?includeHttps=1&includeRelay=1", self.token)
        found = [one for one in listed if "server" in one.get("provides", "").split(",")]
        self.say(f"     Plex lists {len(found)} servers")
        for number, one in enumerate(found, 1):
            self.server(number, one)

    def server(self, number, one):
        owned = one.get("owned") is True
        token = one.get("accessToken") or ""
        self.say(f"\nServer {number}, {'their own' if owned else 'of someone else'}")
        self.check(bool(SERVER_ID.fullmatch(one.get("clientIdentifier", ""))),
                   "its id has 40 characters, 0 to 9 and a to f")
        same = secrets.compare_digest(token.encode(), self.token.encode())
        self.say(f"     its token {'is' if same else 'is not'} the one of the account")
        if not token:
            self.check(False, "it has a token")
            return
        if not owned:
            # What the design depends on.
            self.check(not same, "someone else's server has a token of its own")
            if same:
                return
        if not same:
            opened = self.opens_account(token)
            self.check(owned or not opened, "its token does not open the account"
                       if not opened else f"its token opens {', '.join(opened)}")
        reached = self.reach(one.get("connections", []), token)
        if reached:
            self.films(reached, token)

    def reach(self, connections, token):
        """The first address that answers, those at home before others and relays last."""
        kinds = Counter()
        first = None
        for one in sorted(connections, key=lambda at: (at.get("relay") is True,
                                                       at.get("local") is not True)):
            kind = ("relay" if one.get("relay") else "at home" if one.get("local")
                    else "from outside")
            if not is_origin(one.get("uri", "")):
                kinds[f"{kind}, no plain HTTPS"] += 1
                continue
            start = time.monotonic()
            try:
                self.ask(one["uri"], "/library/sections", token)
            except Problem as problem:
                self.say(f"     {kind}: {problem}")
                continue
            self.say(f"     {kind}: answers after {(time.monotonic() - start) * 1000:.0f} ms")
            first = first or one["uri"]
        for kind, count in kinds.items():
            self.say(f"     {count} left out: {kind}")
        self.check(first is not None, "one of its addresses answers over checked HTTPS")
        return first

    def films(self, origin, token):
        sections = self.ask(origin, "/library/sections", token)["MediaContainer"]
        section = next((one["key"] for one in sections.get("Directory", [])
                        if one.get("type") == "movie" and FILM_ID.fullmatch(str(one["key"]))), None)
        if section is None:
            self.say("     no films here")
            return
        films = self.ask(origin, f"/library/sections/{section}/all?type=1"
                         "&X-Plex-Container-Start=0&X-Plex-Container-Size=200",
                         token)["MediaContainer"].get("Metadata", [])
        if not films:
            self.say("     no films here")
            return
        ids = [str(film.get("ratingKey", "")) for film in films]
        self.check(all(FILM_ID.fullmatch(one) for one in ids),
                   f"the ids of {len(ids)} films are up to 10 digits")
        kinds = {"file": "container", "picture": "videoCodec", "sound": "audioCodec"}
        for name, key in kinds.items():
            counts = Counter(plain(media.get(key))
                             for film in films for media in film.get("Media", []))
            self.say(f"     kinds of {name}: " + ", ".join(
                f"{kind} {count}" for kind, count in counts.most_common(8)))
        self.play(origin, token, films)

    def play(self, origin, token, films):
        """Reads a little of one film as it is, and of one as the server changes it."""
        film = films[0]
        try:
            part = film["Media"][0]["Part"][0]["key"]
        except (KeyError, IndexError):
            self.say("     the first film has no file")
            return
        if not self.check(bool(PART.fullmatch(part)), "the address of its file has the known form"):
            return
        most = 4 * 1024 * 1024
        start = time.monotonic()
        try:
            status, body = self.web.send(
                origin, part, self.headers(token, Range=f"bytes=0-{most - 1}"), most=most)
        except Problem as problem:
            self.check(False, f"reads the file: {problem}")
            return
        speed = len(body) * 8 / 1e6 / max(time.monotonic() - start, 0.001)
        self.check(status == 206, f"reads a part of the file: answer {status}, {speed:.0f} Mbit/s")
        self.convert(origin, token, next(filter(needs_change, films), film))

    def convert(self, origin, token, film):
        """Asks for a film in another form in several ways, until the server agrees to one."""
        media = film["Media"][0]
        self.say("     asks for a film as H.264 and AAC that is " + " and ".join(
            plain(media.get(key)) for key in ("videoCodec", "audioCodec")))
        for name, system, more in WAYS:
            session = str(uuid.uuid4())
            query = urllib.parse.urlencode({
                "path": f"/library/metadata/{int(film['ratingKey'])}", "protocol": "hls",
                "mediaIndex": 0, "partIndex": 0, "offset": 60, "fastSeek": 1, "copyts": 1,
                "directPlay": 0, "directStream": 1, "subtitles": "none",
                "videoResolution": "1280x720", "maxVideoBitrate": 4000,
                "session": session, "transcodeSessionId": session, **more})
            headers = self.headers(token, **{**system, "X-Plex-Session-Identifier": session})
            try:
                if self.converts(origin, name, query, headers):
                    self.check(True, f"gives the film as H.264 and AAC, {name}")
                    return
            except Problem as problem:
                self.say(f"     {name}: {problem}")
            finally:
                try:
                    self.web.send(
                        origin, f"/video/:/transcode/universal/stop?session={session}", headers)
                except Problem:
                    self.say("     stopping it failed, so the server stops it by itself")
        self.check(False, "gives the film as H.264 and AAC")

    def converts(self, origin, name, query, headers):
        """Whether one way leads to a piece of the film."""
        at = "/video/:/transcode/universal/"
        status, body = self.web.send(origin, f"{at}decision?{query}", headers)
        codes = re.findall(rb'"(general|transcode)DecisionCode":\s*(\d{1,5})', body)
        self.say(f"     {name}: decision {status}" + "".join(
            f", {kind.decode()} {code.decode()}" for kind, code in codes))
        start = time.monotonic()
        headers = {**headers, "Accept": "*/*"}
        status, body = self.web.send(origin, f"{at}start.m3u8?{query}", headers)
        self.say(f"     {name}: start {status}")
        if status != 200:
            return False
        # The first list names a second one, and that one the pieces.
        folder, line = at, entry(body)
        for _ in range(2):
            if not line:
                self.say(f"     {name}: a list has no entry of the known form")
                return False
            path = folder + line
            folder = path.rpartition("/")[0] + "/"
            if line.endswith(".ts"):
                break
            status, body = self.web.send(origin, path, headers)
            line = entry(body) if status == 200 else None
        if not line or not line.endswith(".ts"):
            self.say(f"     {name}: no piece, answer {status}")
            return False
        for _ in range(10):
            status, body = self.web.send(origin, folder + line, headers, most=4 * 1024 * 1024)
            if status == 200 and body:
                break
            time.sleep(self.pause / 2)
        self.say(f"     {name}: piece {status}, after {time.monotonic() - start:.1f} s")
        # Each packet of this kind of file starts with 0x47.
        return status == 200 and body[:1] == b"\x47"

    def sign_out(self):
        """Ends the token, so that nothing of the trial stays in the account."""
        if not self.token:
            return
        try:
            status, _ = self.web.send(PLEX, "/api/v2/users/signout",
                                      self.headers(self.token), "DELETE")
            done = status in (200, 204)
        except Problem:
            done = False
        self.say("")
        self.check(done, "signed the trial out again" if done else
                   "signing out: remove \"Null9 trial\" in Plex under Authorized Devices")

    def run(self):
        try:
            self.sign_in()
            self.say("ok   signed in")
            self.servers()
        except Problem as problem:
            self.check(False, f"ended early: {problem}")
        except (KeyError, TypeError, AttributeError, ValueError) as error:
            self.check(False, f"ended early: Plex answered in another form ({type(error).__name__})")
        finally:
            self.sign_out()
        self.say("trial done")
        return not self.failed


def main():
    with open("plex-trial.txt", "w", encoding="utf-8") as out:
        def say(line):
            print(line)
            out.write(line + "\n")
            out.flush()
        worked = Trial(Web(), say).run()
    print("\nplex-trial.txt holds the lines above. It has no names, addresses or tokens.")
    return 0 if worked else 1


if __name__ == "__main__":
    sys.exit(main())
