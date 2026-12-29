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
