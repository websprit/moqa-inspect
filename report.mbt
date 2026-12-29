///|
/// A single track in encounter order. Arrival times refer to capture time, not media duration.
/// Group IDs are the first and last seen on disk. Reordering and gaps are allowed.
#derive(Debug, Eq, ToJson)
pub struct Track {
  key : String
  records : UInt64
  payload_bytes : UInt64
  properties_bytes : UInt64
  first_group_id : UInt64
  last_group_id : UInt64
  min_arrival_ms : UInt64
  max_arrival_ms : UInt64
}

///|
/// The first failed check. The record starts at Report.valid_bytes.
/// For an unmet expectation, valid_bytes points to the end of the stream.
#derive(Debug, Eq, ToJson)
pub struct Issue {
  code : String
  detail : String
}

///|
/// Only complete, decoded records contribute to the totals.
/// All UInt64 fields are serialized as decimal strings for lossless JSON round trips.
#derive(Debug, Eq, ToJson)
pub struct Report {
  ok : Bool
  valid_bytes : UInt64
  records : UInt64
  payload_bytes : UInt64
  properties_bytes : UInt64
  tracks : Array[Track]
  issue : Issue?
}

///|
priv struct Summary {
  mut valid_bytes : UInt64
  mut records : UInt64
  mut payload_bytes : UInt64
  mut properties_bytes : UInt64
  mut key_units : Int32
  by_key : Map[String, Track]
}

///|
fn Summary::new() -> Summary {
  {
    valid_bytes: 0UL,
    records: 0UL,
    payload_bytes: 0UL,
    properties_bytes: 0UL,
    key_units: 0,
    by_key: {},
  }
}

///|
fn Summary::finish(self : Summary, issue? : Issue) -> Report {
  {
    ok: issue is None,
    valid_bytes: self.valid_bytes,
    records: self.records,
    payload_bytes: self.payload_bytes,
    properties_bytes: self.properties_bytes,
    tracks: self.by_key.values().to_array(),
    issue,
  }
}

///|
fn Summary::stop(self : Summary, code : String, detail : String) -> Report {
  self.finish(issue={ code, detail, })
}

///|
/// Limit metadata independently of file size. Do not keep payloads, even for the last object.
fn Summary::add(
  self : Summary,
  item : @archive.MoqaRecord,
  record_bytes : Int32,
) -> Issue? {
  let key = item.track_key
  let payload = item.payload.length().to_uint64()
  let properties = item.properties.length().to_uint64()
  let track : Track = match self.by_key.get(key) {
    None => {
      if self.by_key.length() >= 4096 || self.key_units + key.length() > 1048576 {
        return Some({
          code: "track_limit",
          detail: "Track count or total key length exceeds the inspection limit",
        })
      }
      self.key_units += key.length()
      {
        key,
        records: 1UL,
        payload_bytes: payload,
        properties_bytes: properties,
        first_group_id: item.group_id,
        last_group_id: item.group_id,
        min_arrival_ms: item.arrival_ms,
        max_arrival_ms: item.arrival_ms,
      }
    }
    Some(old) =>
      {
        ..old,
        records: old.records + 1UL,
        payload_bytes: old.payload_bytes + payload,
        properties_bytes: old.properties_bytes + properties,
        last_group_id: item.group_id,
        min_arrival_ms: if item.arrival_ms < old.min_arrival_ms {
          item.arrival_ms
        } else {
          old.min_arrival_ms
        },
        max_arrival_ms: if item.arrival_ms > old.max_arrival_ms {
          item.arrival_ms
        } else {
          old.max_arrival_ms
        },
      }
  }
  self.by_key[key] = track
  self.records += 1UL
  self.valid_bytes += record_bytes.to_uint64()
  self.payload_bytes += payload
  self.properties_bytes += properties
  None
}
