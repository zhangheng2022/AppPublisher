---
title: vivo compatibility, dual APKs and sale status
description: Check device compatibility, match two upload receipts and distinguish review approval from availability for sale.
---

# vivo

For APK updates to existing listings. [Store account setup](../accounts.html)

This integration has not yet been tested with a live account. [See verification details](../faq.html#store-verification)

## Check device compatibility

Enter `access_key` and `access_secret`. Match the package name. Under **准备发布**, check supported devices, summary, description and release notes. Confirm that prior device settings still apply to this build.

## Match both APKs

Verify each file, architecture and build number. Match each receipt to its own file. If the receipts are duplicates, stop before submission and inspect the uploads in the portal.

If vivo identifies the app as a game, use the game portal. AppPublisher blocks submission through the standard app update API.

## Before submitting

AppPublisher checks for 5–200 characters in the release notes. **兼容设备** (Compatible devices) is required. Use `1` for phones, `2` for phones and tablets or `3` for tablets. [Check preflight actions](../publish.html#confirm-preflight)

## Check sale status

After approval, check whether the version is available for sale. Pending sale still requires distribution. Check the console for rejection details if the reason contains a link or credentials, or is too long. If the build numbers differ, evidence for one cannot confirm both. [Check both builds](../review.html#record-a-portal-check).
