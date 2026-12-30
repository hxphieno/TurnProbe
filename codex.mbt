///|
/// Inspect one Codex exec JSON stream. Sequence numbers here are synthetic.
/// Only command_execution and mcp_tool_call lifecycles are projected.
pub fn audit_codex(
  input : String,
  session? : String,
  through? : Int32,
  replay~ : Bool = false,
) -> Report {
  let c = decode_codex(input, session, through)
  let issues = c.issues
  let groups = c.groups
  if groups.is_empty() &&
    session is None &&
    issues.all(i => i.code == "pre_turn_warning") {
    issues.push(finding(0, "no_turn"))
  }
  summarize(groups, issues, c.barrier, replay, "codex", through)
}

///|
fn decode_codex(input : String, session : String?, through : Int32?) -> Capture {
  let stream = CodexStream::{
    thread: None,
    turn: 0,
    explicit_turn: None,
    turn_ids: Map([]),
    active: false,
    groups: Map([]),
    types: Map([]),
    running: Map([]),
  }
  let issues = []
  let (barrier, lines) = scan(input, through, issues, true, fn(obj, line) {
    stream.consume(obj, line, issues)
  })
  let selected = match session {
    None => stream.groups
    Some(key) =>
      match stream.groups.get(key) {
        Some(events) => Map([(key, events)])
        None => Map([])
      }
  }
  { groups: selected, issues, barrier, lines, }
}

///|
priv struct CodexStream {
  mut thread : String?
  mut turn : Int32
  mut explicit_turn : String?
  turn_ids : Map[String, Bool]
  mut active : Bool
  groups : Map[String, Array[Event]]
  types : Map[String, String]
  running : Map[String, Map[String, String]]
}

///|
/// Unsupported records stop the projection. Continuing could associate a
/// completion with the wrong turn after a lost boundary.
fn CodexStream::consume(
  self : CodexStream,
  obj : Map[String, Json],
  line : Int32,
  issues : Array[Finding],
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
  if obj.contains("thread_id") &&
    identifier(obj.get("thread_id")) != Some(thread) {
    return Some("thread_mismatch")
  }
  if tag == "turn.started" {
    self.explicit_turn = None
    if self.active {
      return Some("overlapping_turns")
    }
    self.active = true
    self.turn += 1
    self.types.clear()
    self.running.clear()
  }
  if !self.active {
    // The embedded server may queue an unscoped warning during startup.
    // Keep it visible, but never synthesize a turn or a tool receipt.
    // After a turn this same shape can mark a timeout, so stop as usual.
    if self.turn == 0 &&
      tag == "item.completed" &&
      (obj.length() == 2 || (obj.length() == 3 && obj.contains("thread_id"))) &&
      obj.get("item") is Some(Object(item)) &&
      item.length() == 4 &&
      item.get("type") is Some(String("error")) &&
      item.get("severity") is Some(String("warning")) &&
      item.get("message") is Some(String(_)) &&
      identifier(item.get("id")) is Some(_) {
      issues.push(finding(line, "pre_turn_warning"))
      return None
    }
    return Some("outside_turn")
  }
  if obj.contains("turn_id") {
    guard identifier(obj.get("turn_id")) is Some(turn_id) else {
      return Some("bad_turn_id")
    }
    if self.explicit_turn is Some(bound) {
      if bound != turn_id {
        return Some("turn_mismatch")
      }
    } else {
      if self.turn_ids.contains(turn_id) {
        return Some("reused_turn_id")
      }
      self.turn_ids[turn_id] = true
      self.explicit_turn = Some(turn_id)
    }
  }
  let session = thread + ":" + self.turn.to_string()
  let events = self.groups.get_or_init(session, fn() { [] })
  fn emit(kind : String, id : String?) -> Unit {
    events.push({ session, seq: events.length() + 1, kind, id, line, })
  }
  match tag {
    "turn.started" => emit("start", None)
    // A stream error can precede a retry. Only the turn boundary can
    // establish turn failure. Never retain the message or infer a receipt.
    "error" => {
      guard obj.get("message") is Some(String(_)) else {
        return Some("bad_thread_error")
      }
      emit("thread_error", None)
    }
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
        "error" => {
          guard tag == "item.completed" &&
            item.get("message") is Some(String(_)) else {
            return Some("bad_error_item")
          }
          let signal = match item.get("severity") {
            None => "item_error"
            Some(String("warning")) => "item_warning"
            _ => return Some("bad_error_item")
          }
          self.types[id] = kind
          emit(signal, None)
          return None
        }
        "agent_message" | "reasoning" | "todo_list" => {
          self.types[id] = kind
          return None
        }
        "command_execution" | "mcp_tool_call" => ()
        _ => return Some("unsupported_item")
      }
      // Match optional identity fields over the lifetime of the invocation.
      // Neither values nor raw item objects are retained in the report.
      let identity = self.running.get_or_default(id, Map([]))
      let fields = if kind == "mcp_tool_call" {
        ["server", "tool"]
      } else {
        ["command"]
      }
      for key in fields {
        if item.get(key) is Some(value) {
          guard value is String(label) else { return Some("bad_item_identity") }
          if identity.get(key) is Some(previous) && previous != label {
            return Some("item_identity_changed")
          }
          identity[key] = label
        }
      }
      let status = item.get("status")
      if tag != "item.completed" {
        let terminal = if kind == "command_execution" {
          "exit_code"
        } else {
          "error"
        }
        if item.get(terminal) is Some(value) && value != Json::null() {
          return Some("premature_result")
        }
      }
      match tag {
        "item.started" => {
          if status != Some(Json::string("in_progress")) {
            return Some("bad_start_status")
          }
          self.types[id] = kind
          self.running[id] = identity
          emit("call", Some(id))
        }
        "item.updated" =>
          if !self.running.contains(id) ||
            status != Some(Json::string("in_progress")) {
            return Some("bad_update")
          }
        _ => {
          if kind == "command_execution" &&
            item.get("exit_code") is Some(code) &&
            code != Json::null() {
            guard code is Number(_, repr=Some(raw)) else {
              return Some("bad_exit_code")
            }
            let value = @string.parse_int(raw, radix=10) catch {
              _ => return Some("bad_exit_code")
            }
            if value.to_string() != raw {
              return Some("bad_exit_code")
            }
            if (status == Some(Json::string("completed")) && value != 0) ||
              (status == Some(Json::string("failed")) && value == 0) {
              return Some("contradictory_result")
            }
          }
          if kind == "mcp_tool_call" &&
            status == Some(Json::string("completed")) &&
            item.get("error") is Some(problem) &&
            problem != Json::null() {
            return Some("contradictory_result")
          }
          match status {
            Some(String("completed")) => emit("ok", Some(id))
            Some(String("failed")) => emit("error", Some(id))
            _ => return Some("bad_end_status")
          }
          self.running.remove(id)
        }
      }
    }
    _ => return Some("unsupported_event")
  }
  None
}
