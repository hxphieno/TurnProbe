///|
/// A span only exists for an accepted call. Zero is never a physical line.
#derive(ToJson)
priv struct Span {
  id : String
  start : Int32
  mut stop : Int32
  mut outcome : String
}

///|
#derive(ToJson)
priv struct Track {
  spans : Array[Span]
  peak : Int32
  focus : Int32
}

///|
/// Preserve arrival order and never join across sessions. The reducer has
/// already validated ID uniqueness and state transitions before this step.
fn track(session : @probe.Session) -> Track {
  let calls : Map[String, Span] = Map([])
  let mut peak = 0
  let mut focus = 0
  for step in session.steps {
    peak = peak.max(step.outstanding)
    if step.kind == "fail" && focus == 0 {
      focus = step.line
    }
    guard step.id is Some(id) else { continue }
    if step.kind == "call" {
      calls[id] = Span::{ id, start: step.line, stop: 0, outcome: "pending", }
    } else if calls.get(id) is Some(span) &&
      (step.kind == "ok" || step.kind == "error") {
      span.stop = step.line
      span.outcome = step.kind
    }
  }
  let spans = calls.values().to_array()
  if focus == 0 {
    focus = match spans {
      [first, ..] => first.start
      _ =>
        match session.steps {
          [first, ..] => first.line
          _ => 1
        }
    }
  }
  { spans, peak, focus, }
}

///|
#derive(ToJson)
priv struct Workspace {
  report : @probe.Report
  tracks : Array[Track]
}

///|
#derive(ToJson)
priv struct Comparison {
  review : @probe.Review
  added : Int32
  withdrawn : Int32
  overlap : Bool
  reason : String
}

///|
/// An extra invocation while an earlier one lacks a receipt merits a check.
/// Different IDs (and even matching labels) cannot prove duplicate effects.
fn compare(review : @probe.Review) -> Comparison {
  let mut added = 0
  let mut withdrawn = 0
  let mut first_new = 0
  let mut last_resolution = 0
  for change in review.changes {
    if change.previous == "absent" {
      added += 1
      if first_new == 0 || change.call_line < first_new {
        first_new = change.call_line
      }
    }
    if change.current == "withdrawn" ||
      (
        (change.previous == "ok" || change.previous == "error") &&
        change.current == "pending"
      ) {
      withdrawn += 1
    }
    if change.previous == "pending" && change.current != "withdrawn" {
      let end = if change.result_line == 0 {
        2147483647
      } else {
        change.result_line
      }
      last_resolution = last_resolution.max(end)
    }
  }
  let overlap = first_new > 0 && last_resolution > first_new
  let reason = if review.clear {
    "clear"
  } else if withdrawn > 0 {
    "withdrawn"
  } else if overlap {
    "overlap"
  } else if review.after.sessions is [after] {
    if after.action == "repair_log" {
      "repair"
    } else if !after.pending.is_empty() {
      "pending"
    } else if review.after.issues.any(i => i.code == "pre_turn_warning") {
      "warning"
    } else if added > 0 {
      "added"
    } else if after.errors > 0 {
      "failed_receipt"
    } else if after.phase != "finished" {
      "interrupted"
    } else {
      "inspect"
    }
  } else {
    "inspect"
  }
  { review, added, withdrawn, overlap, reason, }
}
