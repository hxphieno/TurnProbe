"""Independent process-level oracle. Uses only synthetic records and stdlib."""
import itertools
import json
import random
import subprocess
import sys
from pathlib import Path

BIN = sys.argv[1]
EX = Path("examples")
checks = 0


def run(*args, data=b"", status=0):
    global checks
    result = subprocess.run([BIN, *args], input=data, capture_output=True, timeout=20)
    assert result.returncode == status, (args, result.returncode, result.stderr[:200])
    if status == 2:
        assert not result.stdout and result.stderr
    else:
        assert not result.stderr
    checks += 1
    return result.stdout


def encode(rows):
    return b"".join(json.dumps(row).encode() + b"\n" for row in rows)


def check_examples():
    assert b"Usage:" in run("--help")
    for args in [(), ("typo", "-"), ("check", "--json", "--json", "-"),
                 ("check", "--session", "-"), ("check", "--unknown", "-"),
                 ("check", "examples/missing.jsonl")]:
        run(*args, status=2)
    run("check", "-", data=b"\xff", status=2)
    run("check", "-", data=b"x" * (16 * 1024 * 1024 + 1), status=2)
    run("check", "-", status=1)
    for stem, code in [("disconnect", 1), ("damaged", 1), ("reconciled", 0), ("codex", 1), ("receipt-conflict", 1)]:
        path = EX / (stem + ".jsonl")
        flags = ["--codex"] if stem in ("codex", "receipt-conflict") else []
        output = run("replay", "--json", *flags, path, status=code)
        assert output == (EX / (stem + ".expected.json")).read_bytes(), stem
        assert output == run("replay", *flags, "--json", "-", data=path.read_bytes(), status=code)
        assert b"SYNTHETIC_" not in output and b"synthetic-command" not in output
        assert json.loads(output)["clean"] == (code == 0)
    path = EX / "disconnect.jsonl"
    assert b"charge" not in run("check", "--session", "chat", path)
    assert b"charge" in run("replay", "--session", "cart", path, status=1)
    run("check", "--session", "absent", path, status=1)
    run("check", "--codex", "--session", "lab:1", EX / "codex.jsonl")
    dashed = encode([dict(session="--foo", seq=1, type="start"), dict(session="--foo", seq=2, type="finish")])
    run("check", "--session=--foo", "-", data=dashed)
    for kind, extra, code in [
        ("mcp_tool_call", {"server": "HIDDEN"}, "item_identity_changed"),
        ("mcp_tool_call", {"tool": "HIDDEN"}, "item_identity_changed"),
        ("command_execution", {"command": "HIDDEN"}, "item_identity_changed"),
        ("command_execution", {"exit_code": 7}, "contradictory_result"),
        ("command_execution", {"exit_code": 0.1}, "bad_exit_code"),
        ("mcp_tool_call", {"error": {"message": "HIDDEN"}}, "contradictory_result"),
    ]:
        tool = {"type": kind, "id": "x"}
        origin = {"command": "demo"} if kind == "command_execution" else {"tool": "reserve", "server": "lab"}
        rows = [dict(type="thread.started", thread_id="s"), dict(type="turn.started"),
                dict(type="item.started", item=dict(tool, status="in_progress", **origin)),
                dict(type="item.completed", item=dict(tool, status="completed", **extra)),
                dict(type="turn.completed")]
        out = run("check", "--codex", "--json", "-", data=encode(rows), status=1)
        r = json.loads(out)
        assert r["issues"][0]["code"] == code and b"HIDDEN" not in out
        assert r["sessions"][0]["pending"] == ["x"] and r["sessions"][0]["succeeded"] == 0
    sample = (EX / "reconciled.jsonl").read_bytes()
    run("check", "-", data=b"\xef\xbb\xbf" + sample.strip().replace(b"\n", b"\r\n"))
    for n in [0, 100001, "01", "1.0"]:
        run("check", "--through", str(n), "-", status=2)
    for n in range(1, 9):
        status = 0 if n == 8 else 1
        snapshot = json.loads(run("replay", "--through", str(n), "--json", "-", data=sample, status=status))
        assert snapshot.pop("through") == n
        head = b"\n".join(sample.splitlines()[:n])
        assert snapshot == json.loads(run("replay", "--json", "-", data=head, status=status))
    for data, issue in [(b"\n" * 100000 + b"x", "line_limit"), (b"x" * 1048577, "row_too_long")]:
        result = json.loads(run("check", "--json", "-", data=data, status=1))
        assert result["issues"][0]["code"] == issue
    for bad in [b'{"seq":1,"seq":2}', b'[42]', b'{"id":"HIDDEN"}', b"[" * 5000,
                b'{"type":"start","session":"s","seq":1.0000000000000001}']:
        output = run("check", "--json", "-", data=bad, status=1)
        assert json.loads(output)["issues"][0]["line"] == 1 and b"HIDDEN" not in output


def check_interleavings():
    # Enumerate valid topological orders of two calls and inject a failure
    # between any two events. Compare every cut with independent set arithmetic.
    rows, expected = [], {}
    for events in itertools.permutations(["+a", "-a", "+b", "-b"]):
        if any(events.index("+" + x) > events.index("-" + x) for x in "ab"):
            continue
        for pos in range(5):
            order = ["start", *events[:pos], "fail", "resume", *events[pos:], "finish"]
            for length in range(1, len(order) + 1):
                name = "s%d" % len(expected)
                prefix = order[:length]
                for seq, token in enumerate(prefix, 1):
                    row = dict(session=name, seq=seq, type=token)
                    if token[0] in "+-":
                        row.update(id=token[1], type={"+": "call", "-": "ok"}[token[0]])
                    rows.append(row)
                calls = {t[1] for t in prefix if t.startswith("+")}
                done = {t[1] for t in prefix if t.startswith("-")}
                expected[name] = (length, len(calls), len(done), sorted(calls - done),
                                  prefix[-1] == "finish", prefix[-1] == "fail")
    random.Random(29).shuffle(rows)
    rows.sort(key=lambda row: row["seq"])
    output = run("replay", "--json", "-", data=encode(rows), status=1)
    sessions = json.loads(output)["sessions"]
    assert [s["session"] for s in sessions] == sorted(expected)
    for s in sessions:
        assert not s["findings"]
        assert (s["applied"], s["calls"], s["succeeded"], s["pending"],
                s["action"] == "done", s["phase"] == "failed") == expected[s["session"]]
    print("Checked %d interleaved recovery prefixes" % len(expected))


def check_mutations():
    original = [json.loads(line) for line in (EX / "reconciled.jsonl").read_text().splitlines()]
    for i, row in enumerate(original):
        for variant in [original[:i] + original[i + 1:], original + [row],
                        original + [dict(session="cart", type="start" if i else "fail", seq=i + 1)]]:
            result = json.loads(run("check", "--json", "-", data=encode(variant), status=1))
            s = result["sessions"][0]
            if len(variant) < len(original):
                assert s["applied"] == i
                assert s["gaps"] == ([] if i == 7 else [{"first": i + 1, "last": i + 1}])
            elif variant[-1] == row:
                assert s["applied"] == 8 and s["duplicates"] == 1
            else:
                assert s["applied"] == i and s["findings"][0]["code"] == "conflict"


if __name__ == "__main__":
    check_examples()
    check_interleavings()
    check_mutations()
    print("%d CLI invocations passed" % checks)
