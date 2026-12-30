"""Compare the evidence needed by a reviewer. No network or private inputs."""
import json
import math
import os
import platform
import statistics
import subprocess
import sys
import tempfile
import time

if not __debug__ or sys.platform not in ("darwin", "linux"):
    raise SystemExit("Requires assertions and Darwin or Linux")
if len(sys.argv) != 3:
    raise SystemExit("Usage: compare.py BASELINE_EXE CANDIDATE_EXE")
old, new = sys.argv[1:]
samples = 21
rows = 10000
at = rows - 101
session = "lab"


def fixture(path):
    with open(path, "w", encoding="utf8") as f:
        def emit(n, kind, i=None):
            event = dict(session=session, seq=n, type=kind)
            if i is not None:
                event["id"] = "op%d" % i
            print(json.dumps(event, separators=(",", ":")), file=f)
        emit(1, "start")
        # 4899 completed calls, then 100 outstanding at the checkpoint.
        for i in range(4899):
            emit(2*i+2, "call", i)
            emit(2*i+3, "ok", i)
        for i in range(100):
            emit(9800+i, "call", 4899+i)
        for i in range(100):
            emit(9900+i, "ok", 4899+i)
        emit(rows, "finish")


def once(path, mode):
    common = ["--session", session, "--json", path]
    commands = {
        "old_check": [[old, "check", *common]],
        "new_check": [[new, "check", *common]],
        "old_pair": [[old, "replay", "--through", str(at), *common],
                     [old, "replay", *common]],
        "review": [[new, "review", "--at", str(at), *common]],
    }[mode]
    total = size = rss = 0
    reports = []
    for cmd in commands:
        with tempfile.TemporaryFile() as out:
            start = time.perf_counter_ns()
            with subprocess.Popen(cmd, stdout=out) as child:
                _, raw, usage = os.wait4(child.pid, 0)
                child.returncode = os.waitstatus_to_exitcode(raw)
            total += time.perf_counter_ns() - start
            assert child.returncode == int("--through" in cmd)
            size += out.tell()
            rss = max(rss, usage.ru_maxrss)
            out.seek(0)
            reports.append(json.load(out))
    if mode == "review":
        r = reports[0]
        assert r["clear"] and len(r["changes"]) == 100
        for i, c in enumerate(r["changes"]):
            assert (c["id"], c["call_line"], c["result_line"]) == ("op%d" % (4899+i), 9800+i, 9900+i)
    else:
        assert reports[-1]["clean"] and reports[-1]["sessions"][0]["succeeded"] == 4999
        if mode == "old_pair":
            pending = set(reports[0]["sessions"][0]["pending"])
            receipts = [e["id"] for e in reports[1]["sessions"][0]["steps"]
                        if e["kind"] == "ok" and e["line"] > at]
            assert len(pending) == len(receipts) == 100 and set(receipts) == pending
    return dict(ms=round(total/1e6, 3), output_bytes=size,
                peak_mib=round(rss/(1048576 if sys.platform == "darwin" else 1024), 3))


def summary(observations):
    result = {}
    for metric in observations[0]:
        vals = sorted(s[metric] for s in observations)
        result[metric] = dict(median=statistics.median(vals), p95=vals[math.ceil(.95*len(vals))-1])
    return result


with tempfile.TemporaryDirectory() as tmp:
    path = os.path.join(tmp, "synthetic.jsonl")
    fixture(path)
    data = {k: [] for k in ["old_check", "new_check", "old_pair", "review"]}
    for i in range(samples + 1):
        modes = list(data)
        for mode in modes[i % 4:] + modes[:i % 4]:
            result = once(path, mode)
            if i:
                data[mode].append(result)
    print(json.dumps(dict(platform=platform.platform(), samples=samples, rows=rows, at=at,
                          stats={k: summary(v) for k, v in data.items()}, raw=data), indent=2))

