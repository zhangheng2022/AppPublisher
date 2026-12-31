---
title: Frequently asked questions about AppPublisher
description: Troubleshoot account access, disabled confirmations, uncertain submissions, Windows updates, signatures and migration.
---

# Frequently asked questions

## Getting started

### Which apps can I update?

Use a signed APK or IPA for an existing Android or iOS listing. AppPublisher does not build, re-sign, create first listings or accept AAB or HarmonyOS APP files. [Start here](./guide.html).

### Which store operations have been tested with live accounts? {#store-verification}

- **App Store** — Tests with live accounts cover some queries for apps, versions, reviews and drafts. Uploads, review submissions and manual releases remain untested with live accounts.
- **Huawei Android, Honor, Xiaomi, OPPO, vivo and Tencent MyApp** — AppPublisher supports these stores, but none has been tested with a live account yet.

[View the verification record](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/channel-acceptance.md)

## Accounts and submissions

### Why can't I verify a listing?

Check account permissions, team, exact package name or bundle ID, and MyApp's app_id. Verify again after changing credentials. Deselect a failing store if necessary, keeping at least one target. [Account requirements](./accounts.html)

### Can I submit for review later?

Check each target. [Xiaomi](./channels/xiaomi.html) submits on upload, so remove it for a staging-only batch. For staged files use **继续提审** in task details and confirm separately.

### Why is confirmation missing or disabled?

Choose **返回修复** if a target failed. Fix or remove it and repeat preflight. Once all pass, check whether signatures, artwork, an Apple draft or version differences need acknowledgment. Confirm only after verifying them. [Confirmation effects](./publish.html#confirm-preflight)

### Why did a store ignore shared changes?

Expand the store and check its package, release action and notes. To undo an override, use **恢复跟随共用包**, **恢复跟随统一方式** or **改用通用说明** respectively. Check the updated target in preflight.

### Can I retry after a timeout?

Use **查询提交结果** on the original task and check the portal. Only use **重试此目标** for a definite failure when offered. Reuploading expired files resumes the original action and may submit for review. [Recovery steps](./publish.html#check-a-submission)

### Can I fix a rejection without losing other edits?

Choose **带回草稿** on the affected target. Compare any existing entry for the same store. Shared notes and other targets remain. Repeat preflight after the fix and follow the new batch once accepted. [Resubmissions](./review.html#resubmit-after-rejection)

### The old version is still live. Should I resend?

No. Check the original request in **发布记录** and compare the identifier, version and build numbers with the portal. A manual record cannot authorize release. [Review and release](./review.html)

## Installation and updates

### Windows shows an unknown publisher. What should I do?

The beta uses a self-signed certificate. Compare the source, file SHA-256 and certificate fingerprint with [Downloads](./download.html) and the matching release. Stop if uncertain. Adding a certificate to the trust store is unnecessary.

### Where is the macOS installer?

Public installers target Windows x64. For macOS, [build from source](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md) with Flutter and Xcode. Android and iOS describe the apps you update.

### Why are automatic updates unavailable?

Use the Windows installer. ZIP and development builds lack automatic checks. Check **应用更新**. Beta 16 asks before downloading. Beta 18 downloads automatically when enabled. If verification fails, stop and check again. For write errors, check permissions and free space. [Update behavior](./install.html)

## Packages and data

### Why did a link import fail?

Check connectivity, expiry and the 6 GiB limit. Use direct HTTPS without redirects. For a digest mismatch, verify the file with the publisher before trying again. [Link import](./apps.html#import-from-a-link)

### Why is a detected signature still unverified?

Older imports may only have detected a signature structure. Run APK preflight with the bundled verifier or reimport to update the record. Reinstall the complete app if the tool fails. Development builds without it try system apksigner and Java. IPA verification requires codesign on macOS. Signature verification does not imply store approval.

### How do I move my data?

[Account backups](./accounts.html#transfer-accounts) transfer credentials and bindings only. [Back up the library](./backup.html) for packages, drafts and history. Retain the original system user or Keychain. Avoid mixing snapshots.

### Why can't I publish after importing accounts?

Importing credentials leaves existing bindings intact and grants no store access. Register the matching identifier, review pending bindings in **渠道配置**, restore them and verify again. If you only transferred accounts, drafts and packages remain on the original computer. [Backup options](./backup.html)

## Where can I report another problem?

[File an issue](https://github.com/zhangheng2022/AppPublisher/issues/new/choose) with sanitized reproduction steps. For credentials or vulnerabilities, follow the [private reporting policy](https://github.com/zhangheng2022/AppPublisher/blob/main/SECURITY.md).

## Website analytics {#analytics}

The website uses Umami Cloud for page views, referring sites and download clicks by language, public version and file type. Tracking uses no cookies, excludes URL queries and fragments, and respects Do Not Track. The desktop app has no such tracking.
