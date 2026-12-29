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
fn parse_row(input : StringView) -> Map[String, Json]? {
  let row = @json.parse(
    input,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    _ => return None
  }
  match row {
    Object(obj) => Some(obj)
    _ => None
  }
}
