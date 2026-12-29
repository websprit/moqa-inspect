///|
let usage =
  #|Usage: moqa-inspect [options] FILE
  #|
  #|Inspect a MOQA v1 recording without changing it. Use - for standard input.
  #|
  #|  --json               Write one JSON report to stdout
  #|  --min-records N      Require at least N complete records
  #|  --require-track KEY  Require an exact track key
  #|  --                   Interpret the next argument as a path
  #|  -h, --help           Show this help
  #|  -V, --version        Show the version
  #|
  #|Exit 0 on success, 1 on a failed check, 2 on a usage or I/O error.

///|
priv struct Options {
  path : String
  json : Bool
  min_records : UInt64
  track : String?
}

///|
fn parse_args(args : ArrayView[String]) -> Result[Options, String] {
  let mut path : String? = None
  let mut json = false
  let mut minimum : UInt64? = None
  let mut track : String? = None
  let mut flags = true
  for i = 0; i < args.length(); {
    let arg = args[i]
    match arg {
      "--" if flags => flags = false
      "--json" if flags => {
        if json {
          return Err("Duplicate --json")
        }
        json = true
      }
      "--min-records" if flags => {
        guard minimum is None && i + 1 < args.length() else {
          return Err("Supply --min-records once with a nonnegative integer")
        }
        let value = args[i + 1]
        if value.is_empty() || !value.iter().all(c => c >= '0' && c <= '9') {
          return Err("Expected a nonnegative decimal count")
        }
        let n = @string.parse_uint64(value, radix=10) catch {
          _ => return Err("Record count exceeds UInt64")
        }
        minimum = Some(n)
        continue i + 2
      }
      "--require-track" if flags => {
        guard track is None && i + 1 < args.length() else {
          return Err("Supply --require-track once with an exact key")
        }
        track = Some(args[i + 1])
        continue i + 2
      }
      _ => {
        if flags && arg.has_prefix("-") && arg != "-" {
          return Err("Unknown option " + @json.to_json(arg).stringify())
        }
        if path is Some(_) || arg.is_empty() {
          return Err("Expected a single recording path or -")
        }
        path = Some(arg)
      }
    }
    continue i + 1
  }
  guard path is Some(path) else { return Err("Missing recording path or -") }
  Ok({ path, json, min_records: minimum.unwrap_or(0UL), track, })
}

///|
fn render(report : @moqa_inspect.Report) -> String {
  let status = if report.ok { "OK" } else { "FAILED" }
  let lines = [
    "\{status}  records=\{report.records}  tracks=\{report.tracks.length()}  valid_bytes=\{report.valid_bytes}",
    "payload_bytes=\{report.payload_bytes}  properties_bytes=\{report.properties_bytes}",
  ]
  for track in report.tracks {
    // Quote keys so terminal control characters cannot affect the report.
    let key = @json.to_json(track.key).stringify()
    let span = track.max_arrival_ms - track.min_arrival_ms
    lines.push(
      "  \{key}  records=\{track.records}  payload_bytes=\{track.payload_bytes}  properties_bytes=\{track.properties_bytes}  first_group=\{track.first_group_id}  last_group=\{track.last_group_id}  arrival_span_ms=\{span}",
    )
  }
  if report.issue is Some(issue) {
    lines.push("Byte \{report.valid_bytes}  [\{issue.code}] \{issue.detail}")
  }
  lines.join("\n")
}

///|
async fn check(opts : Options) -> @moqa_inspect.Report {
  let min_records = opts.min_records
  let require_track = opts.track
  if opts.path == "-" {
    @moqa_inspect.scan(@stdio.stdin, min_records~, require_track?)
  } else {
    let file = @fs.open(opts.path, mode=ReadOnly)
    defer file.close()
    @moqa_inspect.scan(file, min_records~, require_track?)
  }
}

///|
async fn run(args : ArrayView[String]) -> (Int32, String) {
  match args {
    ["--help"] | ["-h"] => return (0, usage)
    ["--version"] | ["-V"] => return (0, "moqa-inspect 0.1.0")
    _ => ()
  }
  let opts = match parse_args(args) {
    Ok(o) => o
    Err(msg) => return (2, "\{msg}\n\{usage}")
  }
  let report = check(opts) catch {
    e => return (2, "Unable to inspect the recording. \{e}")
  }
  let output = if opts.json {
    @json.to_json(report).stringify()
  } else {
    render(report)
  }
  (if report.ok { 0 } else { 1 }, output)
}

///|
async fn main {
  let (code, output) = run(@env.args()[1:])
  let target = if code == 2 { @stdio.stderr } else { @stdio.stdout }
  target.write(output + "\n")
  if code != 0 {
    @env.exit(code)
  }
}
