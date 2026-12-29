"""Synthetic boundary tests for the actual executable. No paths or production logs needed."""
import json
import os
from pathlib import Path
import random
import subprocess
import sys

if not __debug__:
    raise RuntimeError("Assertions must be enabled")

BIN = sys.argv[1]
secret = b"PRIVATE_FIXTURE"
checks = 0


def probe(data, status, *flags, path="-"):
    global checks
    proc = subprocess.run([BIN, "check", "--json", *flags, path], input=data,
                          capture_output=True, timeout=20)
    assert proc.returncode == status, (flags, status, proc.returncode, proc.stderr[:100])
    assert secret not in proc.stdout + proc.stderr
    assert b"\x1b" not in proc.stdout + proc.stderr
    assert not (proc.stdout if status == 2 else proc.stderr)
    report = json.loads(proc.stderr if status == 2 else proc.stdout)
    if status == 2:
        assert report["schema"] == "turnprobe/error-v1" and report["hint"]
    else:
        assert report["clean"] == (status == 0)
    checks += 1
    return report


def encode(rows):
    return b"".join(json.dumps(r).encode() + b"\n" for r in rows)


def transport():
    global checks
    for data in [b"\xc0\xaf", b"\xed\xa0\x80", b"\xe2\x82", b"\xf4\x90\x80\x80"]:
        assert probe(data, 2)["code"] == "invalid_utf8"
    assert probe(b"", 2, path="examples/PRIVATE_FIXTURE")["code"] == "open_failed"
    assert probe(b"", 2, "--through", "-1")["code"] == "usage"
    assert probe(b"x" * (16*1024*1024+1), 2)["code"] == "input_too_large"
    for stem in ("reconciled", "damaged"):
        r, w = os.pipe()
        os.close(r)
        try:
            p = subprocess.run([BIN, "check", "--json", "examples/" + stem + ".jsonl"],
                               stdout=w, stderr=subprocess.PIPE, timeout=15)
        finally:
            os.close(w)
        assert p.returncode == 2 and json.loads(p.stderr)["code"] == "write_failed"
        checks += 1


def framing():
    good = Path("examples/reconciled.jsonl").read_bytes().rstrip()
    for k in [1, 3, 7, 24, 37, len(good)//2, len(good)-1]:
        r = probe(good[:k], 1)
        assert all(s["phase"] != "finished" for s in r["sessions"])
    variants = [
        (b'{"PRIVATE_FIXTURE":0,"PRIVATE_FIXTURE":1}', "duplicate_key"),
        (b'{"seq":1,"\\u0073eq":1}', "duplicate_key"),
        (b'{"type":', "incomplete_json"),
        (b"[" * 4096, "nesting_limit"),
        (b'{"seq":1,"session":"\\u001b[31m","type":"start"}', "bad_envelope"),
        (b'{"seq":1,"session":"x","type":"start","x":"PRIVATE_FIXTURE"}', "bad_envelope"),
        (b'{"seq":1,"session":"x","type":"start"}\x00', "bad_json_object"),
    ]
    for row, code in variants:
        report = probe(good + b"\n" + row, 1)
        assert report["issues"][0]["code"] == code and report["issues"][0]["line"] == 9
        assert report["sessions"][0]["action"] == "repair_log"
    quoted = encode([dict(type="thread.started", thread_id="t"),
                     dict(type="turn.started"), dict(type="item.completed",
                     item=dict(id="m", type="agent_message", text='[\\"' * 4096)),
                     dict(type="turn.completed")])
    probe(quoted, 0, "--codex")
    rng = random.Random(310)
    garbage = b"\n".join(b"!" + bytes(rng.randrange(32, 127) for _ in range(50))
                         for _ in range(1000))
    assert len(probe(garbage, 1)["issues"]) == 1000
    assert probe(b"\n" * 99992 + good + b"\n", 0)["sessions"][0]["applied"] == 8
    assert probe(b"\n" * 99993 + good, 1)["issues"][0]["code"] == "line_limit"
    for extra in [0, 1]:
        r = probe(b" " * (1048576 + extra) + b"\n" + good, extra)
        if extra:
            assert r["issues"][0]["code"] == "row_too_long"


def isolation():
    # 512 sessions intentionally reuse one tool ID. A result is never transferable.
    rows = []
    for seq, kind in enumerate(("start", "call", "ok", "finish"), 1):
        for i in range(512):
            if i == 0 and seq == 2 or i == 1 and seq == 3:
                continue
            row = dict(session="s%d" % i, seq=seq, type=kind)
            if seq in (2, 3):
                row["id"] = "shared"
            rows.append(row)
    data = encode(rows)
    r = probe(data, 1)
    s = {v["session"]: v for v in r["sessions"]}
    assert len(s) == 512 and s["s0"]["calls"] == 0 and s["s1"]["pending"] == ["shared"]
    assert sum(v["action"] == "done" for v in s.values()) == 510
    assert len(probe(data, 0, "--session", "s2")["sessions"]) == 1
    assert not probe(data, 1, "--session", "s1")["sessions"][0]["succeeded"]
    assert probe(b"{\n" + data, 1, "--session", "s2")["sessions"][0]["applied"] == 0


def codex_context():
    head = [dict(type="thread.started", thread_id="A"), dict(type="turn.started", turn_id="one")]
    end = dict(type="turn.completed", thread_id="A", turn_id="one")
    for typ, key, value in [("command_execution", "exit_code", 7),
                            ("mcp_tool_call", "error", {"message": "PRIVATE_FIXTURE"})]:
        opened = dict(id="x", type=typ, status="in_progress")
        start = dict(type="item.started", item=opened)
        done = dict(type="item.completed", item=dict(opened, status="completed"))
        valid = head + [start, done, end]
        probe(encode(valid), 0, "--codex")
        for tag in ["item.started", "item.updated"]:
            row = dict(type=tag, item=dict(opened, **{key: value}))
            rows = head + ([start] if tag == "item.updated" else []) + [row, done, end]
            report = probe(encode(rows), 1, "--codex")
            assert report["issues"][0]["code"] == "premature_result"
            assert report["sessions"][0]["pending"] == (["x"] if tag == "item.updated" else [])
        for field, code in [("thread_id", "thread_mismatch"), ("turn_id", "turn_mismatch")]:
            rows = head + [start, dict(done, **{field: "B"}), end]
            report = probe(encode(rows), 1, "--codex")
            assert report["issues"][0]["code"] == code
            assert report["sessions"][0]["pending"] == ["x"]
    report = probe(encode(head + [end, head[1], end]), 1, "--codex")
    assert report["issues"][0]["code"] == "reused_turn_id"


if __name__ == "__main__":
    transport()
    framing()
    isolation()
    codex_context()
    print("%d independent adversarial process checks passed" % checks)
