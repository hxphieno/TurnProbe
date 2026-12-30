///|
/// Diagnostic strings must never contain source bytes, file names or payloads.
priv suberror InputProblem {
  InputProblem(String)
}

///|
async fn fatal(code : String, json : Bool) -> Unit {
  let detail = hint(code)
  let message = if json {
    let error : Json = {
      "schema": "turnprobe/error-v1",
      "code": Json::string(code),
      "hint": Json::string(detail),
    }
    error.stringify()
  } else if code == "usage" {
    help
  } else {
    "turnprobe: \{code} - \{detail}"
  }
  @stdio.stderr.text.write(message + "\n") catch {
    _ => ()
  }
}

///|
fn hint(code : String) -> String {
  match code {
    "bad_checkpoint" => "Select an existing physical line between 1 and 100000."
    "usage" => "Run turnprobe --help. Put all options before the input file."
    "open_failed" => "Check the input file path and read permission."
    "read_failed" => "Check that the input is a readable file or pipe."
    "invalid_utf8" =>
      "Export UTF-8 again. Check for an incomplete final character."
    "input_too_large" =>
      "Use an input of at most 16 MiB, including any bytes after --through."
    "write_failed" =>
      "Check the output pipe or available disk space. Discard partial output."
    "bad_json_object" => "Use one valid JSON object per physical line."
    "incomplete_json" =>
      "Check for a truncated record. Recover the original line before retrying."
    "duplicate_key" => "Remove ambiguous duplicate JSON keys at the source."
    "nesting_limit" => "Reduce JSON nesting before export."
    "bad_envelope" =>
      "Check session, integer seq, type and required id. Remove extra fields."
    "row_too_long" =>
      "Keep each physical line within 1048576 UTF-16 code units."
    "line_limit" => "Audit at most 100000 physical lines per input."
    "session_not_found" =>
      "Match an exact session ID within the selected range."
    "empty_input" | "no_turn" =>
      "Check the capture and the selected line range."
    "duplicate" =>
      "Already counted once. Check redelivery or reconnect handling."
    "conflict" => "Compare both records. Neither version is trusted."
    "jump" | "late" => "Check producer sequence order and missing ranges."
    "reused_id" | "second_result" =>
      "Check earlier events for the same call ID."
    "orphan_result" => "Locate the matching call in this session."
    "unresolved_calls" => "Reconcile pending calls before finishing."
    "resume_required" | "unexpected_resume" =>
      "Pair each session failure with one explicit resume."
    "after_finish" | "missing_start" | "second_start" =>
      "Check session start and finish boundaries."
    "pre_turn_warning" =>
      "Replay continues. Check the original warning for possible lost events."
    "outside_turn" =>
      "Check the turn boundaries. Later events cannot safely be assigned."
    "bad_thread_error" =>
      "Expected a string message on the stream error. Check the original export."
    "bad_error_item" =>
      "Expected item.completed with a string message and optional warning severity."
    "bad_item_identity" | "item_identity_changed" | "item_type_changed" =>
      "Check item ID, kind and command or MCP identity."
    "contradictory_result" | "bad_exit_code" =>
      "Verify status against the command exit code or MCP error."
    "unsupported_item" | "unsupported_event" =>
      "Use the supported Codex subset or export normalized envelopes."
    "thread_mismatch" | "turn_mismatch" | "bad_turn_id" | "reused_turn_id" =>
      "Separate captures. Check the thread and explicit turn IDs before pairing calls."
    "premature_result" =>
      "An active item already has a terminal exit code or MCP error."
    _ => "Inspect the original thread and turn boundaries and item lifecycle."
  }
}
