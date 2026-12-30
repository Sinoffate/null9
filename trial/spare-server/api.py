"""A small client for the trial."""
import json, os, sys, threading, time, urllib.request, urllib.error, uuid, random
PW = "a long test password"
def base(n): return f"http://10.77.0.1{n}:7879/api/v1"
def call(n, method, path, body=None, token=None, timeout=5, raw=None):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    r = urllib.request.Request(base(n) + path, data=data, method=method)
    if raw is None: r.add_header("Content-Type", "application/json")
    if token: r.add_header("Authorization", "Bearer " + token)
    # Every request comes from another address, as with many people.
    r.add_header("X-Forwarded-For", f"203.0.{random.randint(0,255)}.{random.randint(1,254)}")
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(r, timeout=timeout) as a:
            t = a.read(); return a.status, (json.loads(t) if t[:1] in b"{[" and t else t)
    except urllib.error.HTTPError as e:
        t = e.read(); return e.code, (json.loads(t) if t[:1] == b"{" else t)
    except Exception as e: return 0, type(e).__name__ + ": " + str(e)
def ok(answer, *want):
    if answer[0] not in (want or (200, 201, 204)): sys.exit(f"FAIL: {answer}")
    return answer[1]
