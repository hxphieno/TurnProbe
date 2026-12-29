///|
fn row(
  n : Int32,
  kind : String,
  id? : String,
  session~ : String = "s",
) -> String {
  let field = match id {
    Some(s) => ",\"id\":\"\{s}\""
    None => ""
  }
  "{\"session\":\"\{session}\",\"seq\":\{n},\"type\":\"\{kind}\"\{field}}\n"
}

///|
test "recovery keeps pending ids across a failure" {
  let prefix = row(1, "start") +
    row(2, "call", id="b") +
    row(3, "call", id="a") +
    row(4, "fail")
  let failed = @turnprobe.audit(prefix).sessions[0]
  assert_eq(failed.action, "reconcile")
  assert_eq(failed.pending, ["a", "b"])
  let recovered = @turnprobe.audit(
    prefix +
    row(5, "resume") +
    row(6, "error", id="a") +
    row(7, "ok", id="b") +
    row(8, "finish"),
    replay=true,
  )
  assert_true(recovered.clean)
  let s = recovered.sessions[0]
  assert_eq(s.errors, 1)
  assert_eq(s.resumes, 1)
  assert_eq(s.steps[3].outstanding, 2)
  assert_eq(s.steps[7].outstanding, 0)
}

///|
test "conflict retracts even a previously finished prefix" {
  let s = @turnprobe.audit(row(1, "start") + row(2, "finish") + row(2, "fail")).sessions[0]
  assert_eq(s.applied, 1)
  assert_eq(s.findings[0].related_line, 2)
  assert_eq(s.action, "repair_log")
}

///|
test "duplicates are visible but idempotent" {
  let x = row(2, "call", id="a")
  let result = @turnprobe.audit(
    row(1, "start") + x + row(3, "ok", id="a") + row(4, "finish") + x,
  )
  assert_false(result.clean)
  let s = result.sessions[0]
  assert_eq(s.calls, 1)
  assert_eq(s.duplicates, 1)
  assert_eq(s.action, "done")
}

///|
test "late arrivals differ from missing intervals" {
  let s = @turnprobe.audit(
      row(1, "start") +
      row(3, "fail") +
      row(2, "finish") +
      row(1000000000, "finish"),
    ).sessions[0]
  assert_eq(s.gaps.length(), 1)
  assert_eq(s.gaps[0].first, 4)
  assert_eq(s.gaps[0].last, 999999999)
  assert_eq(s.applied, 1)
  assert_eq(s.findings[1].code, "late")
}

///|
test "unattributed damage blocks replay even when filtering" {
  let data = row(1, "start") + "\r\nbad\n" + row(2, "finish")
  let result = @turnprobe.audit(data, session="s")
  assert_false(result.clean)
  assert_eq(result.issues[0].line, 3)
  assert_eq(result.sessions[0].applied, 1)
}

///|
test "session isolation, empty input and absent filter" {
  let data = row(1, "start", session="z") + row(1, "start") + row(2, "finish")
  assert_true(@turnprobe.audit(data, session="s").clean)
  assert_eq(@turnprobe.audit(data).sessions[0].session, "s")
  assert_false(@turnprobe.audit(data).clean)
  assert_false(@turnprobe.audit(data, session="missing").clean)
  assert_false(@turnprobe.audit(" \r\n").clean)
}

///|
test "invalid transitions do not mutate accepted state" {
  let start = row(1, "start")
  let call = start + row(2, "call", id="x")
  for
    (input, code) in [
      (row(1, "finish"), "missing_start"),
      (start + row(2, "start"), "second_start"),
      (start + row(2, "resume"), "unexpected_resume"),
      (start + row(2, "fail") + row(3, "finish"), "resume_required"),
      (start + row(2, "ok", id="x"), "orphan_result"),
      (call + row(3, "call", id="x"), "reused_id"),
      (call + row(3, "finish"), "unresolved_calls"),
      (call + row(3, "ok", id="x") + row(4, "error", id="x"), "second_result"),
      (start + row(2, "finish") + row(3, "fail"), "after_finish"),
    ] {
    let s = @turnprobe.audit(input).sessions[0]
    assert_eq(s.action, "repair_log")
    assert_eq(s.findings[0].code, code)
    assert_eq(s.applied, s.observed - 1)
  }
}
