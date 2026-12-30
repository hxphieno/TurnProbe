///|
let help =
  #|TurnProbe 0.2.0 | offline agent call audit
  #|Usage: turnprobe (check|replay) [--session ID] [--through N] [--json] [--codex] FILE
  #|       turnprobe review --session ID --at N [--json] [--codex] FILE
  #|review compares line N with EOF. New calls, errors on pending calls,
  #|unresolved work or suspect evidence require review (exit 1).
  #|Use --session=ID for IDs starting with --.
  #|--through N limits the audit to physical lines 1..N (including blank lines).
  #|--codex projects commands and MCP calls in one Codex exec JSON stream.
  #|FILE is UTF-8 JSONL, or - for stdin. Maximum 16 MiB.
  #|check reports totals. replay includes each accepted transition.
  #|Exit: 0 clean lifecycle, 1 findings or unfinished, 2 usage or I/O.
  #|No tools are executed. Verify pending IDs before any retry.

///|
priv struct Options {
  replay : Bool
  codex : Bool
  json : Bool
  through : Int32?
  checkpoint : Int32?
  session : String?
  path : String
}

///|
fn options(args : ArrayView[String]) -> Options? {
  guard args is [mode, .. flags, path] &&
    (mode == "check" || mode == "replay" || mode == "review") else {
    return None
  }
  if path.is_empty() || (path.has_prefix("-") && path != "-") {
    return None
  }
  let mut session = None
  let mut through = None
  let mut checkpoint = None
  let mut json = false
  let mut codex = false
  for rest = flags {
    match rest {
      [flag, raw, .. more] if (
          flag == "--through" && mode != "review" && through is None
        ) ||
        (flag == "--at" && mode == "review" && checkpoint is None) => {
        let n = @string.parse_int(raw, radix=10) catch { _ => return None }
        if n < 1 || n > 100000 || n.to_string() != raw {
          return None
        }
        if mode == "review" {
          checkpoint = Some(n)
        } else {
          through = Some(n)
        }
        continue more
      }
      ["--codex", .. more] if !codex => {
        codex = true
        continue more
      }
      ["--json", .. more] if !json => {
        json = true
        continue more
      }
      ["--session", id, .. more] if session is None &&
        !id.has_prefix("--") &&
        !id.is_empty() => {
        session = Some(id)
        continue more
      }
      [raw, .. more] if session is None => {
        guard raw.strip_prefix("--session=") is Some(id) && !id.is_empty() else {
          return None
        }
        session = Some(id.to_owned())
        continue more
      }
      [] => break
      _ => return None
    }
  }
  if mode == "review" && (checkpoint is None || session is None) {
    return None
  }
  Some({
    checkpoint,
    replay: mode == "replay",
    json,
    codex,
    through,
    session,
    path,
  })
}

///|
async fn bounded(reader : &@io.BinaryReader) -> String {
  let buffer = @buffer.Buffer()
  while reader.read() is Some(chunk) {
    if buffer.length() + chunk.length() > 16777216 {
      raise InputProblem("input_too_large")
    }
    buffer.write_bytesview(chunk)
  }
  @utf8.decode(buffer.to_bytes()) catch {
    _ => raise InputProblem("invalid_utf8")
  }
}

///|
async fn input(path : String) -> String {
  if path == "-" {
    return bounded(@stdio.stdin)
  }
  let file = @fs.open(path, mode=ReadOnly) catch {
    _ => raise InputProblem("open_failed")
  }
  defer file.close()
  bounded(file)
}

