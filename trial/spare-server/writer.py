"""20 people write for a while (argument: machine, seconds, log file). Every message that the server
confirmed goes into the log, with the time of the confirmation."""
import sys; sys.path.insert(0, "/tmp/t/trial")
from api import *
n, seconds, log = int(sys.argv[1]), float(sys.argv[2]), open(sys.argv[3], "w")
S = json.load(open("/tmp/t/state.json")); end = time.time() + seconds; lock = threading.Lock()
def person(i):
    k = 0
    while time.time() < end:
        nonce = str(uuid.uuid4()); t0 = time.time()
        s, b = call(n, "POST", f"/channels/{S['text']}/messages", {"body": f"w{i} {k}", "nonce": nonce}, S[f"w{i}"], timeout=2)
        with lock: print(json.dumps({"at": time.time(), "took": time.time() - t0, "status": s, "id": b["id"] if s == 201 else None, "seq": b["seq"] if s == 201 else None, "nonce": nonce}), file=log, flush=True)
        k += 1; time.sleep(0.5)
ts = [threading.Thread(target=person, args=(i,)) for i in range(20)]
[t.start() for t in ts]; [t.join() for t in ts]
