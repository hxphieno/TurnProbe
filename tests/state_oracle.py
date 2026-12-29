"""Independent bounded state oracle. 7^4 single-call traces in one process."""
import itertools
import json
import subprocess
import sys


def model(tokens):
    phase, seen, pending, applied = "new", set(), set(), 0
    for op, cid in tokens:
        if phase == "new" and op == "start":
            phase = "active"
        elif phase == "failed" and op == "resume":
            phase = "active"
        elif phase != "active":
            break
        elif op == "call" and cid not in seen:
            seen.add(cid)
            pending.add(cid)
        elif op in ("ok", "error") and cid in pending:
            pending.remove(cid)
        elif op == "finish" and not pending:
            phase = "finished"
        elif op == "fail":
            phase = "failed"
        else:
            break
        applied += 1
    return applied, phase, sorted(pending)


def main():
    data, expected = [], {}
    ops = ("start", "call", "ok", "error", "fail", "resume", "finish")
    for i, tail in enumerate(itertools.product(ops, repeat=4)):
        key = "t" + str(i)
        tokens = [("start", None)] + [
            (op, "c" if op in ("call", "ok", "error") else None) for op in tail
        ]
        expected[key] = model(tokens)
        for seq, (op, cid) in enumerate(tokens, 1):
            row = dict(session=key, seq=seq, type=op)
            if cid:
                row["id"] = cid
            data.append(json.dumps(row))
    result = subprocess.run(
        [sys.argv[1], "check", "--json", "-"], input="\n".join(data).encode(),
        capture_output=True, timeout=30,
    )
    assert result.returncode == 1, (result.returncode, result.stderr[:200])
    assert not result.stderr
    sessions = json.loads(result.stdout)["sessions"]
    assert len(sessions) == len(expected) == 2401
    assert {s["session"] for s in sessions} == set(expected)
    for session in sessions:
        key = session["session"]
        actual = (session["applied"], session["phase"], session["pending"])
        assert expected[key] == actual, (key, expected[key], actual)
    print("2401 single-call lifecycle sequences passed")


if __name__ == "__main__":
    main()
