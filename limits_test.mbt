///|
async test "metadata limits stop only at a new track, preserving earlier totals" {
  let buf = @buffer.from_bytes(@archive.moqa_magic)
  for n in 0..<4096 {
    buf.write_bytesview(
      @archive.encode_moqa_record(item(n.to_string(), 1UL, 0UL, b"")),
    )
  }
  buf.write_bytesview(@archive.encode_moqa_record(item("0", 2UL, 1UL, b"")))
  let expected = buf.length().to_uint64()
  buf.write_bytesview(
    @archive.encode_moqa_record(item("too-many", 0UL, 0UL, b"")),
  )
  let r = read(buf.to_bytes())
  expect_issue(r, "track_limit", expected, records=4097UL)
  assert_eq(r.tracks.length(), 4096)
  assert_eq(r.tracks[0].records, 2UL)
}

///|
async test "key storage has a separate budget even when very few tracks are used" {
  let buf = @buffer.from_bytes(@archive.moqa_magic)
  let key = "k".repeat(65530)
  for n in 0..<16 {
    buf.write_bytesview(
      @archive.encode_moqa_record(item(key + n.to_string(), 0UL, 0UL, b"")),
    )
  }
  let expected = buf.length().to_uint64()
  buf.write_bytesview(@archive.encode_moqa_record(item(key, 0UL, 0UL, b"")))
  let result = read(buf.to_bytes())
  expect_issue(result, "track_limit", expected, records=16UL)
}
