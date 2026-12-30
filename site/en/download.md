---
title: Download the Windows x64 installer, ZIP and source
description: Get the published AppPublisher Windows x64 build, compare SHA-256 hashes, check the signing certificate and download the source for the same release.
aside: false
---

<script setup>
import Downloads from '../.vitepress/theme/Downloads.vue'
import { data } from '../releases.data'
const { tag, date, beta } = data.current
const repo = 'https://github.com/zhangheng2022/AppPublisher'
</script>

# Download AppPublisher

Windows x64 · {{ beta ? 'Public beta' : 'Stable' }} · <a :href="repo + '/releases/tag/' + tag">{{ tag }}</a> · {{ date }}

::: warning Before you install
The app UI is in Simplified Chinese. Test the beta offline with a separate OS account and do not authorize store access. Quit from the system tray and [back up the entire library](./guide.html#try-the-windows-app-offline) before upgrading.
:::

<Downloads english />

## Verify the files

The project uses a self-signed certificate. Windows may display an unknown publisher warning. In your download directory, run these PowerShell commands and compare the hash and certificate fingerprint with the <a :href="repo + '/releases/tag/' + tag">release notes</a>. Stop if they do not match.

```powershell
Get-FileHash .\AppPublisher-Setup.exe -Algorithm SHA256
(Get-AuthenticodeSignature .\AppPublisher-Setup.exe).SignerCertificate.GetCertHashString('SHA256')
```

For the ZIP, run `Get-FileHash .\*.zip -Algorithm SHA256` and compare the hash for the matching filename.

## Source and other versions

<a data-umami-event="download" data-umami-event-language="en" :data-umami-event-version="tag" data-umami-event-file="source" :href="repo + '/archive/refs/tags/' + tag + '.zip'">Source for {{ tag }}</a> · [All releases](https://github.com/zhangheng2022/AppPublisher/releases) · [Quick start](./guide.html)

There is no public macOS installer. See the [source build instructions (中文)](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md) for Flutter and Xcode. For older versions, refer to the license and instructions at the corresponding tag.
