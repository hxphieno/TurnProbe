///|
test "strict envelopes" {
  let row = parse_row("{\"session\":\"s\",\"seq\":1,\"type\":\"start\"}").unwrap()
  assert_eq(envelope(row, 1).unwrap().seq, 1)
  for
    value in [
      "0", "-1", "1.0", "1.00000000000000001", "1e1", "1000000001", "4294967297",
      "true", "\"1\"",
    ] {
    let obj = parse_row(
      "{\"session\":\"s\",\"seq\":\{value},\"type\":\"start\"}",
    ).unwrap()
    assert_true(envelope(obj, 1) is None)
  }
}

///|
test "duplicate fields and unsafe labels" {
  assert_true(parse_row("{\"seq\":1,\"seq\":2}") is Err("duplicate_key"))
  for name in ["", "a/b", "a b", "a\nb", "🎛"] {
    assert_true(identifier(Some(Json::string(name))) is None)
  }
}
