---
title: Quick start for Android and iOS app updates
description: Verify an existing store listing, import a signed APK or IPA, run preflight and choose when to upload or submit for review.
---

# Quick start

Use AppPublisher to update an **existing store listing**. Bring a signed APK or IPA. The app does not build or re-sign packages, create first listings, schedule uploads or import AAB or HarmonyOS APP files. The desktop interface is in Simplified Chinese. The labels below match it.

## Before you start

[Download the Windows x64 installer](./download.html) and verify the file digest and signing certificate. On macOS, follow the [source build instructions](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md).

Have your package name or bundle ID, a store account with access to the listing and a signed build ready. If you are upgrading AppPublisher, [quit from the tray](./install.html) and [back up the library](./backup.html) first.

## Verify the listing and import a build {#packages}

1. Under **应用管理 → 创建应用**, enter the name and Android package name or iOS bundle ID. Select **创建并选择渠道** (Create and choose stores). For a local app, use **发布新版本** (New release) or **继续草稿** (Resume draft).
2. [Choose your accounts](./accounts.html) and select **确认并核验** (Confirm and verify). This authorizes store queries for the selected accounts without uploading or submitting for review. Check the listing name and live version. For a new local app, package import opens once all selected stores pass verification.
3. [Import a signed file or use a direct link](./apps.html). Check the identifier, version, build number and signature. Expand a store to select a different APK.

## Review each store {#submit}

Under **准备发布** (Prepare release), enter release notes and check the action for each store. Remove Xiaomi if you only want to stage files. Xiaomi submits for review on upload. **开始预检** (Run preflight) queries the stores without uploading.

Check [the final confirmation](./publish.html) carefully. Confirming sends real uploads or review requests. Some stores may publish automatically after approval. Scheduling a release does not delay the upload.

## Follow the review {#review}

Open **发布记录** (Release history) and [follow each target](./review.html). If the outcome is unclear, [query the original request](./publish.html#check-a-submission) before considering another attempt. See the [FAQ](./faq.html) for verification errors, blocked confirmations and recovery.

## Website analytics {#analytics}

[Website analytics and download events](./faq.html#analytics) apply only to the website.
