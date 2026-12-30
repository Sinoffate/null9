"""Makes accounts, a server, channels, some messages and a file on machine 1. Keeps what the
next steps need in state.json."""
import sys; sys.path.insert(0, "/tmp/t/trial")
from api import *
S = {}
code = open("/tmp/t/m1/secrets/setup-code").read().strip()
a = ok(call(1, "POST", "/setup", {"code": code, "username": "ann", "password": PW, "device_name": "pc"}))
S["ann"], S["ann_id"] = a["token"], a["account"]["id"]
srv = ok(call(1, "POST", "/servers", {"name": "Trial"}, S["ann"])); S["server"] = srv["id"]
for kind in ("text", "voice"):
    S[kind] = ok(call(1, "POST", f"/servers/{srv['id']}/channels", {"name": kind, "kind": kind}, S["ann"]))["id"]
for name in ["bob", "cat"] + [f"w{i}" for i in range(20)]:
    inv = ok(call(1, "POST", f"/servers/{srv['id']}/invites", {"expires_in_hours": 24, "max_uses": 5}, S["ann"]))
    code = inv.get("code") or inv.get("invite")
    r = ok(call(1, "POST", "/register", {"invite": code, "username": name, "password": PW, "device_name": "pc"}))
    S[name], S[name + "_id"] = r["token"], r["account"]["id"]
data = os.urandom(300_000)
f = ok(call(1, "POST", f"/channels/{S['text']}/files", {"name": "a.bin", "size": len(data)}, S["ann"]))
S["file"] = f["id"]
ok(call(1, "PUT", f"/files/{f['id']}/content", token=S["ann"], raw=data))
ok(call(1, "POST", f"/channels/{S['text']}/messages", {"body": "file", "nonce": str(uuid.uuid4()), "file_ids": [f["id"]]}, S["ann"]))
json.dump(S, open("/tmp/t/state.json", "w"), indent=1); print("seeded", list(S)[:8])
