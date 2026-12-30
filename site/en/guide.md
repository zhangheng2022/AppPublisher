---
title: Quick start for Android and iOS app updates
description: Try AppPublisher offline, check signed APK and IPA files, and learn when a store update will trigger a real submission. The app UI is in Simplified Chinese.
---

# Quick start

AppPublisher helps developers update existing listings across the App Store, Huawei Android, Honor, Xiaomi, OPPO, vivo and Tencent MyApp. The desktop interface and detailed store guides are in Simplified Chinese.

::: warning Use a separate OS account to try the beta
Leave store access disabled. AppPublisher makes real requests once authorized. Only some read-only Apple queries have been tested with live accounts. Live testing for the six Android stores is still pending.
:::

## Try the Windows app offline

1. [Download the Windows x64 build](./download.html). Verify the file and signing certificate against the release notes before running the installer.
2. Open **应用管理** (Apps) and **使用帮助** (Help). Stop when prompted to authorize store access. Disabling app updates alone does not stop store requests.
3. Closing the window hides it. Choose **退出** (Quit) from the tray before upgrading or backing up the entire local library at `%LOCALAPPDATA%\AppPublisher\packages`. See [backup and recovery (中文)](../backup.html).

## Check your build {#packages}

For an authorized release, match the Android package name or iOS bundle ID to the existing listing. Check the signed APK or IPA, version, build number and signature. AppPublisher does not build or re-sign files. First-time listings, AAB and HarmonyOS APP files are outside its scope.

## Review each store {#submit}

Choose the target accounts, review release notes and check each store’s preflight results. Uploading to Xiaomi also submits the update for review. Remove Xiaomi from the batch if you only intend to stage a build. Scheduling a store release does not delay the upload.

## Follow the review {#review}

Open **发布记录** (Release history) to check each target. If a result is uncertain, query the existing submission before retrying. A manual status entry cannot authorize a release. Apple manual release requires a separate confirmation.

[Store accounts (中文)](../accounts.html) · [Preflight (中文)](../publish.html) · [Review status (中文)](../review.html)

## Website analytics {#analytics}

The website uses Umami Cloud to measure page views, referring sites and download clicks. Download events distinguish the language, release version and file type. The tracker uses no cookies, excludes URL queries and fragments, and respects Do Not Track. This tracking applies only to the website.