///|
fn render(report : @audit.Report, verdict~ : Bool = true) -> String {
  let rows = []
  if report.through is Some(n) {
    rows.push("SNAPSHOT through L\{n} (later records excluded)")
  }
  for issue in report.issues {
    let location = if issue.line == 0 { "input" } else { "L\{issue.line}" }
    rows.push("! \{location} \{issue.code} - \{hint(issue.code)}")
  }
  for s in report.sessions {
    rows.push(
      "[\{s.session}] \{s.phase} -> \{s.action}  applied=\{s.applied}/\{s.observed}",
    )
    for e in s.steps {
      let label = match e.id {
        Some(id) => " " + id
        None => ""
      }
      rows.push(
        "  L\{e.line} #\{e.seq} \{e.kind}\{label}  outstanding=\{e.outstanding}",
      )
    }
    rows.push(
      "  calls=\{s.calls} ok=\{s.succeeded} errors=\{s.errors} failures=\{s.failures} resumes=\{s.resumes} duplicates=\{s.duplicates}",
    )
    if !s.pending.is_empty() {
      let ids = s.pending.join(", ")
      rows.push("  verify externally before retry: \{ids}")
    }
    for gap in s.gaps {
      rows.push("  ! missing #\{gap.first}..\{gap.last}")
    }
    for f in s.findings {
      let ref_line = if f.related_line == 0 {
        ""
      } else {
        " (first L\{f.related_line})"
      }
      rows.push(
        "  ! L\{f.line} #\{f.seq} \{f.code}\{ref_line} - \{hint(f.code)}",
      )
    }
  }
  if verdict {
    rows.push(if report.clean { "CLEAN" } else { "REVIEW" })
  }
  rows.join("\n")
}

///|
async fn main {
  let args = @env.args()[1:]
  if args is ["--help"] {
    @stdio.stdout.text.write(help + "\n") catch {
      _ => {
        fatal("write_failed", false)
        @env.exit(2)
      }
    }
    return
  }
  guard options(args) is Some(opts) else {
    fatal("usage", args.contains("--json"))
    @env.exit(2)
  }
  let data = input(opts.path) catch {
    InputProblem(code) => {
      fatal(code, opts.json)
      @env.exit(2)
    }
    _ => {
      fatal("read_failed", opts.json)
      @env.exit(2)
    }
  }
  let (output, pass) = if opts.checkpoint is Some(at) &&
    opts.session is Some(session) {
    let review = @audit.review(data, session~, at~, codex=opts.codex)
    (
      if opts.json {
        @json.to_json(review).stringify()
      } else {
        render_review(review, at)
      },
      review.clear,
    )
  } else {
    let report = if opts.codex {
      @audit.audit_codex(
        data,
        session?=opts.session,
        through?=opts.through,
        replay=opts.replay,
      )
    } else {
      @audit.audit(
        data,
        session?=opts.session,
        through?=opts.through,
        replay=opts.replay,
      )
    }
    let output = if opts.json {
      @json.to_json(report).stringify()
    } else {
      render(report)
    }
    (output, report.clean)
  }
  @stdio.stdout.text.write(output + "\n") catch {
    _ => {
      fatal("write_failed", opts.json)
      @env.exit(2)
    }
  }
  if !pass {
    @env.exit(1)
  }
}

///|
fn render_review(r : @audit.Review, at : Int32) -> String {
  let rows = ["CHECKPOINT L\{at} -> EOF"]
  for issue in r.issues {
    rows.push("! \{issue.code} - \{hint(issue.code)}")
  }
  for issue in r.before.issues {
    if issue.line == 0 {
      rows.push("! at L\{at} \{issue.code} - \{hint(issue.code)}")
    }
  }
  for s in r.before.sessions {
    rows.push(
      "[\{s.session}] at L\{at}: \{s.phase}  pending=\{s.pending.length()}",
    )
  }
  for c in r.changes {
    let old = if c.previous_result_line == 0 {
      c.previous
    } else {
      "\{c.previous}@L\{c.previous_result_line}"
    }
    let current = if c.result_line == 0 {
      c.current
    } else {
      "\{c.current}@L\{c.result_line}"
    }
    rows.push("  L\{c.call_line} \{c.id}: \{old} -> \{current}")
  }
  rows.push(
    if r.after.clean {
      "EOF lifecycle complete"
    } else {
      "EOF lifecycle requires review"
    },
  )
  rows.push(render(r.after, verdict=false))
  rows.push(
    if r.clear {
      "CHECKPOINT CLEAR"
    } else {
      "CHECKPOINT REVIEW - verify externally, do not retry automatically"
    },
  )
  rows.join("\n")
}
