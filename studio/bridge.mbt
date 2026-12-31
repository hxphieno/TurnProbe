///|
/// Input and output stay in a local worker. These reports share the CLI schema.
#export_name("dispatch")
pub fn dispatch(
  mode : String,
  input : String,
  key : String,
  line : Int32,
  codex : Bool,
) -> String {
  let session = if key == "" { None } else { Some(key) }
  let through = if line > 0 { Some(line) } else { None }
  if mode == "review" || mode == "compare" {
    let review = @probe.review(input, session=key, at=line, codex~)
    if mode == "compare" {
      return @json.to_json(compare(review)).stringify()
    }
    return @json.to_json(review).stringify()
  }
  let replay = mode != "check"
  let report = if codex {
    @probe.audit_codex(input, session?, through?, replay~)
  } else {
    @probe.audit(input, session?, through?, replay~)
  }
  if mode == "workspace" {
    let workspace = Workspace::{ report, tracks: report.sessions.map(track), }
    return @json.to_json(workspace).stringify()
  }
  @json.to_json(report).stringify()
}
