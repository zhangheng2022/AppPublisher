---
title: Windows x64 安装包、ZIP 与源码下载
description: 下载 AppPublisher Windows x64 安装包、免安装 ZIP 和对应版本源码。核对公开版本、文件大小、SHA-256 与自签名证书。
sidebar: false
aside: false
editLink: false
prev: false
next: false
---

<script setup>
import Downloads from './.vitepress/theme/Downloads.vue'
import { data } from './releases.data'
const { tag, date, beta } = data.current
const repo = 'https://github.com/zhangheng2022/AppPublisher'
</script>

# 下载 AppPublisher

Windows x64 · {{ beta ? '公开测试版' : '正式版' }} · <a :href="repo + '/releases/tag/' + tag">{{ tag }}</a> · {{ date }}

::: warning 安装前请先核对
Beta 体验请用独立系统用户，勿授权商店。升级前从托盘退出并[备份完整本地库](./backup.html)。如果 Windows 提示未知发布者，请先核对自签名证书和文件摘要。
:::

<Downloads />

## 核对下载文件

在下载目录打开 PowerShell，执行下方命令。将文件摘要和证书指纹与<a :href="repo + '/releases/tag/' + tag">对应版本的发布记录</a>逐一核对。不一致时请勿运行。

```powershell
Get-FileHash .\AppPublisher-Setup.exe -Algorithm SHA256
(Get-AuthenticodeSignature .\AppPublisher-Setup.exe).SignerCertificate.GetCertHashString('SHA256')
```

使用 ZIP 时，执行 `Get-FileHash .\*.zip -Algorithm SHA256`，按文件名核对摘要。

## 源码与其他版本

<a data-umami-event="download" data-umami-event-language="zh-CN" :data-umami-event-version="tag" data-umami-event-file="source" :href="repo + '/archive/refs/tags/' + tag + '.zip'">下载 {{ tag }} 对应源码</a> · [查看历史版本](./changes.html)

macOS 暂无公开安装包，可参照[开发指南](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md)使用 Flutter 和 Xcode 构建。历史版本的许可与构建说明以对应标签为准。
