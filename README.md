# moqa-inspect

[中文说明](https://github.com/websprit/moqa-inspect/blob/main/README.zh-CN.md) · [Mooncakes](https://mooncakes.io/docs/websprit/moqa_inspect) · [CI](https://github.com/websprit/moqa-inspect/actions/workflows/ci.yml)

Check a [LunaCast](https://github.com/websprit/LunaCast) `.moqa` recording before replay or upload. The native CLI reads a file or stdin, reports per-track counts, and stops at the first malformed record. It opens recordings read-only and never prints payloads or properties. Track keys can identify participants, so review them before sharing a report.

## Install

Use a current [MoonBit toolchain](https://www.moonbitlang.com/download/) with a native C compiler. The tested compiler is moonc 1.0.0-rc3.

```sh
moon update
moon install websprit/moqa_inspect/cmd/moqa-inspect@0.1.1
moqa-inspect --version
```

## Check a recording

```sh
moqa-inspect meeting.moqa
moqa-inspect --json --min-records 1 --require-track demo/video meeting.moqa
moqa-inspect --json - < meeting.moqa
```

Use `--` before a filename that starts with a dash. Track matching is exact. A header-only file is structurally valid. Add `--min-records 1` to reject empty recordings. Use a known minimum to catch a missing tail when the last complete record ends on a clean boundary.

| Exit | Meaning |
| --- | --- |
| 0 | Complete stream and all requested checks passed |
| 1 | Damaged or unsupported input, metadata limit, or unmet recording expectation. Read the report on stdout. |
| 2 | Usage or I/O error. Read stderr. |

## Try a two-track example

From a clean checkout, generate a synthetic archive without starting a server. The example only needs the published LunaCast library.

```sh
git clone https://github.com/websprit/moqa-inspect.git
cd moqa-inspect
moon run --target native examples/sample.mbtx > demo.moqa
moon run --target native cmd/moqa-inspect -- --min-records 3 --require-track demo/video demo.moqa
```

The first two output lines are shown below. The video track has two records with 9 payload bytes. Audio has one record with 5 bytes.

```text
OK  records=3  tracks=2  valid_bytes=190
payload_bytes=14  properties_bytes=0
```

## Read a report

- `valid_bytes` is the length of the verified prefix, including the 8-byte header. For a malformed record, it is the zero-based offset of that record's length field. For a failed expectation it is the entire stream length. An invalid header gives zero.
- `--json` writes one JSON object. Counts, byte offsets, timestamps and group IDs are decimal strings to preserve 64-bit precision. A rejected input includes `issue.code` and `issue.detail`. Earlier complete records still contribute to the totals.
- Tracks appear in first-seen order. IDs describe arrival order and may decrease. The arrival span is the maximum minus the minimum recorded arrival time. This does not measure playback duration or packet loss.
- The scanner uses [LunaCast's MOQA v1 decoder](https://github.com/websprit/LunaCast/blob/0.2.15/archive/moqa_format.mbt) for each record. It reads ahead up to 64 KiB, accepts bodies up to 32 MiB and limits metadata to 4,096 distinct tracks and 1,048,576 UTF-16 code units of distinct track keys. A metadata limit produces `track_limit`.
- This checks framing, record layout and track-key UTF-8. It cannot authenticate payloads, validate a media codec, or detect every change to a structurally valid file. For a recording still being written, check again after the writer closes it.

## Use the library

Add `websprit/moqa_inspect@0.1.1` and `moonbitlang/async@0.22.11` to a native module. Import `websprit/moqa_inspect` and `moonbitlang/async/fs` in the calling package. The caller owns the reader. I/O errors propagate separately from a failed recording check.

```moonbit
async fn check_recording(path : String) -> Bool {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let report = @moqa_inspect.scan(file, min_records=1UL)
  report.ok
}
```

## Verify locally

```sh
moon check --target native --deny-warn
moon run --target native --deny-warn scripts/coverage.mbtx
moon test --target native --release --deny-warn
moon build --target native --release
moon run --target native scripts/large_stream.mbtx -- _build/native/release/build/cmd/moqa-inspect/moqa-inspect.exe
```

The last command constructs a 64 KiB record independently of the LunaCast encoder. It pipes 65,536 records followed by two bytes of an incomplete length field. The expected failure starts at byte 4,294,967,304, including the header. The test does not write a 4 GiB file.

[CI](https://github.com/websprit/moqa-inspect/actions/workflows/ci.yml) installs the CLI from the Mooncakes archive, starts the published LunaCast 0.2.15 relay, publisher and recorder on loopback, and checks both the real recording and a one-byte-short copy. To repeat this on Linux or macOS, put `lunacast`, `lunacast-cli` and `lunacast-recorder` in the same directory and pass its path as the last argument.

```sh
moon run --target native scripts/live_recording.mbtx -- \
  _build/native/release/build/cmd/moqa-inspect/moqa-inspect.exe /path/to/lunacast/bin
```

This companion project and LunaCast are maintained by [websprit](https://github.com/websprit). Distributed under [Apache-2.0](https://github.com/websprit/moqa-inspect/blob/main/LICENSE).
