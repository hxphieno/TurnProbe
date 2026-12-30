"""Independent process oracle. Optional argv[2] is a frozen older replay CLI."""
import json
import random
import subprocess
import sys
from pathlib import Path

if not __debug__:
    raise RuntimeError("Assertions must be enabled")
bin = sys.argv[1]
ref = sys.argv[2] if len(sys.argv) == 3 else bin
checks = 0


def run(binary, args, data, fatal=False):
    p = subprocess.run([binary, *args, "--json", "-"], input=data,
                       capture_output=True, timeout=20)
    if fatal:
        assert p.returncode == 2 and not p.stdout, args
        assert json.loads(p.stderr)["code"] == "usage"
        return
    assert p.returncode in [0, 1] and not p.stderr, (args, p.stderr[:150])
    assert b"SYNTHETIC_" not in p.stdout and b"synthetic-command" not in p.stdout
    return json.loads(p.stdout), p.returncode


def calls(snapshot):
    out = {}
    for s in snapshot["sessions"]:
        for e in s["steps"]:
            if e["kind"] == "call":
                out[e["id"]] = (e["line"], "pending", 0)
            elif e["kind"] in ("ok", "error"):
                out[e["id"]] = (out[e["id"]][0], e["kind"], e["line"])
        s["steps"] = []
    return out


def compare(data, session, at, codex=False):
    global checks
    opts = ["--session=" + session] + ["--codex"] * codex
    before, _ = run(ref, ["replay", "--through", str(at), *opts], data)
    after, _ = run(ref, ["replay", *opts], data)
    old, new = calls(before), calls(after)
    r, code = run(bin, ["review", "--at", str(at), *opts], data)
    assert r["before"] == before and r["after"] == after, (session, at, r)
    assert r["schema"] == "turnprobe/review-v1" and not r["issues"]
    rows = []
    for cid in old.keys() | new.keys():
        line, prev, first = old.get(cid, (0, "absent", 0))
        last, now, receipt = new.get(cid, (0, "withdrawn", 0))
        if prev == "pending" or prev != now:
            rows.append(dict(id=cid, call_line=line or last, previous=prev,
                             previous_result_line=first, current=now, result_line=receipt))
    assert r["changes"] == sorted(rows, key=lambda x: x["call_line"]), r
    clear = bool(before["sessions"]) and after["clean"] and old.keys() == new.keys()
    clear = clear and all(new[k][1] == "ok" for k, v in old.items() if v[1] == "pending")
    assert r["clear"] == clear == (code == 0), r
    checks += 1
    return r


def event(seq, kind, cid=None, session="s"):
    d = dict(session=session, seq=seq, type=kind)
    if cid is not None:
        d["id"] = cid
    return json.dumps(d, separators=(",", ":")).encode()


def encode(rows):
    return b"\r\n".join(rows)


for args in [[], ["--session", "s"], ["--at", "2"], ["--at", "2", "--through", "1", "--session", "s"],
             ["--at", "2", "--at", "2", "--session", "s"]]:
    run(bin, ["review", *args], b"", fatal=True)
for n in ("0", "01", "-1", "100001", "1e1"):
    run(bin, ["review", "--session", "s", "--at", n], b"", fatal=True)
run(bin, ["check", "--at", "1"], b"", fatal=True)
simple = [event(1, "start"), event(2, "call", "x"), event(3, "ok", "x"), event(4, "finish")]
r, code = run(bin, ["review", "--session=s", "--at", "5"], encode(simple))
assert code == 1 and r["issues"][0]["code"] == "bad_checkpoint"
# A malformed capture cannot hide an invalid checkpoint. Codex stops decoding
# at the barrier, but a physical line after it can still be present.
for flags, data in [([], encode(simple + [b"{"])), (["--codex"], b"{\\n{}")]:
    length = len(data.splitlines())
    for at in [length, length + 1]:
        r, code = run(bin, ["review", "--session=s", "--at", str(at), *flags], data)
        assert code == 1 and r["after"]["issues"]
        assert [i["code"] for i in r["issues"]] == ["bad_checkpoint"] * (at > length)
# Explicit independent outcomes, even when the final lifecycle is clean.
assert compare(encode(simple), "s", 2)["clear"]
assert not compare(encode(simple), "s", 1)["clear"]
assert not compare(encode(simple[:2] + [event(3, "error", "x"), simple[-1]]), "s", 2)["clear"]
assert compare(encode(simple + [event(3, "error", "x")]), "s", 4)["changes"][0]["current"] == "pending"
assert compare(encode(simple + [event(2, "call", "y")]), "s", 4)["changes"][0]["current"] == "withdrawn"
assert not compare(encode(simple[:2] + [b"{"] + simple[2:]), "s", 2)["clear"]
assert not compare(encode(simple + [simple[1]]), "s", 2)["clear"]
assert not compare(encode(simple[:2] + [event(3, "ok", "x", "other")]), "s", 2)["clear"]
for filename, sessions in [("codex", ["lab:1", "lab:2"]), ("receipt-conflict", ["checkout:1"])]:
    data = Path("examples/" + filename + ".jsonl").read_bytes()
    for sess in sessions:
        for at in range(1, len(data.splitlines()) + 1):
            compare(data, sess, at, True)
retry = compare(Path("examples/retry.jsonl").read_bytes(), "cart", 3)
assert retry["after"]["clean"] and not retry["clear"]
assert [(c["previous"], c["result_line"]) for c in retry["changes"]] == [("pending", 7), ("absent", 6)]
bad = compare(Path("examples/receipt-conflict.jsonl").read_bytes(), "checkout:1", 3, True)
assert bad["changes"][0]["current"] == "pending"
assert bad["after"]["issues"][0]["code"] == "item_identity_changed"
human = subprocess.run([bin, "review", "--session", "cart", "--at", "3", "examples/retry.jsonl"],
                       capture_output=True, timeout=20)
assert human.returncode == 1 and not human.stderr and b"CLEAN" not in human.stdout
assert b"charge2: absent -> ok@L6" in human.stdout and b"CHECKPOINT REVIEW" in human.stdout
rng = random.Random(121)
for i in range(40):
    ids = ["z", "a", "q", "aa", "--id"]
    rng.shuffle(ids)
    rows = [event(1, "start")] + [event(n, "call", k) for n, k in enumerate(ids, 2)]
    rows += [event(7, "fail"), event(8, "resume")]
    rng.shuffle(ids)
    rows += [event(n, rng.choice(["ok", "error"]), k) for n, k in enumerate(ids, 9)]
    rows += [event(14, "finish")]
    if i % 4 == 0:
        rows.append(event(rng.randint(2, 13), "call", "other"))
    elif i % 4 == 1:
        rows.insert(rng.randrange(1, len(rows)), b"{")
    elif i % 4 == 2:
        rows.insert(8, rows[1])
    rows.insert(2, b"")
    rows.insert(1, event(1, "start", session="other"))
    rows.insert(3, event(2, "call", "a", "other"))
    rows.insert(7, event(3, "ok", "a", "other"))
    for at in (rng.randint(1, len(rows)), len(rows)-1):
        compare(b"\xef\xbb\xbf" + encode(rows), "s", at)
print(checks, "incident comparisons against two independent replay invocations passed")

