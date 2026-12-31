<div align="center">
  <img src="site/public/logo.png" width="76" alt="">
  <h1>AppPublisher</h1>
  <p><strong>面向 Android 与 iOS 的开源多渠道发布工具</strong></p>
  <p>为已上架的应用准备更新，预检已签名的 APK 和 IPA，按渠道提交并跟踪审核。</p>

[![Windows CI](https://github.com/zhangheng2022/AppPublisher/actions/workflows/ci.yml/badge.svg)](https://github.com/zhangheng2022/AppPublisher/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-GPL--3.0--only-262626)](LICENSE)

[产品官网](https://zhangheng2022.github.io/AppPublisher/) · [下载 Windows x64](https://zhangheng2022.github.io/AppPublisher/download.html) · [快速开始](https://zhangheng2022.github.io/AppPublisher/guide.html) · [English](README.en.md)
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/assets/publish-dark.png">
  <img src="site/assets/publish.png" alt="在松林笔记的发布草稿中设置通用更新说明与华为渠道的发布方式">
</picture>

## 第一次使用

1. 在[下载中心](https://zhangheng2022.github.io/AppPublisher/download.html)选择 Windows x64 安装包，核对[发布页](https://github.com/zhangheng2022/AppPublisher/releases)上的版本、文件摘要和自签名证书指纹。macOS 需[从源码构建](CONTRIBUTING.md#本地开发)。
2. 在「应用管理」中创建应用，[选择渠道账号](https://zhangheng2022.github.io/AppPublisher/accounts.html)并点击「确认并核验」。核验只查询商店。核对应用名称和线上版本后，导入已签名的 APK 或 IPA。
3. 填写更新说明，按渠道[预检并确认发布方式](https://zhangheng2022.github.io/AppPublisher/publish.html)。确认后才会上传，小米上传即提审。在「发布记录」中跟踪[审核与上架](https://zhangheng2022.github.io/AppPublisher/review.html)。

升级前请从托盘退出并[备份完整本地库](https://zhangheng2022.github.io/AppPublisher/backup.html)。

## 能做什么

| 阶段 | 工作台提供的操作 |
| --- | --- |
| 准备版本 | 管理已有应用、签名包和渠道账号。核对包标识、版本及签名 |
| 提交更新 | 共用更新说明，按渠道覆盖资料和安装包。先预检，再确认真实操作 |
| 跟踪结果 | 按批次查看目标状态，结果不明时先查询，驳回后带回草稿 |

查看七个渠道的发布指南。

[App Store](https://zhangheng2022.github.io/AppPublisher/channels/apple.html) · [华为 Android](https://zhangheng2022.github.io/AppPublisher/channels/huawei.html) · [荣耀](https://zhangheng2022.github.io/AppPublisher/channels/honor.html) · [小米](https://zhangheng2022.github.io/AppPublisher/channels/xiaomi.html) · [OPPO](https://zhangheng2022.github.io/AppPublisher/channels/oppo.html) · [vivo](https://zhangheng2022.github.io/AppPublisher/channels/vivo.html) · [应用宝](https://zhangheng2022.github.io/AppPublisher/channels/tencent.html)

[查看各渠道已用真实账号验证的操作](docs/channel-acceptance.md)

仅更新已上架应用，接收已签名的 APK 和 IPA。暂不支持 AAB、鸿蒙 APP、首次上架或定时发起上传。商店预约上架取决于渠道权限。工具不编译或重新签名你的应用。

**源码和安装包可能处于不同版本。** Beta 16 仍需确认下载。主分支的自动更新行为见 [Windows 更新说明](docs/windows-updates.md)。

## 参与项目

- [使用文档](https://zhangheng2022.github.io/AppPublisher/guide.html) · [常见问题](https://zhangheng2022.github.io/AppPublisher/faq.html) · [更新日志](https://zhangheng2022.github.io/AppPublisher/changes.html)
- [贡献指南](CONTRIBUTING.md) · [架构说明](docs/architecture.md) · [渠道调研](docs/store-research.md) · [反馈问题](https://github.com/zhangheng2022/AppPublisher/issues/new/choose)
- [安全报告](SECURITY.md)应私下提交。请勿公开凭证、安装包、备份或敏感日志。

自有代码采用 [GPL-3.0-only](LICENSE)。第三方软件与素材保留各自的许可，详见[许可说明](LICENSES.md)。
