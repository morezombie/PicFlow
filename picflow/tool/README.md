# 本地诊断工具

命令从 `picflow/` 运行。常规测试不需要外部网站、用户配置或历史快照。

```sh
./flutterw test test/offline_replay_test.dart
dart tool/soak.dart 5 1
```

第一条命令在临时目录生成一个栏目和六篇作品，分别检查自动识别与点选所得的阅读规则。第二条命令运行五轮并发、取消、页面解析和顺序检查，从种子 1 开始。日志中的内存值为当前进程的常驻内存。

## 回放自己的快照

仅使用你有权保存和处理的内容。工作目录建议放在忽略的 `build/snapshots/` 下，包含三个部分。

- `samples.json` 是栏目数组。每项包含 `name`、`url` 和 `samples`，可选择提供 `tags`。每篇样例提供 `url`、`image_links` 预期总数和按原顺序排列的 `images` 数组。每张图片有 `url` 字段。
- `fixed.jsonl` 每行是一个数组，依次记录请求地址、文件名、HTTP 状态、最终地址和可用标记。只有标记为 `true` 的普通文件会被读取。
- `html/` 放 UTF-8 页面正文。文件名不能含路径分隔符。具体用例见[回放测试](../test/offline_replay_test.dart)。

```sh
dart tool/replay_samples.dart build/snapshots
dart tool/review_samples.dart build/snapshots 1
dart tool/export_subscriptions.dart build/snapshots > build/subscriptions.json
```

回放工具检查从栏目到图集的两层路径，默认最多读取 6 页栏目、每篇 12 页正文。它仅使用已有快照，不补发缺失请求。审阅工具逐条模拟人工点选，编号从 1 开始。导出工具只接受有一条读法覆盖全部给定样例的栏目。导出文件包含完整地址和规则，请勿提交或贴入 Issue。

## 更新图标

更改 `lib/brand.dart` 中的 `FlowMark` 后，运行 `./flutterw test tool/render_launcher.dart` 重新绘制 Android 和 Windows 图标。macOS 上还会生成 Apple 平台图标，并通过 Swift 去掉 iOS 图标的透明通道。检查不同像素密度下的留白与裁剪，然后再提交。
