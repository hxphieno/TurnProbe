///|
/// Evidence about one invocation. Result line 0 means no accepted receipt.
/// "withdrawn" means even the original call is outside the final trusted prefix.
#derive(ToJson)
pub struct CallChange {
  id : String
  call_line : Int32
  previous : String
  previous_result_line : Int32
  current : String
  result_line : Int32
}

///|
/// Compare accepted evidence at one physical line against the same capture at EOF.
/// This is a conservative review gate. It never authorizes retries.
#derive(ToJson)
pub struct Review {
  schema : String
  clear : Bool
  issues : Array[Finding]
  before : Report
  after : Report
  changes : Array[CallChange]
}

///|
priv struct Evidence {
  line : Int32
  mut outcome : String
  mut result : Int32
}

///|
fn index_calls(report : Report) -> Map[String, Evidence] {
  let calls = Map([])
  for s in report.sessions {
    for step in s.steps {
      guard step.id is Some(id) else { continue }
      if step.kind == "call" {
        calls[id] = Evidence::{
          line: step.line,
          outcome: "pending",
          result: 0,
        }
      } else if calls.get(id) is Some(call) {
        call.outcome = step.kind
        call.result = step.line
      }
    }
  }
  calls
}

///|
/// Summaries carry integrity and phase information. Keep output proportional
/// to changes, pending IDs and diagnostics, not every accepted event.
fn compact(report : Report) -> Report {
  { ..report, sessions: report.sessions.map(s => { ..s, steps: [], }), }
}

///|
/// A failed Codex decoder can stop early. Count only physical separators
/// when it stopped before the requested line. Never parse the suffix.
fn checkpoint_exists(capture : Capture, input : String, at : Int32) -> Bool {
  if at < 1 || at > 100000 {
    return false
  }
  if at <= capture.lines {
    return true
  }
  if capture.issues.is_empty() {
    return false
  }
  let mut n = 0
  for _ in json_lines(input) {
    n += 1
    if n == at {
      return true
    }
  }
  false
}

///|
/// Single-session incident comparison. The caller supplies a physical line,
/// including any blank lines. Both snapshots share one JSON decoding pass.
pub fn review(
  input : String,
  session~ : String,
  at~ : Int32,
  codex~ : Bool = false,
) -> Review {
  let capture = if codex {
    decode_codex(input, Some(session), None)
  } else {
    decode_events(input, Some(session), None)
  }
  let issues = []
  if !checkpoint_exists(capture, input, at) {
    issues.push(finding(0, "bad_checkpoint"))
  }
  let earlier : Map[String, Array[Event]] = Map([])
  if capture.groups.get(session) is Some(all) {
    let prefix = all.filter(e => e.line <= at)
    if !prefix.is_empty() {
      earlier[session] = prefix
    }
  }
  let prior_issues = capture.issues.filter(i => i.line <= at)
  let source = if codex { "codex" } else { "turnprobe" }
  let before = summarize(
    earlier,
    prior_issues,
    if capture.barrier <= at {
      capture.barrier
    } else {
      2147483647
    },
    true,
    source,
    Some(at),
  )
  let after = summarize(
    capture.groups,
    capture.issues,
    capture.barrier,
    true,
    source,
    None,
  )
  let past = index_calls(before)
  let final_calls = index_calls(after)
  let changes = []
  let mut clear = issues.is_empty() && before.issues.is_empty() && after.clean
  // Map iteration follows insertion order. The two halves are disjoint:
  // calls at or before the checkpoint first, then newly observed calls.
  for id, old in past {
    let (current, result_line) = match final_calls.get(id) {
      Some(latest) => (latest.outcome, latest.result)
      None => ("withdrawn", 0)
    }
    if old.outcome != "pending" && old.outcome == current {
      continue
    }
    if current != "ok" {
      clear = false
    }
    changes.push(CallChange::{
      id,
      call_line: old.line,
      previous: old.outcome,
      previous_result_line: old.result,
      current,
      result_line,
    })
  }
  for id, latest in final_calls {
    if !past.contains(id) {
      clear = false
      changes.push(CallChange::{
        id,
        call_line: latest.line,
        previous: "absent",
        previous_result_line: 0,
        current: latest.outcome,
        result_line: latest.result,
      })
    }
  }
  {
    schema: "turnprobe/review-v1",
    clear,
    issues,
    before: compact(before),
    after: compact(after),
    changes,
  }
}
