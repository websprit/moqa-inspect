# moqa-inspect

[English](https://github.com/websprit/moqa-inspect/blob/main/README.md) · [Mooncakes](https://mooncakes.io/docs/websprit/moqa_inspect) · [持续集成](https://github.com/websprit/moqa-inspect/actions/workflows/ci.yml)

回放或上传 [LunaCast](https://github.com/websprit/LunaCast) 的 `.moqa` 录制文件前，可以先检查文件结构。这个原生命令行工具支持文件和标准输入，逐轨统计，在第一条损坏记录处停止。文件以只读方式打开，报告不含媒体数据和属性原文。轨道名可能包含参会者信息，分享报告前请先检查。

## 安装

需要近期的 [MoonBit 工具链](https://www.moonbitlang.com/download/) 和本机 C 编译器。已用 moonc 1.0.0-rc3 验证。

```sh
moon update
moon install websprit/moqa_inspect/cmd/moqa-inspect@0.1.1
moqa-inspect --version
```

## 检查录制文件

```sh
moqa-inspect meeting.moqa
moqa-inspect --json --min-records 1 --require-track demo/video meeting.moqa
moqa-inspect --json - < meeting.moqa
```

文件名以短横线开头时，在文件名前加 `--`。轨道名按完整字符串匹配。只有文件头的录制也符合格式要求。要拒绝空录制，可加 `--min-records 1`。若文件正好在两条记录间中断，可用已知最少记录数检查是否缺失尾部。

| 退出码 | 含义 |
| --- | --- |
| 0 | 读取完整，所有指定的检查均通过 |
| 1 | 文件损坏、格式不支持、超过元数据限制或未达到指定条件。报告写入标准输出。 |
| 2 | 参数或读写错误。错误信息写入标准错误。 |

## 试用双轨样例

在新克隆的仓库内生成合成样本，无需启动服务。样例只用到已发布的 LunaCast 库。

```sh
git clone https://github.com/websprit/moqa-inspect.git
cd moqa-inspect
moon run --target native examples/sample.mbtx > demo.moqa
moon run --target native cmd/moqa-inspect -- --min-records 3 --require-track demo/video demo.moqa
```

输出的前两行如下。视频轨有两条记录，载荷共 9 字节。音频轨有一条记录，载荷 5 字节。

```text
OK  records=3  tracks=2  valid_bytes=190
payload_bytes=14  properties_bytes=0
```

## 读懂报告

- `valid_bytes` 是已验证前缀的字节数，包含 8 字节文件头。若记录损坏，该数值指向首条异常记录长度字段的起始位置，从 0 开始计数。若仅为指定条件未满足，该值等于流的完整长度。文件头无效时返回 0。
- `--json` 输出一个 JSON 对象。计数、字节位置、时间戳、组号均用十进制字符串保留 64 位精度。失败报告包含 `issue.code` 和 `issue.detail`，统计仍含此前已完整解码的记录。
- 轨道按首次出现顺序排列。首尾组号取自到达顺序，可能递减。到达跨度等于最大和最小到达时间之差，无法据此推算播放时长或丢包率。
- 每条记录交给 [LunaCast 的 MOQA v1 解码器](https://github.com/websprit/LunaCast/blob/0.2.15/archive/moqa_format.mbt)处理。预读最多 64 KiB，单条记录体上限 32 MiB，最多统计 4,096 个不同轨道，去重后轨道名总长上限为 1,048,576 个 UTF-16 码元。超过元数据限制时报 `track_limit`。
- 本工具检查分帧、记录结构和轨道名的 UTF-8 编码。它无法认证载荷、验证媒体编码或发现所有不影响结构的内容变更。对于仍在写入的文件，应等录制端关闭文件后再检查一次。

## 作为库使用

在原生模块中添加 `websprit/moqa_inspect@0.1.1` 和 `moonbitlang/async@0.22.11`。调用包需导入 `websprit/moqa_inspect` 和 `moonbitlang/async/fs`。调用方负责关闭读取器。I/O 报错通过异常传递，文件检查结果由报告返回。

```moonbit
async fn check_recording(path : String) -> Bool {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let report = @moqa_inspect.scan(file, min_records=1UL)
  report.ok
}
```

## 在本机验证

```sh
moon check --target native --deny-warn
moon run --target native --deny-warn scripts/coverage.mbtx
moon test --target native --release --deny-warn
moon build --target native --release
moon run --target native scripts/large_stream.mbtx -- _build/native/release/build/cmd/moqa-inspect/moqa-inspect.exe
```

最后一条命令独立于 LunaCast 编码器构造一条 64 KiB 的记录，经管道连续送入 65,536 条记录，再写入长度字段的前两个字节。计入文件头，预期异常位置为第 4,294,967,304 字节（从 0 开始）。该测试无需写入 4 GiB 文件。

[CI](https://github.com/websprit/moqa-inspect/actions/workflows/ci.yml)从 Mooncakes 待发布归档安装命令行工具，在回环地址启动 LunaCast 0.2.15 正式版中继、发布端和录制端，分别验证实录和删去末尾一字节的副本。在 Linux 或 macOS 上复测时，将 `lunacast`、`lunacast-cli`、`lunacast-recorder` 放在同一目录，最后一个参数传入该目录的路径。

```sh
moon run --target native scripts/live_recording.mbtx -- \
  _build/native/release/build/cmd/moqa-inspect/moqa-inspect.exe /path/to/lunacast/bin
```

本工具与 LunaCast 均由 [websprit](https://github.com/websprit) 维护，采用 [Apache-2.0](https://github.com/websprit/moqa-inspect/blob/main/LICENSE) 许可证。
