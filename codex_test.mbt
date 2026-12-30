///|
let turn = "{\"type\":\"thread.started\",\"thread_id\":\"lab\"}\n{\"type\":\"turn.started\"}\n"

///|
fn item(
  event : String,
  status : String,
  kind~ : String = "command_execution",
) -> String {
  "{\"type\":\"item.\{event}\",\"item\":{\"id\":\"x\",\"type\":\"\{kind}\",\"status\":\"\{status}\",\"command\":\"private\"}}\n"
}

///|
test "codex projection retains source lines and tool errors" {
  let data = turn +
    item("started", "in_progress") +
    item("updated", "in_progress") +
    item("completed", "failed") +
    "{\"type\":\"turn.completed\"}"
  let result = @turnprobe.audit_codex(data, replay=true)
  assert_true(result.clean)
  let s = result.sessions[0]
  assert_eq(s.session, "lab:1")
  assert_eq(s.errors, 1)
  assert_eq(s.steps[2].line, 5)
  assert_eq(s.steps[2].seq, 3)
}

///|
test "codex status cannot silently become success" {
  let start = turn + item("started", "in_progress")
  for
    (input, code) in [
      (start + item("completed", "in_progress"), "bad_end_status"),
      (
        start + item("completed", "completed", kind="mcp_tool_call"),
        "item_type_changed",
      ),
      (
        turn + item("started", "in_progress", kind="unknown"),
        "unsupported_item",
      ),
      (turn + item("updated", "in_progress"), "bad_update"),
      (start + turn, "multiple_threads"),
      (turn + "{\"type\":\"turn.started\"}", "overlapping_turns"),
      ("{\"type\":\"turn.started\"}", "missing_thread"),
    ] {
    let r = @turnprobe.audit_codex(input)
    assert_false(r.clean)
    assert_eq(r.issues[0].code, code)
  }
}

///|
test "completed item keeps its identity but is no longer running" {
  let data = turn +
    item("started", "in_progress") +
    item("completed", "completed")
  let changed = data + item("completed", "completed", kind="agent_message")
  assert_eq(@turnprobe.audit_codex(changed).issues[0].code, "item_type_changed")
  let stale = data + item("updated", "in_progress")
  assert_eq(@turnprobe.audit_codex(stale).issues[0].code, "bad_update")
}

///|
test "separate codex turns do not imply recovery" {
  let r = @turnprobe.audit_codex(
    turn +
    item("started", "in_progress") +
    "{\"type\":\"turn.failed\"}\n{\"type\":\"turn.started\"}\n{\"type\":\"turn.completed\"}",
  )
  assert_false(r.clean)
  assert_eq(r.sessions[0].pending, ["x"])
  assert_eq(r.sessions[1].action, "done")
}

///|
test "a stream error neither settles the call nor ends the turn" {
  let active = turn +
    item("started", "in_progress") +
    "{\"type\":\"error\",\"message\":\"private\"}\n"
  let completed = active +
    item("completed", "completed") +
    "{\"type\":\"turn.completed\"}"
  let r = @turnprobe.review(completed, session="lab:1", at=4, codex=true)
  assert_true(r.clear)
  assert_eq(r.before.sessions[0].pending, ["x"])
  assert_eq(r.changes[0].result_line, 5)
  let failed = @turnprobe.audit_codex(
    active + "{\"type\":\"turn.failed\",\"error\":{\"message\":\"stopped\"}}",
    replay=true,
  )
  assert_false(failed.clean)
  assert_true(failed.issues.is_empty())
  let s = failed.sessions[0]
  assert_eq(s.phase, "failed")
  assert_eq(s.action, "reconcile")
  assert_eq(s.failures, 1)
  assert_eq(s.errors, 0)
  assert_eq(s.pending, ["x"])
  assert_eq(s.steps[2].kind, "thread_error")
  assert_eq(s.steps[2].outstanding, 1)
}

///|
test "Codex warning items do not change command or MCP identity" {
  let notice =
    #|{"type":"item.completed","item":{"type":"error","id":"note","message":"private","severity":"warning"}}
  let data = turn +
    item("started", "in_progress", kind="mcp_tool_call") +
    notice +
    "\n" +
    item("completed", "failed", kind="mcp_tool_call") +
    "{\"type\":\"turn.completed\"}"
  let r = @turnprobe.audit_codex(data, replay=true)
  assert_true(r.clean)
  assert_eq(r.sessions[0].steps[2].kind, "item_warning")
  assert_eq(r.sessions[0].steps[2].id, None)
  assert_eq(r.sessions[0].errors, 1)
  assert_eq(r.sessions[0].failures, 0)
}

///|
test "before the first turn a warning retains evidence but cannot clear a review" {
  let data =
    #|{"type":"thread.started","thread_id":"lab"}
    #|{"type":"item.completed","item":{"type":"error","id":"item_0","message":"synthetic","severity":"warning"}}
    #|{"type":"turn.started"}
    #|{"type":"item.started","item":{"type":"command_execution","id":"task","status":"in_progress"}}
    #|{"type":"item.completed","item":{"type":"command_execution","id":"task","status":"completed"}}
    #|{"type":"turn.completed"}
  let r = @turnprobe.review(data, session="lab:1", at=4, codex=true)
  assert_false(r.clear)
  assert_eq(r.before.issues[0].code, "pre_turn_warning")
  assert_eq(r.before.sessions[0].pending, ["task"])
  assert_eq(r.changes[0].result_line, 5)
  assert_false(r.after.clean)
  assert_eq(r.after.sessions[0].applied, 4)
  let truncated = @turnprobe.audit_codex(data, through=2)
  assert_true(truncated.sessions.is_empty())
  assert_eq(truncated.issues[1].code, "no_turn")
}
