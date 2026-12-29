///|
/// MOQA v1 has a two-byte track key length, four 64-bit fields, and
/// two four-byte lengths. LunaCast caps the entire record body at 32 MiB.
const MIN_BODY : Int32 = 42

///|
const MAX_BODY : Int32 = 33554432

///|
priv struct Cursor {
  reader : &@io.Reader
  mut pending : BytesView
}

///|
/// Amortize small reads and tolerate short reads from pipes. A short return
/// means EOF. Real I/O failures propagate to the caller.
async fn Cursor::append(
  self : Cursor,
  dst : @buffer.Buffer,
  wanted : Int32,
) -> Int32 {
  let mut n = 0
  while n < wanted {
    if self.pending.is_empty() {
      guard self.reader.read_some(max_len=65536) is Some(chunk) else { break }
      self.pending = chunk[:]
    }
    let remaining = wanted - n
    let available = self.pending.length()
    let take = if remaining < available { remaining } else { available }
    dst.write_bytesview(self.pending[:take])
    self.pending = self.pending[take:]
    n += take
  }
  n
}

///|
fn length_be(bytes : BytesView) -> Int32 {
  (bytes[0].to_int() << 24) |
  (bytes[1].to_int() << 16) |
  (bytes[2].to_int() << 8) |
  bytes[3].to_int()
}

///|
/// Check component sizes with subtraction before computing indexes. The
/// LunaCast decoder remains responsible for the full record and UTF-8.
fn check_bounds(body : BytesView) -> String? {
  let key_len = (body[0].to_int() << 8) | body[1].to_int()
  let room = body.length() - MIN_BODY
  if key_len > room {
    return Some("Track key exceeds the record boundary")
  }
  let p = 2 + key_len + 32
  let props = length_be(body[p:])
  if props < 0 || props > room - key_len {
    return Some("Properties exceed the record boundary")
  }
  if length_be(body[p + 4 + props:]) != room - key_len - props {
    return Some("Payload length does not match the record boundary")
  }
  None
}

///|
/// Inspect a MOQA v1 stream without storing the recording. The caller owns
/// the reader. The scanner may read ahead up to one 64 KiB chunk. Structural
/// failures return a report for the complete prefix. I/O errors propagate.
/// Optional expectations are checked only after reaching clean EOF.
///
/// ```mbt check
/// async test {
///   let source = @io.MemoryReader(w => w.write(@archive.moqa_magic))
///   defer source.close()
///   let report = @moqa_inspect.scan(source, min_records=1UL)
///   assert_false(report.ok)
///   assert_eq(report.valid_bytes, 8UL)
/// }
/// ```
pub async fn scan(
  reader : &@io.Reader,
  min_records~ : UInt64 = 0UL,
  require_track? : String,
) -> Report {
  let summary = Summary::new()
  let cursor = Cursor::{ reader, pending: b""[:], }
  let frame = @buffer.Buffer()
  let header = @archive.moqa_magic
  let got = cursor.append(frame, header.length())
  if got != header.length() {
    return summary.stop(
      "truncated_header",
      "Incomplete MOQA header (\{got} bytes)",
    )
  }
  if frame.to_bytes() != header {
    return summary.stop("invalid_header", "Expected a MOQA v1 header")
  }
  summary.valid_bytes = header.length().to_uint64()
  while true {
    // Feed exactly one record to LunaCast. A bad tail cannot erase a good prefix.
    frame.reset()
    frame.write_bytesview(header)
    let n = cursor.append(frame, 4)
    if n == 0 {
      break
    }
    if n != 4 {
      return summary.stop("truncated_length", "Read \{n} of 4 length bytes")
    }
    let size = length_be(frame.to_bytes()[header.length():])
    if size < MIN_BODY || size > MAX_BODY {
      return summary.stop(
        "invalid_length", "Record body must be 42 to 33554432 bytes",
      )
    }
    let got = cursor.append(frame, size)
    if got != size {
      return summary.stop("truncated_body", "Read \{got} of \{size} body bytes")
    }
    let bytes = frame.to_bytes()
    if check_bounds(bytes[header.length() + 4:]) is Some(problem) {
      return summary.stop("invalid_record", problem)
    }
    let decoded = @archive.decode_moqa_bytes(bytes) catch {
      @archive.ArchiveError(reason) =>
        return summary.stop("invalid_record", reason)
    }
    guard decoded is [record] else {
      return summary.stop(
        "invalid_record", "Expected exactly one decoded record",
      )
    }
    if summary.add(record, 4 + size) is Some(problem) {
      return summary.finish(issue=problem)
    }
  }
  if summary.records < min_records {
    return summary.stop(
      "too_few_records",
      "Minimum record count is \{min_records}",
    )
  }
  if require_track is Some(key) && !summary.by_key.contains(key) {
    return summary.stop("missing_track", "Required track was not recorded")
  }
  summary.finish()
}
