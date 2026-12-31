# 第三方组件与许可

图流自行编写的代码按根目录的 [MIT 许可证](LICENSE) 提供。第三方组件及构建工具保留各自的许可和署名。

| 组件 | 用途与许可位置 |
| --- | --- |
| Flutter SDK 与工程模板 | 应用框架和平台工程，见 [Flutter 许可](LICENSES/Flutter.txt)。 |
| Gradle Wrapper 8.1.1 | 仓库附带启动脚本和 Wrapper JAR。见 [Apache 2.0](LICENSES/Apache-2.0.txt)、[Gradle 声明](LICENSES/Gradle-NOTICE.txt)和[发行校验值](https://gradle.org/release-checksums/)。 |
| Dart 与 Flutter 包 | 解析、存储、应用信息和媒体播放依赖列在 [pubspec.yaml](picflow/pubspec.yaml)，具体版本见 [pubspec.lock](picflow/pubspec.lock)。 |
| Android 原生播放 | [ExoPlayer](https://github.com/google/ExoPlayer) 的核心、界面、HLS 和 DASH 模块在 [Gradle 配置](picflow/android/app/build.gradle)中声明。 |

发布应用二进制包时请检查发行构建实际包含的插件、字体、媒体组件和传递依赖，并随包提供相应许可。仓库文档中的演示页面和配图使用本地模拟数据。
