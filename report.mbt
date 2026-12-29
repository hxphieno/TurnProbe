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
  replay~ : Bool = false,
) -> Report {
  let issues = []
  let groups : Map[String, Array[Event]] = Map([])
  let mut barrier = 2147483647
  let mut line = 0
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
    let obj = parse_row(row)
    let event = obj.bind(fn(o) { envelope(o, line) })
    if event is Some(ev) {
      if session is None || session == Some(ev.session) {
        groups.get_or_init(ev.session, fn() { [] }).push(ev)
      }
    } else {
      barrier = barrier.min(line)
      issues.push(
        finding(
          line,
          if obj is None {
            "bad_json_object"
          } else {
            "bad_envelope"
          },
        ),
      )
    }
  }
  if groups.is_empty() && issues.is_empty() {
    issues.push(
      finding(
        0,
        if session is None {
          "empty_input"
        } else {
          "session_not_found"
        },
      ),
    )
  }
  summarize(groups, issues, barrier, replay, "turnprobe")
}

///|
fn summarize(
  groups : Map[String, Array[Event]],
  issues : Array[Finding],
  barrier : Int32,
  replay : Bool,
  source : String,
) -> Report {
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
  { schema: "turnprobe/v1", source, clean, issues, sessions, }
}
