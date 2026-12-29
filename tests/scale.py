"""Optional end-to-end timing with exact aggregate checks, no network."""
import json
import subprocess
import sys
import time

count = 49999
records = [dict(type="start", session="bench", seq=1)]
for i in range(count):
    for kind in ["call", "ok"]:
        records.append(dict(type=kind, session="bench", seq=len(records)+1, id="job%d" % i))
records.append(dict(type="finish", session="bench", seq=len(records)+1))
data = b"".join(json.dumps(row, separators=(",", ":")).encode() + b"\n" for row in records)
start = time.perf_counter()
report = json.loads(subprocess.check_output([sys.argv[1], "check", "--json", "-"], input=data, timeout=60))
elapsed = time.perf_counter()-start
session = report["sessions"][0]
assert report["clean"] and session["calls"] == session["succeeded"] == count
assert session["applied"] == 100000 and not session["pending"]
print("100000 rows, %d bytes, %d calls, %.3fs including process and pipe" % (len(data), count, elapsed))
