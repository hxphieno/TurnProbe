///|
let trace =
  #|{"session":"s","seq":1,"type":"start"}
  #|{"session":"s","seq":2,"type":"call","id":"a"}
  #|{"session":"s","seq":3,"type":"call","id":"b"}
  #|{"session":"s","seq":4,"type":"ok","id":"b"}
  #|{"session":"s","seq":5,"type":"fail"}
  #|{"session":"s","seq":6,"type":"resume"}
  #|{"session":"s","seq":7,"type":"ok","id":"a"}
  #|{"session":"s","seq":8,"type":"finish"}

///|
test "late receipt and new work have different gate outcomes" {
  let r = @turnprobe.review(trace, session="s", at=5)
  assert_true(r.clear)
  assert_eq(r.changes.length(), 1)
  assert_eq(r.changes[0].call_line, 2)
  assert_eq(r.changes[0].result_line, 7)
  assert_eq(r.changes[0].previous, "pending")
  assert_eq(r.changes[0].current, "ok")
  assert_eq(r.before.sessions[0].phase, "failed")
  assert_true(r.after.sessions[0].steps.is_empty())
  let early = @turnprobe.review(trace, session="s", at=2)
  assert_false(early.clear)
  assert_eq(early.changes[1].previous, "absent")
  assert_eq(early.changes[1].result_line, 4)
  assert_false(@turnprobe.review(trace, session="s", at=9).clear)
  assert_false(@turnprobe.review(trace, session="missing", at=5).clear)
  assert_false(@turnprobe.review(trace, session="s", at=0).clear)
}

///|
test "a late contradiction retracts both a result and subsequent calls" {
  let extra =
    #|{"session":"s","seq":3,"type":"call","id":"other"}
  let r = @turnprobe.review(trace + "\n" + extra, session="s", at=8)
  assert_true(r.before.clean)
  assert_false(r.clear)
  assert_eq(r.changes.length(), 2)
  assert_eq(r.changes[0].current, "pending")
  assert_eq(r.changes[0].previous_result_line, 7)
  assert_eq(r.changes[1].previous_result_line, 4)
  assert_eq(r.changes[1].current, "withdrawn")
  assert_eq(r.after.sessions[0].findings[0].related_line, 3)
}

///|
test "global damage is not backdated" {
  let r = @turnprobe.review(trace + "\n{", session="s", at=8)
  assert_true(r.before.clean)
  assert_false(r.clear)
  assert_eq(r.after.issues[0].line, 9)
  assert_true(r.changes.is_empty())
}

///|
test "projection compares the selected turn only" {
  let data =
    #|{"type":"thread.started","thread_id":"lab"}
    #|{"type":"turn.started"}
    #|{"type":"item.started","item":{"type":"command_execution","id":"x","status":"in_progress"}}
    #|{"type":"item.completed","item":{"type":"command_execution","id":"x","status":"failed","exit_code":2}}
    #|{"type":"turn.completed"}
  let r = @turnprobe.review(data, session="lab:1", at=3, codex=true)
  assert_true(r.after.clean)
  assert_false(r.clear)
  assert_eq(r.changes[0].current, "error")
  assert_eq(r.changes[0].result_line, 4)
}
