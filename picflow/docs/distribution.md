# 图流的跨平台发布

应用的订阅模型、静态解析、阅读界面和本地存储使用 Dart。网页点选、动态读取、文件选择、分享入口和安装更新依赖平台能力。新平台要分别验收这些入口，不能仅凭编译成功标记为支持。

## 分发渠道

| 渠道 | 构建与更新 | 发布前检查 |
| --- | --- | --- |
| GitHub Releases | 签名 APK，直装版可从应用内检查更新 | 保留应用标识与发布证书，递增构建号。下载后核对 SHA-256。用上一版走完授权、安装与重启流程。 |
| Google Play | 不传直装服务参数，生成 AAB，由商店更新 | 升级 Flutter 和 Android 工具链，按 [目标 API 要求](https://developer.android.com/google/play/requirements/target-sdk) 检查 targetSdk。核验最终合并清单不含 [安装其他应用权限](https://support.google.com/googleplay/android-developer/answer/12085295)。在 [16 KB 页面设备](https://developer.android.com/guide/practices/page-sizes) 上测试原生库、播放器和启动。 |
| TestFlight 与 App Store | Xcode 归档，使用 Apple 签名和商店更新 | 注册唯一 Bundle ID，选定签名团队，核对 [上传工具链要求](https://developer.apple.com/news/upcoming-requirements/)。先用 [TestFlight](https://developer.apple.com/testflight/) 做真机测试。 |
| 中国大陆应用市场 | 逐市场准备签名包和审核材料 | 根据实际经营与服务范围核实[工信部 APP 备案规定](https://www.miit.gov.cn/zwgk/zcwj/wjfb/tz/art/2023/art_920db564162e4312916a01bed6540ad8.html)，准备主体信息、支持联系方式、隐私政策和内容授权。 |

Google Play 新建个人账号还应检查[封闭测试要求](https://support.google.com/googleplay/android-developer/answer/14151465)。直装与商店若使用相同包名，发布前先确认签名兼容性和渠道切换策略。

## iOS 开发

在已配置兼容 Xcode、模拟器和 CocoaPods 的 Mac 上，从 `picflow/` 运行以下命令。

```sh
./flutterw pub get --enforce-lockfile
(cd ios && pod install --deployment)
./flutterw build ios --simulator --debug --no-pub
```

使用 Xcode 时打开 `ios/Runner.xcworkspace`。当前 iOS 版本属于开发预览。网页内点选与动态读取仍需 WKWebView 实现，还要补齐系统分享和文件导入。真机测试需覆盖首次启动、静态订阅、图片滚动、视频播放、离线重启、删除与数据清理。

## 审核材料

准备可授权访问的示例、操作指引、截图、支持页面及隐私声明。分别核实每个构建实际请求的权限和数据收集行为。按 [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 的 5.2.2 和 5.2.3 条款审查第三方内容使用权、播放授权及媒体保存行为。
