"""Exercise Codex retry boundaries without retaining an error message."""
import json
from pathlib import Path
import subprocess
import sys

if not __debug__:
    raise RuntimeError("Assertions must be enabled")
records = [json.loads(s) for s in Path("examples/codex-retry.jsonl").read_text().splitlines()]
thread, start, call, error, notice, receipt, end = records
checks = 0


def inspect(rows, status, mode="replay", *args, text=False, codex=True):
    global checks
    command = [sys.argv[1], mode] + ["--codex"] * codex + ["--json"] * (not text)
    p = subprocess.run([*command, *args, "-"], input=b"".join(
        json.dumps(r).encode() + b"\n" for r in rows), capture_output=True, timeout=15)
    assert p.returncode == status and not p.stderr, (mode, p.returncode)
    assert b"SYNTHETIC_" not in p.stdout and b"\x1b" not in p.stdout
    checks += 1
    return p.stdout if text else json.loads(p.stdout)


s = inspect(records, 0)["sessions"][0]
assert [(e["line"], e["kind"], e["outstanding"]) for e in s["steps"]] == [
    (2, "start", 0), (3, "call", 1), (4, "thread_error", 1), (5, "item_warning", 1),
    (6, "ok", 0), (7, "finish", 0)]
assert s["calls"] == s["succeeded"] == 1 and s["failures"] == s["errors"] == 0
assert b"thread_error" in inspect(records, 0, text=True)
r = inspect(records, 0, "review", "--session", "retry:1", "--at", "4")
assert r["clear"] and r["changes"][0]["result_line"] == 6
s = inspect(records, 1, "check", "--through", "5")["sessions"][0]
assert s["action"] == "reconcile" and s["pending"] == ["cmd"]
failed = dict(type="turn.failed", error=dict(message="SYNTHETIC_STOP"))
for suffix, phase in [([], "active"), ([failed], "failed")]:
    x = inspect(records[:4] + suffix, 1)
    s = x["sessions"][0]
    assert not x["issues"] and s["phase"] == phase and s["pending"] == ["cmd"]
    assert s["action"] == "reconcile" and s["failures"] == len(suffix) and s["errors"] == 0
assert inspect(records[:4] + [end], 1)["sessions"][0]["findings"][0]["code"] == "unresolved_calls"
info = dict(type="item.completed", item=dict(type="error", id="note", message="SYNTHETIC_INFO"))
s = inspect(records[:4] + [error, info, receipt, end], 0)["sessions"][0]
assert [e["kind"] for e in s["steps"][2:5]] == ["thread_error", "thread_error", "item_error"]
assert s["steps"][4]["outstanding"] == 1
for event, expected in [
    (dict(type="error"), "bad_thread_error"),
    (dict(error, message={"secret": "SYNTHETIC_BAD"}), "bad_thread_error"),
    (dict(error, thread_id="foreign"), "thread_mismatch"),
    (dict(notice, item=dict(notice["item"], id="cmd")), "item_type_changed"),
    (dict(notice, item=dict(notice["item"], severity="fatal")), "bad_error_item"),
    (dict(notice, item=dict(notice["item"], message=3)), "bad_error_item"),
    (dict(notice, type="item.started"), "bad_error_item"),
    (dict(notice, type="item.updated"), "bad_error_item"),
]:
    rows = records[:3] + [event, receipt, end]
    r = inspect(rows, 1)
    assert r["issues"][0]["code"] == expected and r["issues"][0]["line"] == 4
    assert r["sessions"][0]["pending"] == ["cmd"] and r["sessions"][0]["succeeded"] == 0
    assert expected.encode() in inspect(rows, 1, text=True)
mismatch = [thread, dict(start, turn_id="one"), call, dict(error, turn_id="two"), receipt, end]
assert inspect(mismatch, 1)["issues"][0]["code"] == "turn_mismatch"
assert inspect([thread, error, start, end], 1)["issues"][0]["code"] == "outside_turn"
assert inspect(records[:4] + [failed, receipt], 1)["issues"][0]["code"] == "outside_turn"
for kind in ("thread_error", "item_error", "item_warning"):
    fake = dict(session="retry", seq=1, type=kind)
    assert inspect([fake], 1, codex=False)["issues"][0]["code"] == "bad_envelope"
# Startup notifications precede all turn-local state. A warning may signal
# lost events, so evidence survives but must not pass the review gate.
startup = [thread, notice, start, call, receipt, end]
r = inspect(startup, 1)
assert not r["clean"] and [(i["code"], i["line"]) for i in r["issues"]] == [("pre_turn_warning", 2)]
s, = r["sessions"]
assert s["session"] == "retry:1" and s["phase"] == "finished"
assert s["calls"] == s["succeeded"] == 1 and s["applied"] == s["observed"] == 4
assert [e["line"] for e in s["steps"]] == [3, 4, 5, 6]
assert b"pre_turn_warning" in inspect(startup, 1, text=True)
prefix = inspect(startup, 1, "check", "--through", "2")
assert not prefix["sessions"] and [i["code"] for i in prefix["issues"]] == ["pre_turn_warning", "no_turn"]
missing = inspect(startup, 1, "check", "--session", "retry:2")
assert not missing["sessions"] and missing["issues"][-1]["code"] == "session_not_found"
r = inspect(startup, 1, "review", "--session", "retry:1", "--at", "4")
assert not r["clear"] and r["before"]["sessions"][0]["pending"] == ["cmd"]
assert r["before"]["issues"] == r["after"]["issues"] and r["changes"][0]["result_line"] == 5
scoped = dict(notice, thread_id="retry", item=dict(notice["item"], id="SYNTHETIC_ID"))
r = inspect([thread, scoped, notice, start, call, failed], 1)
assert [i["line"] for i in r["issues"]] == [2, 3]
assert r["sessions"][0]["phase"] == "failed" and r["sessions"][0]["pending"] == ["cmd"]
assert inspect([notice, *startup], 1)["issues"][0]["code"] == "missing_thread"
for bad in [info, error, call, dict(notice, turn_id="one"), dict(notice, thread_id="foreign"),
            dict(notice, type="item.updated"), dict(notice, item=dict(notice["item"], message=1)),
            dict(notice, item=dict(notice["item"], id="")), dict(notice, item=dict(notice["item"], status="completed")),
            dict(notice, item=dict(notice["item"], severity="fatal"))]:
    r = inspect([thread, notice, bad, start, end], 1)
    assert not r["sessions"] and r["issues"][1]["line"] == 3
    assert r["issues"][1]["code"] == ("thread_mismatch" if "thread_id" in bad else "outside_turn")
for boundary in (end, failed):
    r = inspect([thread, start, boundary, notice, start, end], 1)
    assert len(r["sessions"]) == 1 and r["issues"][0]["code"] == "outside_turn"
print(checks, "Codex retry, startup and interruption checks passed")
