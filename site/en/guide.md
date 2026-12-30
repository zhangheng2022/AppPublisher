---
title: Quick start for Android and iOS app updates
description: Try AppPublisher offline, prepare a signed APK or IPA and see exactly when a store query, upload or review request goes out.
---

# Quick start

Use AppPublisher to update an **existing store listing**. Bring a signed APK or IPA. The app does not build or re-sign packages, create first listings, schedule uploads or import AAB or HarmonyOS APP files. The desktop interface is in Simplified Chinese. The labels below match it.

::: warning Try the beta without store access
Use a separate OS account. Store requests are real, even with automatic app updates turned off. Only some read-only Apple queries have been tested with live accounts. The six Android integrations still await live testing.
:::

## Try the Windows app offline

1. [Download the Windows x64 build](./download.html) and verify the file digest and signing certificate. On macOS, follow the [source build instructions](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md).
2. Open **应用管理** (Apps) and **使用帮助** (Help). Try a sample identifier in **创建应用** (Create app). Stop before **确认并核验** (Confirm and verify), which contacts the store.
3. Closing the window hides it. Choose **退出** (Quit) from the tray before upgrading or [backing up the library](./backup.html). See [Installation and updates](./install.html).

## Prepare a real update {#packages}

1. Under **应用管理 → 创建应用**, enter the name and Android package name or iOS bundle ID. Select **创建并选择渠道** (Create and choose stores). For a local app, use **发布新版本** (New release) or **继续草稿** (Resume draft).
2. [Choose the accounts](./accounts.html). When ready to authorize store queries, select **确认并核验**. Check the returned listing name and live version. The creation flow advances directly to package import once all targets pass.
3. [Import a signed file or use a direct link](./apps.html). Check the identifier, version, build number and signature. Expand a store to select a different APK.

## Review each store {#submit}

Under **准备发布** (Prepare release), enter release notes and check the action for each store. Remove Xiaomi if you only want to stage files. Xiaomi submits for review on upload. **开始预检** (Run preflight) queries the stores without uploading.

Check [the final confirmation](./publish.html) carefully. Confirming sends real uploads or review requests. Some stores may publish automatically after approval. Scheduling a release does not delay the upload.

## Follow the review {#review}

Open **发布记录** (Release history) and [follow each target](./review.html). If the outcome is unclear, [query the original request](./publish.html#check-a-submission) before considering another attempt. See the [FAQ](./faq.html) for verification errors, blocked confirmations and recovery.

## Website analytics {#analytics}

[Website analytics and download events](./faq.html#analytics) apply only to the website.
