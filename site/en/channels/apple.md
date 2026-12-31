---
title: App Store Connect builds and manual release
description: Verify Apple keys, inspect an editable draft, decide whether to reuse a build and confirm manual release after approval.
---

# App Store

::: warning Verification status
Only some read-only queries for apps, versions, reviews and drafts have been tested with live accounts. Upload, submission and manual release await live testing. Keep store access off during beta evaluation.
:::

## Check the key and app

Enter the Key ID and corresponding .p8 private key under [Store accounts](../accounts.html). Team keys require an Issuer ID. Individual keys do not. Match the existing bundle ID, IPA version and build number.

## Check drafts and builds

Before taking over an editable draft, check its owner, version, compliance details and review items in App Store Connect. If a valid build with the same number is attached, preflight shows its build ID. Verify its origin separately as the remote file digest cannot be compared. Only explicit reuse skips IPA upload.

Enter the description in the primary language. Limit localized notes to enabled languages. Check which items will go to review before submitting.

Resolve any outstanding submission in App Store Connect before trying again. If processing takes more than 24 hours after delivery, AppPublisher checks hourly. Check the original build and avoid uploading it again. If the matching build fails, polling stops. Check the cause, cancel the target and run preflight again with the corrected build.

## Before submitting

AppPublisher checks for 1–4000 characters in the release notes. Check the build ID before taking over a draft. When every target reuses a build, the final button reads **确认使用已有构建提审**. [Check preflight actions](../publish.html#confirm-preflight)

## Release after approval

For manual release, open one approved target and choose **立即上架**. Check the account, app, version and build again before **确认真实上架**. For scheduled release, check the earliest date in Beijing time. No manual release is needed.

If the receipt is lost, query progress only. Check download availability and eligible territories before treating an approved version as live. [Track the review](../review.html)
