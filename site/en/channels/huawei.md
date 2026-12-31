---
title: Huawei Android APK updates and processing delays
description: Match a store-specific APK, check translations and locate the uploaded file on the pending version.
---

# Huawei Android

For APK updates to existing listings. [Store account setup](../accounts.html)

This integration has not yet been tested with a live account. [See verification details](../faq.html#store-verification)

## Match the app and APK

Use the Client ID and Client Secret for the listing. Check package name, store app and live version. For a dedicated APK, expand Huawei under **导入安装包** and check the replacement build and signature. HarmonyOS APP files are unsupported.

## Check languages and submission

Under **商店资料**, review the primary summary and description. Enter one line per additional enabled locale, e.g. `en-US=Fixed a startup issue`. Upload only stores the file in OBS. Confirm **继续提审** separately to link the file, update the listing and submit for review.

## Before submitting

AppPublisher checks for 1–1000 characters in the release notes. Keep primary and additional languages separate. If a locale is rejected, check enabled languages in the portal before editing its line. [Check preflight actions](../publish.html#confirm-preflight)

## If processing takes time

Check that the uploaded file is linked to the pending version. While processing, query the original task instead of uploading again. For code 204144660, check processing, compilation and registration details in the console. For a rejection, match feedback to the original or fixed build before [returning to draft](../review.html#resubmit-after-rejection).
