---
title: Tencent MyApp accounts and APK architecture
description: Configure a separate account per app ID and match architecture, builds and review feedback to the intended update.
---

# Tencent MyApp

For APK updates to existing listings. [Store account setup](../accounts.html)

This integration has not yet been tested with a live account. [See verification details](../faq.html#store-verification)

## Configure each app separately

Use the primary account's `user_id`, this app's `app_id` and `access_secret`. Add a separate entry for each app ID under the same primary account. Verify app ID, package name and live version.

## Check content and architecture

Check the one-line summary, app summary and release notes. Inspect the actual architectures, especially packages containing only 64-bit native libraries. For two APKs, check both versions and build numbers.

When editing listing details, use 5–15 characters for the one-line summary and 60–500 for the introduction. Avoid emoji in both fields and in release notes.

## Before submitting

AppPublisher checks for 1–500 characters in the release notes. If prompted to remove emoji, select **单独编辑** and replace them with words. Other targets can keep the shared notes. [Check preflight actions](../publish.html#confirm-preflight)

## Attribute feedback

If a rejection lacks a build number, resolve the original request in the portal and refresh its status. A manual record cannot lift a store restriction. Once the store allows updates, run preflight again with a higher build number.

Match comments to app ID, package name and submitted version before carrying feedback into a draft. If the two build numbers differ, a single version code cannot confirm both. Check the portal and [record your findings](../review.html#record-a-portal-check).
