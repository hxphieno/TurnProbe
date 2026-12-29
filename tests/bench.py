"""Sequential measurements of individual native children via wait4 on Darwin/Linux."""
import argparse
import json
import math
import os
import platform
import signal
import statistics
import subprocess
import sys
import tempfile
import time

if not __debug__:
    raise RuntimeError("Assertions must be enabled")

parser = argparse.ArgumentParser()
parser.add_argument("bin")
parser.add_argument("--samples", type=int, default=21)
parser.add_argument("--rows", type=int, default=10000)
args = parser.parse_args()
if not 20 <= args.samples <= 100 or not (100 <= args.rows <= 100000 and args.rows % 2 == 0):
    parser.error("choose 20..100 samples and an even row count of 100..100000")
if sys.platform not in ("darwin", "linux"):
    parser.error("requires Linux or macOS wait4 semantics")


def record(f, seq, kind, call=None):
    row = dict(session="lab", seq=seq, type=kind)
    if call is not None:
        row["id"] = "job%d" % call
    f.write(json.dumps(row, separators=(",", ":")).encode() + b"\n")


def fixture(f, damaged):
    record(f, 1, "start")
    count = args.rows // 2 - 1
    for i in range(count):
        record(f, 2*i + 2, "call", i)
        if damaged and i == count - 1:
            record(f, 2*i + 2, "call", i)
        else:
            record(f, 2*i + 3, "ok", i)
    record(f, args.rows, "finish")
    f.flush()
    return count


def timeout_handler(*_):
    raise TimeoutError("native process timed out")


def once(src, count, damaged):
    src.seek(0)
    with tempfile.TemporaryFile() as output, tempfile.TemporaryFile() as errors:
        start = time.perf_counter_ns()
        with subprocess.Popen([args.bin, "check", "--json", "-"], stdin=src,
                              stdout=output, stderr=errors) as child:
            signal.alarm(30)
            try:
                _, raw, usage = os.wait4(child.pid, 0)
                child.returncode = os.waitstatus_to_exitcode(raw)
            except TimeoutError:
                child.kill()
                raise
            finally:
                signal.alarm(0)
        elapsed = time.perf_counter_ns() - start
        assert child.returncode == int(damaged) and errors.tell() == 0
        output.seek(0)
        report = json.load(output)
        s = report["sessions"][0]
        assert report["clean"] == (not damaged)
        assert s["calls"] == count and s["succeeded"] == count - int(damaged)
        assert s["duplicates"] == int(damaged)
        if damaged:
            assert s["action"] == "repair_log" and s["pending"] == ["job%d" % (count-1)]
        else:
            assert s["applied"] == args.rows and not s["pending"]
        return dict(wall_ms=round(elapsed / 1e6, 3),
                    cpu_ms=round((usage.ru_utime + usage.ru_stime) * 1000, 3),
                    peak_rss_mib=round(usage.ru_maxrss / (1048576 if sys.platform == "darwin" else 1024), 3))


def summary(measurements):
    values = sorted(measurements)
    return dict(median=statistics.median(values),
                p95=values[math.ceil(len(values) * .95) - 1], maximum=values[-1])


signal.signal(signal.SIGALRM, timeout_handler)
result = dict(schema="turnprobe/bench-v1", platform=platform.system(), arch=platform.machine(),
              samples=args.samples, rows=args.rows, warmups=1, load_1m=round(os.getloadavg()[0], 2),
              datasets={})
for damaged in (False, True):
    with tempfile.TemporaryFile() as src:
        calls = fixture(src, damaged)
        size = src.tell()
        once(src, calls, damaged)
        samples = []
        for _ in range(args.samples):
            samples.append(once(src, calls, damaged))
            time.sleep(.05)
        stats = {k: summary(r[k] for r in samples) for k in samples[0]}
        result["datasets"]["damaged" if damaged else "clean"] = dict(
            input_bytes=size, calls=calls, stats=stats, raw=samples)
print(json.dumps(result, indent=2))
