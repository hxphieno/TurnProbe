///|
test "a historical snapshot must not know a future conflict" {
  let data = row(1, "start") + "\n" + row(2, "finish") + row(2, "fail")
  assert_eq(
    @turnprobe.audit(data, through=2).sessions[0].action,
    "await_events",
  )
  assert_true(@turnprobe.audit(data, through=3).clean)
  assert_eq(@turnprobe.audit(data).sessions[0].applied, 1)
}

///|
test "codex boundary counts ignored items as physical lines" {
  let data = turn +
    item("completed", "completed", kind="agent_message") +
    "{\"type\":\"turn.completed\"}\nbad"
  assert_false(@turnprobe.audit_codex(data, through=3).clean)
  assert_true(@turnprobe.audit_codex(data, through=4).clean)
  assert_false(@turnprobe.audit_codex(data).clean)
}
