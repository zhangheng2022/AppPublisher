<div align="center">
  <img src="site/public/logo.png" width="76" alt="">
  <h1>AppPublisher</h1>
  <p><strong>Open-source release management for Android and iOS app updates</strong></p>

[![Windows CI](https://github.com/zhangheng2022/AppPublisher/actions/workflows/ci.yml/badge.svg)](https://github.com/zhangheng2022/AppPublisher/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-GPL--3.0--only-262626)](LICENSE)

[Website](https://zhangheng2022.github.io/AppPublisher/en/) · [Quick start](https://zhangheng2022.github.io/AppPublisher/en/guide.html) · [Windows x64 downloads](https://zhangheng2022.github.io/AppPublisher/en/download.html) · [中文](README.md)
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/assets/publish-dark.png">
  <img src="site/assets/publish.png" alt="Editing release notes and a store-specific submission for a sample Android app">
</picture>

## Get started

The desktop UI and [detailed user guide](https://zhangheng2022.github.io/AppPublisher/guide.html) are in Simplified Chinese. Choose `AppPublisher-Setup.exe` on the [release page](https://github.com/zhangheng2022/AppPublisher/releases). Check its SHA-256 digest and self-signed certificate fingerprint. macOS currently requires a [source build](CONTRIBUTING.md) with Flutter 3.50.4 and Xcode.

**For offline beta evaluation, use a separate OS account and do not authorize store access.** Submissions are real. Before upgrading, quit the app from the tray and back up the entire local library, including credentials. See [backup and recovery (中文)](https://zhangheng2022.github.io/AppPublisher/backup.html). Windows stores it under `%LOCALAPPDATA%\AppPublisher\packages`. Beta 16 requires download confirmation. The main branch includes newer automatic update behavior.

## What it does

- Import signed APK or IPA files for existing store listings. Check app identifiers, versions and signing information.
- Share release notes across stores, override individual packages and review preflight results before confirming uploads. Uploading to Xiaomi also submits for review.
- Track batches and reviews. Query uncertain submissions before retrying. Bring rejection details back to the draft.

Read the store guides in Chinese for [App Store](https://zhangheng2022.github.io/AppPublisher/channels/apple.html), [Huawei Android](https://zhangheng2022.github.io/AppPublisher/channels/huawei.html), [Honor](https://zhangheng2022.github.io/AppPublisher/channels/honor.html), [Xiaomi](https://zhangheng2022.github.io/AppPublisher/channels/xiaomi.html), [OPPO](https://zhangheng2022.github.io/AppPublisher/channels/oppo.html), [vivo](https://zhangheng2022.github.io/AppPublisher/channels/vivo.html) and [Tencent MyApp](https://zhangheng2022.github.io/AppPublisher/channels/tencent.html).

 Only a subset of Apple's read operations has been verified with live accounts. The six Android adapters still need live verification. See [validation status](docs/channel-acceptance.md).

First-time listings, AAB, HarmonyOS APP and scheduled uploads are outside the current scope. Store-side release scheduling depends on channel permissions. AppPublisher does not build or re-sign your apps.

## Participate

[Changelog](https://zhangheng2022.github.io/AppPublisher/changes.html) · [Architecture](docs/architecture.md) · [Contributing](CONTRIBUTING.md) · [Report a bug](https://github.com/zhangheng2022/AppPublisher/issues/new/choose)

Use the [security policy](SECURITY.md) for private reports. Never attach real packages, credentials, backups or sensitive logs.

Original project code is licensed under [GPL-3.0-only](LICENSE). [Third-party notices](LICENSES.md) apply separately.
