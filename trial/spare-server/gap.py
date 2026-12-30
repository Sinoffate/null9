"""An app that was further than the spare. Arguments: main, spare."""
import sys, asyncio, subprocess; sys.path.insert(0, "/tmp/t/trial")
from api import *
import websockets
m, s = int(sys.argv[1]), int(sys.argv[2]); S = json.load(open("/tmp/t/state.json"))
async def listen(n, cursors, seconds):
    seen, types, last = {}, [], None
    async with websockets.connect(f"ws://10.77.0.1{n}:7879/api/v1/live", additional_headers={"Authorization": "Bearer " + S["cat"]}, proxy=None) as w:
        await w.send(json.dumps({"type": "resume", "cursors": cursors}))
        end = time.time() + seconds
        while time.time() < end:
            try: e = json.loads(await asyncio.wait_for(w.recv(), end - time.time()))
            except (asyncio.TimeoutError, websockets.ConnectionClosed): break
            types.append(e["type"])
            if e["type"] == "event":
                last = e["seq"]
                if "message" in e: seen[e["message"]["id"]] = e["message"]["body"]
    return seen, types, last
def say(n, who, body): return ok(call(n, "POST", f"/channels/{S['text']}/messages", {"body": body, "nonce": str(uuid.uuid4())}, S[who]))["seq"]
async def go():
    t = asyncio.create_task(listen(m, {}, 7)); await asyncio.sleep(1)
    say(m, "w1", "copied"); await asyncio.sleep(1)
    subprocess.run(["pkill", "-STOP", "-f", "slowline.py"])
    for i in range(6): say(m, "w2", f"lost {i}")
    ok(call(m, "PUT", f"/servers/{S['server']}/bans/{S['w17_id']}", {"reason": "x"}, S["ann"]))
    seen, _, last = await t
    print("app saw on the main up to seq", last, "including", [b for b in seen.values() if b.startswith("lost")])
    subprocess.run(f"docker kill trial{m}-server-1 trial{m}-database-1 trial{m}-livekit-1 >/dev/null; pkill -KILL -f [s]lowline.py; bash /tmp/t/trial/takeover.sh {s}", shell=True)
    new = [(say(s, "w3", f"new {i}"), f"new {i}") for i in range(10)]
    print("new on the spare", new[0], "to", new[-1])
    seen, types, _ = await listen(s, {S["server"]: last}, 3)
    print("app comes back with cursor", last, "-> resync:", "resync" in types, "| new messages it hears of:", [b for b in seen.values()])
    print("w17, banned on the main after the cut, reads on the spare:", call(s, "GET", f"/channels/{S['text']}/messages", token=S["w17"])[0])
asyncio.run(go())
