"""Compares what the server confirmed with what the spare has. Arguments: log, machine, time of the cut."""
import sys, json, subprocess, os
rows = [json.loads(l) for l in open(sys.argv[1])]; n = sys.argv[2]; cut = float(sys.argv[3]) if len(sys.argv) > 3 else None
got = subprocess.run(["docker","exec",f"trial{n}-database-1","psql","-qAtXU","postgres","-d","null9","-c","select id from messages"],capture_output=True,text=True).stdout.split()
got = set(got); acked = [r for r in rows if r["id"]]; lost = [r for r in acked if r["id"] not in got]
fail = [r for r in rows if not r["id"]]; took = sorted(r["took"] for r in acked)
print(f"confirmed {len(acked)}, not confirmed {len(fail)}, confirmed but missing on machine {n}: {len(lost)}; median {took[len(took)//2]*1000:.0f} ms, slowest {took[-1]*1000:.0f} ms")
if lost: print(f"  missing: from {lost[0]['at']-cut:+.3f} s to {lost[-1]['at']-cut:+.3f} s around the cut" if cut else "")
print("  highest seq confirmed", max(r["seq"] for r in acked))
