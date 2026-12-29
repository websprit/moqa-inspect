///|
fn item(
  key : String,
  group : UInt64,
  at : UInt64,
  payload : Bytes,
  properties~ : Bytes = b"",
) -> @archive.MoqaRecord {
  {
    track_key: key,
    subgroup_id: 0UL,
    group_id: group,
    object_id: 0UL,
    arrival_ms: at,
    payload,
    properties,
  }
}

///|
fn fixture(records : Array[@archive.MoqaRecord]) -> Bytes raise {
  let buf = @buffer.from_bytes(@archive.moqa_magic)
  for record in records {
    buf.write_bytesview(@archive.encode_moqa_record(record))
  }
  buf.to_bytes()
}

///|
async fn read(
  bytes : Bytes,
  chunk~ : Int32 = 4096,
  min_records~ : UInt64 = 0UL,
  require_track? : String,
) -> @moqa_inspect.Report {
  let input = @io.MemoryReader(w => {
    for i = 0; i < bytes.length(); i = i + chunk {
      let end = if i + chunk < bytes.length() {
        i + chunk
      } else {
        bytes.length()
      }
      w.write(bytes[i:end].to_owned())
    }
  })
  defer input.close()
  @moqa_inspect.scan(input, min_records~, require_track?)
}

///|
fn expect_issue(
  report : @moqa_inspect.Report,
  code : String,
  offset : UInt64,
  records~ : UInt64 = 0UL,
) -> Unit raise {
  assert_false(report.ok)
  assert_eq(report.valid_bytes, offset)
  assert_eq(report.records, records)
  guard report.issue is Some(issue) else { fail("Missing diagnostic") }
  assert_eq(issue.code, code)
  assert_false(issue.detail.is_empty())
}

///|
async test "a header-only archive is well formed but can fail a recording policy" {
  let report = read(@archive.moqa_magic)
  assert_true(report.ok)
  assert_eq(report.records, 0UL)
  assert_true(report.tracks.is_empty())
  assert_eq(report.valid_bytes, 8UL)
  assert_true(report.issue is None)
  expect_issue(
    read(@archive.moqa_magic, min_records=1UL),
    "too_few_records",
    8UL,
  )
  expect_issue(
    read(@archive.moqa_magic, require_track="cam"),
    "missing_track",
    8UL,
  )
}

///|
async test "multi-track files keep first-seen order and arrival range across reordering" {
  let bytes = fixture([
    item("room/视频", 7UL, 500UL, b"abc", properties=b"12"),
    item("audio", 0UL, 110UL, b"1234"),
    item("room/视频", 3UL, 300UL, b"a"),
    item("room/视频", 5UL, 700UL, b"", properties=b"3"),
  ])
  let report = read(
    bytes,
    chunk=1,
    min_records=4UL,
    require_track="room/视频",
  )
  assert_true(report.ok)
  assert_eq(report.valid_bytes, bytes.length().to_uint64())
  assert_eq(report.records, 4UL)
  assert_eq(report.payload_bytes, 8UL)
  assert_eq(report.properties_bytes, 3UL)
  assert_eq(report.tracks.length(), 2)
  let video = report.tracks[0]
  assert_eq(video.key, "room/视频")
  assert_eq(video.payload_bytes, 4UL)
  assert_eq(video.properties_bytes, 3UL)
  assert_eq(video.first_group_id, 7UL)
  assert_eq(video.last_group_id, 5UL)
  assert_eq(video.min_arrival_ms, 300UL)
  assert_eq(video.max_arrival_ms, 700UL)
  assert_eq(video.records, 3UL)
  assert_eq(report.tracks[1].key, "audio")
  let missing = read(bytes, require_track="视频")
  expect_issue(missing, "missing_track", report.valid_bytes, records=4UL)
}

///|
async test "all cut points return precisely the fully decoded prefix" {
  let first = item("a", 1UL, 0UL, b"frame-1", properties=b"\x07\x80")
  let second = item("b", 2UL, 30UL, b"frame-2")
  let bytes = fixture([first, second])
  let cut = fixture([first]).length()
  for n in 0..<=bytes.length() {
    let report = read(bytes[:n].to_owned(), chunk=7)
    let good = if n < 8 {
      0
    } else if n < cut {
      8
    } else if n < bytes.length() {
      cut
    } else {
      n
    }
    let count = if n < cut {
      0UL
    } else if n < bytes.length() {
      1UL
    } else {
      2UL
    }
    assert_eq(report.valid_bytes, good.to_uint64())
    assert_eq(report.records, count)
    if n == 8 || n == cut || n == bytes.length() {
      assert_true(report.ok)
    } else {
      let code = if n < 8 {
        "truncated_header"
      } else if n - good < 4 {
        "truncated_length"
      } else {
        "truncated_body"
      }
      expect_issue(report, code, good.to_uint64(), records=count)
    }
  }
  expect_issue(
    read(bytes[:cut].to_owned(), min_records=2UL),
    "too_few_records",
    cut.to_uint64(),
    records=1UL,
  )
}

