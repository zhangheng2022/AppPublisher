# AppPublisher

AppPublisher 是面向 Windows 和 macOS 的 Flutter 桌面项目，目标是帮助开发者将同一版本上传到多个应用商店。

## 本地开发

使用 Flutter 3.50.4（Dart 3.14.4）和 Forui 0.28.1。Windows 需要 Visual Studio 的“使用 C++ 的桌面开发”工作负载，macOS 需要 Xcode。

```sh
flutter pub get
flutter analyze
flutter test
```

在 Windows 上运行 `flutter run -d windows`，在 macOS 上运行 `flutter run -d macos`。

## 计划中的使用流程

1. 为应用配置各商店的开发者账号和应用标识。
2. 拖入已签名的 IPA、APK、AAB 或鸿蒙 APP 文件，核对包名和版本号。
3. 确认每个商店对应的安装包，填写更新说明。
4. 查看各渠道将执行的操作，确认后批量上传，按渠道查看进度并重试失败任务。

项目只处理已有安装包，不编译源码、不自动打包、不重新签名。对于上传时会同时触发提审的渠道，计划在执行前单独提示。

## 当前进度

已初始化桌面工程和 Forui 中文首页。首页可展开查看 IPA、APK、AAB 和鸿蒙 APP 的准备要求，主题跟随系统。安装包导入、账号配置和商店上传尚未实现。

见[多商店发布接口调研与验证计划](docs/store-research.md)，了解各渠道的账号要求、上传与提审边界、失败恢复和首版建议。

请勿在仓库或 Issue 中提交真实安装包、开发者密钥、访问令牌或包含凭证的日志。
