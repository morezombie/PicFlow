# 参与图流开发

每个改动请聚焦一个可观察的行为。先说明用户从哪一层进入、看到了什么，以及期望看到什么。涉及站点差异时，用最小的虚构页面表达结构，优先修复共享引擎。

## 准备环境

从仓库根目录进入 `picflow/`。当前 Android 基线是 Flutter 3.16.0、Dart 3.2、JDK 17、Android SDK 34、Android Gradle Plugin 8.1.2 和 Gradle Wrapper 8.1.1。macOS 启动脚本优先选择 JDK 17，也可用 PICFLOW_JAVA_HOME 为单次构建指定 JDK 路径。请将 Flutter 的 `bin/` 加入 PATH。要单独指定 SDK，可设置 `PICFLOW_FLUTTER_ROOT`，并确保 `dart` 来自相同版本的 SDK。

```sh
cd picflow
./flutterw doctor -v
./flutterw pub get --enforce-lockfile
./flutterw devices
./flutterw run
```

Windows 上可直接使用 `flutter` 代替 `./flutterw`。首次运行要下载 SDK 组件和依赖。依赖已缓存时，`./flutterw pub get --offline --enforce-lockfile` 可离线解析。更新依赖时同时评审 `pubspec.yaml` 和 `pubspec.lock`。

## 项目结构

| 路径 | 职责 |
| --- | --- |
| `lib/main.dart`、`lib/home.dart` | 启动、订阅管理与平台入口 |
| `lib/engine/` | 文档索引、规则学习与执行、阅读路径、调度 |
| `lib/storage/`、`lib/subscriptions.dart` | 订阅快照、阅读记录、域名备份与导入 |
| `lib/gallery.dart`、`lib/reader.dart` | 作品、章节、翻页和媒体阅读 |
| `android/app/src/main/` | Kotlin 平台接口、原网页交互、播放和启动资源 |
| `test/`、`tool/` | 自动测试、离线回放、压力测试、图标工具 |
| `docs/` | 使用截图、架构说明和离线图解 |

## 代码与测试

Dart 用两空格缩进和 `dart format`。文件采用 `lower_snake_case.dart`，类型用 `UpperCamelCase`，字段和方法用 `lowerCamelCase`。注释说明约束、边界和取舍。新增语法应与项目 SDK 兼容。原生 Android 代码使用 Kotlin 和四空格缩进。

测试放在 `test/*_test.dart`，用 `flutter_test` 说明场景和预期行为。修复缺陷时先添加能复现它的用例。解析改动同时检查数量、顺序和第二篇作品上的复用结果。涉及异步读取时覆盖取消与迟到的回复。当前没有代码覆盖率百分比门槛。

```sh
dart format lib test tool
./flutterw analyze --no-pub
./flutterw test --no-pub test/home_flow_test.dart
./flutterw test --no-pub
dart tool/soak.dart 5
```

压力测试会在本机生成模拟请求和相邻页面，无需连接网站。参数依次为轮数和起始种子。失败时用输出中的种子重放。诊断工具见[离线回放说明](picflow/tool/README.md)。

## Android 构建

```sh
./flutterw build apk --debug --no-pub
./flutterw build apk --release --target-platform android-arm64 --no-pub
```

产物位于 `build/app/outputs/flutter-apk/`。本机调试安装用 `app-debug.apk`。未配置签名时，`app-release.apk` 是未签名的构建产物，无法直接安装。

正式签名时，复制 `android/key.properties.example` 为 `android/key.properties`，填写仓库外的密钥库绝对路径、别名和两个密码，再运行发布构建。不要将密钥、配置或产物提交。升级已有应用前先确认包名和签名一致，并保留自己的数据备份。

## 提交前

1. 在仓库根目录运行 `git status --short`，只暂存相关文件。检查 `git diff --cached --check` 和 `git diff --cached`。
2. 用 Python 3.9 或更高版本运行 `python3 tools/check_repository.py`。它检查已暂存的内容和忽略规则。仍需人工检查图片、日志、链接和二进制文件。
3. 提交标题建议用简短的动词短语，如 `Preserve chapter order when loading more pages`。一个提交解决一个问题。
4. 在拉取请求中说明改动和验证结果，关联已有问题，列出未跑的检查及原因。界面改动附脱敏的前后截图。请先阅读[协作规范](CODE_OF_CONDUCT.md)和[安全说明](SECURITY.md)。

直装版构建可添加 `--dart-define=PICFLOW_SERVICE_URL=https://updates.example/picflow`，替换为自己的 HTTPS 地址，不要写入凭据。默认构建未启用此服务，也无需请求安装权限。商店版请省略此参数。正式包名为 `app.picflow.reader`，调试包另加 `.debug`。后续更新必须保留发布签名，并递增 pubspec.yaml 中的构建号。
