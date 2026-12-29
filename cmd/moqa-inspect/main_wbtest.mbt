///|
test "CLI keeps full track keys, unsigned thresholds and paths" {
  let args = [
    "--json", "--min-records", "18446744073709551615", "--require-track", "a/b",
    "--", "-movie",
  ]
  guard parse_args(args[:]) is Ok(opts) else { fail("Expected options") }
  assert_true(opts.json)
  assert_eq(opts.path, "-movie")
  assert_eq(opts.min_records, 0xffff_ffff_ffff_ffffUL)
  assert_eq(opts.track, Some("a/b"))
  guard parse_args(["-"]) is Ok(stdin) else { fail("Expected stdin") }
  assert_false(stdin.json)
  assert_eq(stdin.min_records, 0UL)
  assert_eq(stdin.path, "-")
  assert_eq(stdin.track, None)
}

///|
test "mistyped flags, counts and extra paths are not silently accepted" {
  let bad : Array[Array[String]] = [
    [],
    [""],
    ["--"],
    ["--unknown"],
    ["a", "b"],
    ["--json", "--json", "a"],
    ["--require-track"],
    ["--min-records"],
    ["--require-track", "a", "--require-track", "b", "test.moqa"],
    ["--min-records", "2", "--min-records", "3", "-"],
  ]
  for args in bad {
    assert_true(parse_args(args[:]) is Err(_))
  }
  for n in ["-1", "1.0", "0x7", "+7", "", " ", "1_000", "18446744073709551616"] {
    assert_true(parse_args(["--min-records", n, "-"]) is Err(_), msg=n)
  }
}

///|
async test "read-only file checks return one status for data failures" {
  let dir = @fs.tmpdir(prefix="moqa-cli-")
  defer @fs.rmdir(dir, recursive=true)
  let file = dir + "/a path.moqa"
  let key = "demo\n\u{001b}[33m"
  let encoded = @archive.encode_moqa_record({
    track_key: key,
    group_id: 7UL,
    subgroup_id: 0UL,
    object_id: 1UL,
    arrival_ms: 100UL,
    payload: b"hidden-data",
    properties: b"hidden-properties",
  })
  let original = @archive.moqa_magic + encoded
  @fs.write_file(file, original)
  let args : Options = {
    path: file,
    json: false,
    min_records: 1UL,
    track: Some(key),
  }
  let report = check(args)
  assert_true(report.ok)
  let text = render(report)
  assert_true(text.contains("records=1"))
  assert_true(text.contains("arrival_span_ms=0"))
  assert_false(text.contains("hidden-"))
  assert_false(text.contains("\u{001b}"))
  assert_true(text.contains("demo\\n"))
  let damaged = original + b"\x00"
  @fs.write_file(file, damaged)
  let result = check(args)
  assert_false(result.ok)
  assert_true(
    render(result).contains("Byte \{original.length()}  [truncated_length]"),
  )
  assert_eq(@fs.read_file(file).binary(), damaged)
}

///|
async test "CLI status codes for clean, rejected and malformed commands" {
  let dir = @fs.tmpdir(prefix="moqa-cli-")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/empty.moqa"
  @fs.write_file(path, @archive.moqa_magic)
  assert_eq(run(["--version"]), (0, "moqa-inspect 0.1.0"))
  assert_eq(run(["-h"]), (0, usage))
  let (code, result) = run([path, "--json"])
  assert_eq(code, 0)
  assert_true(@json.parse(result) is { "ok": true, "records": "0", .. })
  let (status, message) = run(["--min-records", "1", path])
  assert_eq(status, 1)
  assert_true(message.contains("too_few_records"))
  assert_eq(run(["--bad"]).0, 2)
  assert_eq(run([path + ".missing"]).0, 2)
}
