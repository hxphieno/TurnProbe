///|
/// One normalized envelope. A sequence number belongs to a single session.
priv struct Event {
  session : String
  seq : Int32
  kind : String
  id : String?
  line : Int32
}

///|
/// Only print bounded identifiers, never the input record or tool arguments.
fn identifier(value : Json?) -> String? {
  guard value is Some(String(s)) && s.length() > 0 && s.length() <= 128 else {
    return None
  }
  for ch in s {
    guard ch is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '.' | '-' | '_' | ':') else {
      return None
    }
  }
  Some(s)
}

///|
/// Parse decimal digits directly to avoid rounding a fractional seq into an Int.
fn envelope(obj : Map[String, Json], line : Int32) -> Event? {
  guard identifier(obj.get("session")) is Some(session) &&
    obj.get("seq") is Some(Number(_, repr=Some(raw))) &&
    obj.get("type") is Some(String(kind)) else {
    return None
  }
  let seq = @string.parse_int(raw, radix=10) catch { _ => return None }
  guard seq >= 1 && seq <= 1000000000 && seq.to_string() == raw else {
    return None
  }
  let id = identifier(obj.get("id"))
  match kind {
    "call" | "ok" | "error" =>
      if id is None || obj.length() != 4 {
        return None
      }
    "start" | "finish" | "fail" | "resume" =>
      if obj.length() != 3 {
        return None
      }
    _ => return None
  }
  Some({ session, seq, kind, id, line, })
}

///|
/// Strip a single optional UTF-8 BOM at the start, never within records.
fn json_lines(input : String) -> Iter[StringView] {
  let text = input.strip_prefix("\u{FEFF}").unwrap_or(input[:])
  text.strip_suffix("\n").unwrap_or(text).split("\n")
}

///|
/// Bound the heap used for discarded payloads before asking core/json to
/// allocate the tree. Brackets inside JSON strings must have no effect.
fn too_deep(input : StringView) -> Bool {
  if input.length() <= 128 {
    return false
  }
  let mut depth = 0
  let mut quoted = false
  let mut escape = false
  for c in input {
    if quoted {
      if escape {
        escape = false
      } else if c == '\\' {
        escape = true
      } else if c == '"' {
        quoted = false
      }
    } else {
      match c {
        '"' => quoted = true
        '[' | '{' => {
          depth += 1
          if depth > 128 {
            return true
          }
        }
        ']' | '}' => {
          if depth == 0 {
            return false
          }
          depth -= 1
        }
        _ => ()
      }
    }
  }
  false
}

///|
/// RC3 exposes typed parse errors. Keep their translation isolated here:
/// never interpolate a parser error (it may echo keys or source data).
#warnings("-alert_visibility")
fn parse_row(input : StringView) -> Result[Map[String, Json], String] {
  if too_deep(input) {
    return Err("nesting_limit")
  }
  let row = @json.parse(
    input,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    @json.DuplicateKey(_, _) => return Err("duplicate_key")
    @json.InvalidEof => return Err("incomplete_json")
    @json.DepthLimitExceeded => return Err("nesting_limit")
    _ => return Err("bad_json_object")
  }
  match row {
    Object(obj) => Ok(obj)
    _ => Err("bad_json_object")
  }
}