///|
async test "unsupported versions and invalid frame lengths stop at the correct offset" {
  expect_issue(read(b"MOQA\x02\x00\x00\x00"), "invalid_header", 0UL)
  for
    prefix in [
      b"\x00\x00\x00\x00", b"\x00\x00\x00\x29", b"\x02\x00\x00\x01", b"\xff\xff\xff\xff",
    ] {
    expect_issue(read(@archive.moqa_magic + prefix), "invalid_length", 8UL)
  }
  expect_issue(
    read(@archive.moqa_magic + b"\x02\x00\x00\x00"),
    "truncated_body",
    8UL,
  )
}

///|
async test "the smallest legal record has a 42 byte body" {
  let raw = fixture([item("", 0UL, 0UL, b"")])
  let r = read(raw)
  assert_true(r.ok)
  assert_eq(r.valid_bytes, 54UL)
  assert_eq(r.tracks[0].key, "")
  assert_eq(r.payload_bytes, 0UL)
}

///|
async test "bad key bounds, invalid UTF-8 and invalid component sizes never enter totals" {
  let prefix = fixture([item("good", 4UL, 5UL, b"abc")])
  let record = @archive.encode_moqa_record(
    item("X", 5UL, 6UL, b"body", properties=b"AB"),
  )
  for index in [4, 6, 39, 45, 48] {
    let bad = Bytes::makei(record.length(), i => {
      if i == index {
        b'\xff'
      } else {
        record[i]
      }
    })
    let report = read(prefix + bad + record, min_records=3UL)
    expect_issue(
      report,
      "invalid_record",
      prefix.length().to_uint64(),
      records=1UL,
    )
    assert_eq(report.payload_bytes, 3UL)
    assert_eq(report.tracks.length(), 1)
  }
}

///|
async test "LunaCast and the streaming reader reject oversized fields at the same record" {
  let prefix = fixture([item("audio", 1UL, 10UL, b"abc", properties=b"p")])
  let frame = @archive.encode_moqa_record(item("音", 2UL, 11UL, b"yz"))
  // With empty properties the two length fields directly precede the payload.
  let payload_length_offset = frame.length() - 2 - 4
  for at in [payload_length_offset - 4, payload_length_offset] {
    let damaged = frame[:at].to_owned() +
      b"\x7f\xff\xff\xff" +
      frame[at + 4:].to_owned()
    let bytes = prefix + damaged + frame
    let decoded = Some(@archive.decode_moqa_bytes(bytes[:])) catch {
      @archive.ArchiveError(_) => None
    }
    assert_true(decoded is None)
    let r = read(bytes, chunk=3)
    expect_issue(r, "invalid_record", prefix.length().to_uint64(), records=1UL)
    assert_eq(r.tracks.length(), 1)
    assert_eq(r.tracks[0].key, "audio")
    assert_eq(r.properties_bytes, 1UL)
    assert_eq(r.payload_bytes, 3UL)
  }
}

///|
async test "JSON preserves UInt64, quotes keys and omits the media and property data" {
  let key = "line\n\"🔊\u{001b}"
  let last = 0xffff_ffff_ffff_ffffUL
  let r = read(
    fixture([
      item(key, last, last, b"private-sample", properties=b"private-metadata"),
    ]),
  )
  let text = @json.to_json(r).stringify()
  assert_true(text.contains("\"18446744073709551615\""))
  assert_false(text.contains("private"))
  assert_false(text.contains("\n"))
  assert_false(text.contains("\u{001b}"))
  assert_eq(@json.parse(text), @json.to_json(r))
}

///|
async test "chunking across the 64 KiB read window makes no difference" {
  let bytes = fixture([
    item("video", 1UL, 0UL, Bytes::make(200000, b'\x88')),
    item("video", 2UL, 9UL, b"end"),
  ])
  let r = read(bytes, chunk=4093)
  assert_true(r.ok)
  assert_eq(r.records, 2UL)
  assert_eq(r.payload_bytes, 200003UL)
  assert_eq(r, read(bytes, chunk=bytes.length()))
}

///|
async test "read a finalized recording from the public LunaCast file writer" {
  let dir = @fs.tmpdir(prefix="moqa-inspect-")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/two tracks.moqa"
  let writer = @archive.MoqaFileWriter::create(path)
  writer.append_record(item("camera", 1UL, 500UL, b"test data"))
  writer.append_record(item("audio", 1UL, 501UL, b"abc"))
  ignore(writer.close_and_finalize())
  let src = @fs.open(path, mode=ReadOnly)
  defer src.close()
  let r = @moqa_inspect.scan(src, require_track="camera", min_records=2UL)
  assert_true(r.ok)
  assert_eq(r.records, writer.records_written())
  assert_eq(r.valid_bytes, src.size().reinterpret_as_uint64())
  assert_eq(r.payload_bytes, 12UL)
  assert_eq(r.tracks.length(), 2)
}
