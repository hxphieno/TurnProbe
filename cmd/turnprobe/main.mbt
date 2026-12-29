///|
let help =
  #|TurnProbe 0.1.0 | offline agent call audit
  #|Usage: turnprobe (check|replay) [--session ID] [--through N] [--json] [--codex] FILE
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
  session : String?
  path : String
}

///|
fn options(args : ArrayView[String]) -> Options? {
  guard args is [mode, .. flags, path] && (mode == "check" || mode == "replay") else {
    return None
  }
  if path.is_empty() || (path.has_prefix("-") && path != "-") {
    return None
  }
  let mut session = None
  let mut through = None
  let mut json = false
  let mut codex = false
  for rest = flags {
    match rest {
      ["--through", raw, .. more] if through is None => {
        let n = @string.parse_int(raw, radix=10) catch { _ => return None }
        if n < 1 || n > 100000 || n.to_string() != raw {
          return None
        }
        through = Some(n)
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
  Some({ replay: mode == "replay", json, codex, through, session, path, })
}

///|
async fn bounded(reader : &@io.BinaryReader) -> String {
  let buffer = @buffer.Buffer()
  while reader.read() is Some(chunk) {
    if buffer.length() + chunk.length() > 16777216 {
      fail("size")
    }
    buffer.write_bytesview(chunk)
  }
  @utf8.decode(buffer.to_bytes())
}

///|
async fn input(path : String) -> String {
  if path == "-" {
    return bounded(@stdio.stdin)
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  bounded(file)
}

///|
fn render(report : @audit.Report) -> String {
  let rows = []
  if report.through is Some(n) {
    rows.push("SNAPSHOT through L\{n} (later records excluded)")
  }
  for issue in report.issues {
    rows.push("! L\{issue.line} \{issue.code}")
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
      rows.push("  ! L\{f.line} #\{f.seq} \{f.code}\{ref_line}")
    }
  }
  rows.push(if report.clean { "CLEAN" } else { "REVIEW" })
  rows.join("\n")
}

///|
async fn main {
  let args = @env.args()[1:]
  if args is ["--help"] {
    println(help)
    return
  }
  guard options(args) is Some(opts) else {
    @stdio.stderr.text.write(help + "\n")
    @env.exit(2)
  }
  let data = input(opts.path) catch {
    _ => {
      @stdio.stderr.text.write(
        "turnprobe: cannot read UTF-8 input (16 MiB maximum)\n",
      )
      @env.exit(2)
    }
  }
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
  println(
    if opts.json {
      @json.to_json(report).stringify()
    } else {
      render(report)
    },
  )
  if !report.clean {
    @env.exit(1)
  }
}
