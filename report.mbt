///|
/// A diagnostic refers to an original physical line. Zero denotes EOF.
#derive(ToJson)
pub struct Finding {
  line : Int32
  code : String
  seq : Int32
  related_line : Int32
}

///|
/// A missing interval, inclusive, measured across all observed numbers.
#derive(ToJson)
pub struct Gap {
  first : Int32
  last : Int32
}

///|
/// One accepted transition. No command text or tool payload is retained.
#derive(ToJson)
pub struct Step {
  line : Int32
  seq : Int32
  kind : String
  id : String?
  outstanding : Int32
}

///|
/// State reconstructed from a contiguous, unambiguous prefix only.
#derive(ToJson)
pub struct Session {
  session : String
  observed : Int32
  applied : Int32
  phase : String
  action : String
  calls : Int32
  succeeded : Int32
  errors : Int32
  failures : Int32
  resumes : Int32
  duplicates : Int32
  pending : Array[String]
  gaps : Array[Gap]
  findings : Array[Finding]
  steps : Array[Step]
}

///|
/// A stable snapshot. Global problems affect every selected session.
#derive(ToJson)
pub struct Report {
  schema : String
  source : String
  through : Int32?
  clean : Bool
  issues : Array[Finding]
  sessions : Array[Session]
}

///|
fn finding(
  line : Int32,
  code : String,
  seq~ : Int32 = 0,
  related_line~ : Int32 = 0,
) -> Finding {
  { line, code, seq, related_line, }
}

///|
/// Audit normalized JSONL. Selection applies after decoding the entire source.
pub fn audit(
  input : String,
  session? : String,
  through? : Int32,
  replay~ : Bool = false,
) -> Report {
  let c = decode_events(input, session, through)
  let issues = c.issues
  let groups = c.groups
  if groups.is_empty() && issues.is_empty() && session is None {
    issues.push(finding(0, "empty_input"))
  }
  summarize(groups, issues, c.barrier, replay, "turnprobe", through)
}

///|
fn decode_events(
  input : String,
  session : String?,
  through : Int32?,
) -> Capture {
  let issues = []
  let groups : Map[String, Array[Event]] = Map([])
  let (barrier, lines) = scan(input, through, issues, false, fn(obj, line) {
    guard envelope(obj, line) is Some(ev) else { return Some("bad_envelope") }
    if session is None || session == Some(ev.session) {
      groups.get_or_init(ev.session, fn() { [] }).push(ev)
    }
    None
  })
  { groups, issues, barrier, lines, }
}

///|
fn summarize(
  groups : Map[String, Array[Event]],
  issues : Array[Finding],
  barrier : Int32,
  replay : Bool,
  source : String,
  through : Int32?,
) -> Report {
  if groups.is_empty() && issues.all(i => i.code == "pre_turn_warning") {
    issues.push(finding(0, "session_not_found"))
  }
  let names = groups.keys().to_array()
  names.sort_by(String::lexical_compare)
  let sessions = []
  let mut clean = issues.is_empty()
  for name in names {
    let result = reduce(name, groups[name], barrier, replay)
    if result.action != "done" || !result.findings.is_empty() {
      clean = false
    }
    sessions.push(result)
  }
  { schema: "turnprobe/v1", source, through, clean, issues, sessions, }
}
