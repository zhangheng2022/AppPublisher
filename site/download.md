---
sidebar: false
aside: false
editLink: false
prev: false
next: false
---

<script setup>
import { data } from './releases.data'
const { tag, date, files, beta } = data.current
const repo = 'https://github.com/zhangheng2022/AppPublisher'
</script>

# 下载 AppPublisher

Windows x64 · {{ beta ? '公开测试版' : '正式版' }} · <a :href="repo + '/releases/tag/' + tag">{{ tag }}</a> · {{ date }}

::: warning 安装前请先核对
Beta 体验请用独立系统用户，勿授权商店。升级前从托盘退出并[备份完整本地库](./backup.html)。如果 Windows 提示未知发布者，请先核对自签名证书和文件摘要。
:::

<div class="downloads">
  <section v-for="(file, i) in files" :key="file.name">
    <a class="action" :class="{ primary: i === 0 }" :href="file.url">{{ i === 0 ? '下载安装包' : '下载 ZIP' }}</a>
    <p>{{ i === 0 ? '支持应用内更新' : '完整解压后运行 app_publisher.exe，手动更新' }}</p>
    <small>{{ file.name }} · <span style="white-space: nowrap">{{ file.size }} MiB</span></small>
    <small v-if="file.sha256">SHA-256 <code>{{ file.sha256 }}</code></small>
  </section>
</div>

## 核对下载文件

在下载目录打开 PowerShell，执行下方命令。将文件摘要和证书指纹与<a :href="repo + '/releases/tag/' + tag">对应版本的发布记录</a>逐一核对。不一致时请勿运行。

```powershell
Get-FileHash .\AppPublisher-Setup.exe -Algorithm SHA256
(Get-AuthenticodeSignature .\AppPublisher-Setup.exe).SignerCertificate.GetCertHashString('SHA256')
```

使用 ZIP 时，执行 `Get-FileHash .\*.zip -Algorithm SHA256`，按文件名核对摘要。

## 源码与其他版本

<a :href="repo + '/archive/refs/tags/' + tag + '.zip'">下载 {{ tag }} 对应源码</a> · [查看历史版本](./changes.html)

macOS 暂无公开安装包，可参照[开发指南](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md)使用 Flutter 和 Xcode 构建。历史版本的许可与构建说明以对应标签为准。
