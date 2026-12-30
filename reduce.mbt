///|
/// Index before applying. A late conflict invalidates the *first* version too.
/// Keep arrival order for replay. The sorted index only measures actual holes.
fn reduce(
  name : String,
  events : Array[Event],
  barrier : Int32,
  replay : Bool,
) -> Session {
  let seen : Map[Int32, Event] = Map([])
  let findings = []
  let gaps = []
  let mut next = 1
  let mut duplicates = 0
  let mut stop = barrier
  for ev in events {
    if seen.get(ev.seq) is Some(prev) {
      let equal = ev.kind == prev.kind && ev.id == prev.id
      if equal {
        duplicates += 1
      } else {
        stop = stop.min(prev.line)
      }
      findings.push(
        finding(
          ev.line,
          if equal {
            "duplicate"
          } else {
            "conflict"
          },
          seq=ev.seq,
          related_line=prev.line,
        ),
      )
      continue
    }
    seen[ev.seq] = ev
    if ev.seq != next {
      stop = stop.min(ev.line)
      findings.push(
        finding(
          ev.line,
          if ev.seq < next {
            "late"
          } else {
            "jump"
          },
          seq=ev.seq,
        ),
      )
    }
    next = next.max(ev.seq + 1)
  }
  // Unique positive integers fill 1..max iff their count equals max.
  // Out-of-order evidence is still reported above, even if a gap later fills.
  if seen.length() < next - 1 {
    let numbers = seen.keys().to_array()
    numbers.sort()
    let mut previous = 0
    for n in numbers {
      if n > previous + 1 {
        gaps.push({ first: previous + 1, last: n - 1, })
      }
      previous = n
    }
  }

  let steps = []
  let state = Machine::new()
  let mut applied = 0
  let mut blocked = stop != 2147483647
  for ev in events {
    if ev.line >= stop {
      break
    }
    if ev.seq <= applied {
      continue
    }
    if state.apply(ev) is Some(code) {
      findings.push(finding(ev.line, code, seq=ev.seq))
      blocked = true
      break
    }
    applied += 1
    if replay {
      steps.push({
        line: ev.line,
        seq: ev.seq,
        kind: ev.kind,
        id: ev.id,
        outstanding: state.pending.length(),
      })
    }
  }
  let pending = state.pending.keys().to_array()
  pending.sort_by(String::lexical_compare)
  let action = if blocked {
    "repair_log"
  } else if !pending.is_empty() {
    "reconcile"
  } else {
    match state.phase {
      "finished" => "done"
      "failed" => "await_resume"
      _ => "await_events"
    }
  }
  {
    session: name,
    observed: events.length(),
    applied,
    phase: state.phase,
    action,
    calls: state.calls.length(),
    succeeded: state.succeeded,
    errors: state.errors,
    failures: state.failures,
    resumes: state.resumes,
    duplicates,
    pending,
    gaps,
    findings,
    steps,
  }
}

///|
priv struct Machine {
  mut phase : String
  calls : Map[String, Bool]
  pending : Map[String, Bool]
  mut succeeded : Int32
  mut errors : Int32
  mut failures : Int32
  mut resumes : Int32
}

///|
fn Machine::new() -> Machine {
  {
    phase: "new",
    calls: Map([]),
    pending: Map([]),
    succeeded: 0,
    errors: 0,
    failures: 0,
    resumes: 0,
  }
}

///|
/// Reject before mutation. Never treat transport failure as a tool result.
fn Machine::apply(self : Machine, ev : Event) -> String? {
  if self.phase == "finished" {
    return Some("after_finish")
  }
  if self.phase == "new" && ev.kind != "start" {
    return Some("missing_start")
  }
  if self.phase == "failed" && ev.kind != "resume" {
    return Some("resume_required")
  }
  match (ev.kind, ev.id) {
    ("start", _) => {
      if self.phase != "new" {
        return Some("second_start")
      }
      self.phase = "active"
    }
    // Codex-only observations keep the physical line and pending count.
    // Standard envelopes cannot inject these internal event kinds.
    ("thread_error" | "item_error" | "item_warning", None) => ()
    ("call", Some(id)) => {
      if self.calls.contains(id) {
        return Some("reused_id")
      }
      self.calls[id] = true
      self.pending[id] = true
    }
    ("ok" | "error", Some(id)) => {
      if !self.calls.contains(id) {
        return Some("orphan_result")
      }
      if !self.pending.contains(id) {
        return Some("second_result")
      }
      self.pending.remove(id)
      if ev.kind == "ok" {
        self.succeeded += 1
      } else {
        self.errors += 1
      }
    }
    ("fail", _) => {
      self.phase = "failed"
      self.failures += 1
    }
    ("resume", _) => {
      if self.phase != "failed" {
        return Some("unexpected_resume")
      }
      self.phase = "active"
      self.resumes += 1
    }
    ("finish", _) => {
      if !self.pending.is_empty() {
        return Some("unresolved_calls")
      }
      self.phase = "finished"
    }
    _ => return Some("unsupported_event")
  }
  None
}
