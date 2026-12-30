"""A server with people in calls, for the widget trial. Never merged."""
import asyncio, json, sys, threading, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PASSWORD = "long enough password"
rooms = {}
lock = threading.Lock()


class Media(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        with lock:
            if self.path.endswith("ListRooms"):
                out = {"rooms": [{"name": n} for n in rooms]}
            elif self.path.endswith("ListParticipants"):
                out = {"participants": rooms.get(body["room"], [])}
            else:
                out = {}
        self.answer(200, out)

    def do_GET(self):
        self.answer(404, {})

    def answer(self, code, out):
        data = json.dumps(out).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def call(method, path, token=None, body=None):
    r = urllib.request.Request("http://127.0.0.1:8080/api/v1" + path, method=method,
        data=None if method == "GET" else json.dumps(body or {}).encode(),
        headers={"Content-Type": "application/json", **({"Authorization": f"Bearer {token}"} if token else {})})
    text = urllib.request.urlopen(r, timeout=20).read()
    return json.loads(text) if text else None


class World:
    def __init__(self, code):
        threading.Thread(target=ThreadingHTTPServer(("0.0.0.0", 7880), Media).serve_forever, daemon=True).start()
        first = call("POST", "/setup", body={"code": code, "username": "ann", "password": PASSWORD, "display_name": "Ann"})
        self.ann = first["token"]
        self.server = call("POST", "/servers", self.ann, {"name": "nullHybrid"})["id"]
        self.channels = {}
        for name in ["Workshop", "Lounge", "Match 2"]:
            made = call("POST", f"/servers/{self.server}/channels", self.ann, {"name": name, "kind": "voice"})
            self.channels[name] = made["id"]
        self.people = {}
        for name in ["Mako", "Tess", "Orrin", "Vee", "Zed"]:
            invite = call("POST", f"/servers/{self.server}/invites", self.ann)["code"]
            self.people[name] = call("POST", "/register", body={"invite": invite, "username": name.lower(), "display_name": name, "password": PASSWORD})
        threading.Thread(target=lambda: asyncio.run(self.stay()), daemon=True).start()

    async def stay(self):
        """Someone has to be online for the server to look at calls."""
        import websockets
        token = self.people["Mako"]["token"]
        async with websockets.connect("ws://127.0.0.1:8080/api/v1/live", additional_headers={"Authorization": f"Bearer {token}"}, max_size=None, ping_interval=None) as ws:
            await ws.send(json.dumps({"type": "resume", "cursors": {}}))
            try:
                async for _ in ws:
                    pass
            except Exception:
                print("nobody is online any more", flush=True)

    def device(self, name):
        person = self.people[name]
        session = next(s["id"] for s in call("GET", "/me/sessions", person["token"]) if s["current"])
        return {"identity": f"{person['account']['id']}:{session}", "state": "ACTIVE", "tracks": [],
            "permission": {"can_subscribe": True, "can_publish": True, "can_publish_sources": ["MICROPHONE", "CAMERA", "SCREEN_SHARE", "SCREEN_SHARE_AUDIO"]}}

    def put(self, **who):
        """Who is in which channel, by its first word."""
        now = {next(i for n, i in self.channels.items() if n.startswith(c)): [self.device(p) for p in people] for c, people in who.items()}
        with lock:
            rooms.clear()
            rooms.update(now)
