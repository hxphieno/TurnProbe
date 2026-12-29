///|
/// Inspect one Codex exec JSON stream. Sequence numbers here are synthetic.
/// Only command_execution and mcp_tool_call lifecycles are projected.
pub fn audit_codex(
  input : String,
  session? : String,
  replay~ : Bool = false,
) -> Report {
  let stream = CodexStream::{
    thread: None,
    turn: 0,
    active: false,
    groups: Map([]),
    types: Map([]),
  }
  let issues = []
  let mut line = 0
  let mut barrier = 2147483647
  for row in json_lines(input) {
    line += 1
    if line > 100000 {
      barrier = barrier.min(line)
      issues.push(finding(line, "line_limit"))
      break
    }
    if row.length() > 1048576 {
      barrier = barrier.min(line)
      issues.push(finding(line, "row_too_long"))
      break
    }
    if row.trim(chars=" \t\r").is_empty() {
      continue
    }
    let issue = match parse_row(row) {
      Some(obj) => stream.consume(obj, line)
      None => Some("bad_json_object")
    }
    if issue is Some(code) {
      barrier = line
      issues.push(finding(line, code))
      break
    }
  }
  let selected = match session {
    None => stream.groups
    Some(key) =>
      match stream.groups.get(key) {
        Some(events) => Map([(key, events)])
        None => Map([])
      }
  }
  if selected.is_empty() && issues.is_empty() {
    issues.push(
      finding(0, if session is None { "no_turn" } else { "session_not_found" }),
    )
  }
  summarize(selected, issues, barrier, replay, "codex")
}

///|
priv struct CodexStream {
  mut thread : String?
  mut turn : Int32
  mut active : Bool
  groups : Map[String, Array[Event]]
  types : Map[String, String]
}

///|
/// Unsupported records stop the projection. Continuing could associate a
/// completion with the wrong turn after a lost boundary.
fn CodexStream::consume(
  self : CodexStream,
  obj : Map[String, Json],
  line : Int32,
) -> String? {
  guard obj.get("type") is Some(String(tag)) else {
    return Some("missing_type")
  }
  if tag == "thread.started" {
    if self.thread is Some(_) {
      return Some("multiple_threads")
    }
    self.thread = identifier(obj.get("thread_id"))
    return if self.thread is None { Some("bad_thread") } else { None }
  }
  guard self.thread is Some(thread) else { return Some("missing_thread") }
  if tag == "turn.started" {
    if self.active {
      return Some("overlapping_turns")
    }
    self.active = true
    self.turn += 1
    self.types.clear()
  }
  if !self.active {
    return Some("outside_turn")
  }
  let session = thread + ":" + self.turn.to_string()
  let events = self.groups.get_or_init(session, fn() { [] })
  fn emit(kind : String, id : String?) -> Unit {
    events.push({ session, seq: events.length() + 1, kind, id, line, })
  }
  match tag {
    "turn.started" => emit("start", None)
    "turn.completed" | "turn.failed" => {
      emit(if tag == "turn.completed" { "finish" } else { "fail" }, None)
      self.active = false
    }
    "item.started" | "item.completed" | "item.updated" => {
      guard obj.get("item") is Some(Object(item)) &&
        item.get("type") is Some(String(kind)) &&
        identifier(item.get("id")) is Some(id) else {
        return Some("bad_item")
      }
      if self.types.get(id) is Some(before) && before != kind {
        return Some("item_type_changed")
      }
      match kind {
        "agent_message" | "reasoning" | "todo_list" => {
          self.types[id] = kind
          return None
        }
        "command_execution" | "mcp_tool_call" => ()
        _ => return Some("unsupported_item")
      }
      let status = item.get("status")
      match tag {
        "item.started" => {
          if status != Some(Json::string("in_progress")) {
            return Some("bad_start_status")
          }
          self.types[id] = kind
          emit("call", Some(id))
        }
        "item.updated" =>
          if !self.types.contains(id) ||
            status != Some(Json::string("in_progress")) {
            return Some("bad_update")
          }
        _ => {
          match status {
            Some(String("completed")) => emit("ok", Some(id))
            Some(String("failed")) => emit("error", Some(id))
            _ => return Some("bad_end_status")
          }
          self.types.remove(id)
        }
      }
    }
    _ => return Some("unsupported_event")
  }
  None
}
