---
title: 多商店应用更新快速开始
description: 从 Windows 安装到首次离线体验，了解 AppPublisher 如何管理已签名 APK 和 IPA，以及授权、上传和提审会影响哪些商店操作。
---

# 快速开始

AppPublisher 是面向 Android 和 iOS 开发者的开源多渠道发布工具，用于更新已上架的应用。它接收已签名的 APK 和 IPA，不编译或重新签名。首次上架、定时发起上传、AAB 和鸿蒙 APP 暂不支持。

::: warning Beta 体验请使用独立系统用户，不要授权商店
应用只提供真实发布流程。关闭自动更新并不会停用商店请求。
:::

## 初次体验

1. 从[下载中心](download.html)获取 Windows x64 安装包，核对版本和摘要。macOS 用户请查看[源码构建说明](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md)。
2. 打开「应用管理」查看界面和「使用帮助」。用临时示例了解包标识和版本要求，在要求确认授权时停止。
3. 点击窗口关闭按钮会收进托盘。备份或升级前，请在托盘菜单选择「退出」，详见[安装与更新](install.html)。

## 在受控环境中准备真实更新

先了解[账号与授权](accounts.html)，再为已有应用[导入安装包](apps.html)。为每个渠道选定更新说明和动作，完成[预检](publish.html)后逐项复核。上传和提审都会影响真实商店，尤其要留意小米上传即提审。

提交后查看[审核与上架](review.html)。如果接口没有返回确定结果，先在后台核对，勿直接重发。
