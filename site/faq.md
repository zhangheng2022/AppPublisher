---
title: 应用发布、安装与签名常见问题
description: 了解多商店更新的适用范围、Windows 安装提示、签名验证、商店显示旧版本时的处理方法和跨设备迁移。
---

# 常见问题

## 哪些应用适合用 AppPublisher？

已有商店上架记录、需要把同一版本更新到多个渠道的 Android 和 iOS 应用可以使用 AppPublisher。请准备已签名的 APK 或 IPA。工具不负责编译、重签、首次上架或上传 AAB。

## 支持哪些商店，哪些操作经过了真实账号验证？

已适配 App Store、华为 Android、荣耀、小米、OPPO、vivo 和应用宝。Apple 仅完成部分只读查询的实号验证，六个安卓渠道尚未实号联调。Beta 体验请用独立系统用户，不要授权商店。参见[渠道验收记录](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/channel-acceptance.md)。

## 可以先上传，稍后再提审吗？

请逐个渠道确认发布方式。[小米](./channels/xiaomi.html)推送更新会直接提审。若只想暂存，请从本次发布中移除小米。支持仅上传的渠道可在任务详情中单独确认继续提审。

## Windows 提示未知发布者怎么办？

Beta 使用自签名证书。请在[下载中心](download.html)和对应 Release 核对来源、文件 SHA-256 和签名证书指纹。信息不符或无法确认来源时停止安装，无需将证书导入系统信任库。

## 为什么没有 macOS 安装包？

当前公开发布的是 Windows x64 版本。macOS 需使用 Flutter 与 Xcode [从源码构建](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md)。iOS 和 Android 指需要发布的应用平台。

## 为什么找不到自动更新？

仅 Windows 安装版支持更新器。ZIP 和开发构建不自动检查。Beta 16 仍需确认下载，详见[版本差异](install.html)。

## 为什么已经检测到签名，仍提示尚未验证？

旧版导入的记录可能只检测到签名结构。使用带有内置验签组件的版本重新预检即可核验 APK，重新导入可更新本地记录。若提示内置工具运行失败，请重新安装完整程序。未附带组件的开发版会尝试调用系统的 apksigner 和 Java。IPA 需在 macOS 上使用 codesign 验证。验签通过不代表商店审核通过。

## 商店显示旧版本，可以重发吗？

不要直接重发。先在发布记录中查询提交结果，核对商店后台的包标识、版本和构建号。人工核实只作记录，不能授权上架。参阅[审核与上架](review.html)。

## 如何迁移到另一台电脑？

[账号备份](accounts.html)只包含账号凭证和绑定，不包含安装包、草稿、发布历史和授权。迁移前[完整备份本地库](./backup.html)，保留原系统用户或钥匙串。不要混用新旧数据库和安装包副本。

## 遇到其他问题怎么办？

请通过[问题反馈](https://github.com/zhangheng2022/AppPublisher/issues/new/choose)提交脱敏的复现步骤。涉及凭证或安全漏洞时请按[安全报告指南](https://github.com/zhangheng2022/AppPublisher/blob/main/SECURITY.md)私下报告。

## 官网记录哪些访问数据？ {#analytics}

官网使用 Umami Cloud 了解页面浏览、来源站点和下载链接点击情况。下载事件按页面语言、公开版本和文件类型区分。统计脚本不使用 Cookie，排除网址查询参数和片段，并尊重浏览器的“请勿跟踪”设置。统计仅用于官网，桌面应用没有接入这项统计。
