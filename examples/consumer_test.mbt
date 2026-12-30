///|
test "inspect a drop from another module" {
  let data =
    #|{"session":"demo","seq":1,"type":"start"}
    #|{"session":"demo","seq":2,"type":"call","id":"x"}
    #|{"session":"demo","seq":3,"type":"ok","id":"x"}
    #|{"session":"demo","seq":4,"type":"finish"}
  let partial = @turnprobe.audit(data, through=2, session="demo", replay=true)
  let unresolved = match partial.sessions {
    [s] => Some(s.pending)
    _ => None
  }
  assert_eq(unresolved, Some(["x"]))
  assert_eq(partial.sessions[0].steps[1].line, 2)
  assert_true(@turnprobe.audit(data).clean)
  let r = @turnprobe.review(data, session="demo", at=2)
  assert_true(r.clear)
  assert_eq(r.changes[0].id, "x")
  assert_eq(r.changes[0].result_line, 3)
  assert_false(@turnprobe.review(data, session="demo", at=1).clear)
}

///|
test "a missing session is a diagnostic, never index the empty list" {
  let data =
    #|{"session":"demo","seq":1,"type":"start"}
  let report = @turnprobe.audit(data, session="other")
  assert_false(report.clean)
  assert_true(report.sessions.is_empty())
  assert_eq(report.issues[0].code, "session_not_found")
}

///|
test "a completed turn can still need manual review" {
  let data =
    #|{"type":"thread.started","thread_id":"demo"}
    #|{"type":"item.completed","item":{"type":"error","id":"item_0","message":"synthetic","severity":"warning"}}
    #|{"type":"turn.started"}
    #|{"type":"turn.completed"}
  let report = @turnprobe.audit_codex(data, session="demo:1", replay=true)
  assert_false(report.clean)
  assert_eq(report.issues[0].code, "pre_turn_warning")
  assert_eq(report.sessions[0].phase, "finished")
  assert_eq(report.sessions[0].steps[0].line, 3)
  assert_false(
    @turnprobe.review(data, session="demo:1", at=3, codex=true).clear,
  )
}
