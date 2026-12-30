///|
/// Inspect complete physical lines, retaining line numbers even when blank.
/// A bad row cannot safely be assigned to any one session. Return the first
/// barrier for prefix replay. A stateful decoder must also stop consuming.
fn scan(
  input : String,
  through : Int32?,
  issues : Array[Finding],
  stop_on_error : Bool,
  consume : (Map[String, Json], Int32) -> String?,
) -> (Int32, Int32) {
  let mut barrier = 2147483647
  let mut line = 0
  for row in json_lines(input) {
    if through is Some(n) && line >= n {
      break
    }
    line += 1
    if line > 100000 || row.length() > 1048576 {
      issues.push(
        finding(line, if line > 100000 { "line_limit" } else { "row_too_long" }),
      )
      return (barrier.min(line), line)
    }
    if row.trim(chars=" \t\r").is_empty() {
      continue
    }
    let problem = match parse_row(row) {
      Ok(obj) => consume(obj, line)
      Err(code) => Some(code)
    }
    if problem is Some(code) {
      barrier = barrier.min(line)
      issues.push(finding(line, code))
      if stop_on_error {
        break
      }
    }
  }
  (barrier, line)
}

///|
priv struct Capture {
  groups : Map[String, Array[Event]]
  issues : Array[Finding]
  barrier : Int32
  lines : Int32
}
