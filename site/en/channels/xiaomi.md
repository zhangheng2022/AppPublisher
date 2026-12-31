---
title: Xiaomi uploads, artwork and review checks
description: Understand immediate review submission, verify icon and screenshot requirements, and check rejected builds against the live version.
---

# Xiaomi

::: warning Upload submits for review
There is no staging-only upload. Explicitly choose review or remove Xiaomi from the batch.
:::

This integration has not yet been tested with a live account. [See verification details](../faq.html#store-verification)

## Account and listing

[Configure](../accounts.html) the developer email, platform public key file and API private key. Check package name, build number, summary, description and release notes. A blank privacy URL is omitted without reusing earlier values. Xiaomi lists this field as required and may reject the update. If rejected for this field, check the original request, supply a valid HTTPS URL and repeat preflight.

Check the device scope at preflight. If the store omits it, verify the setting in the portal and choose phone, tablet or both.

## Artwork

Check the 512 × 512 PNG icon preview. The app can extract a static square bitmap from the APK. Choose one manually for XML-only or unreadable artwork. When replacing screenshots, select 3–5 PNGs in display order, all 1080 × 1920 or all 1920 × 1080. Standard screenshots update phone listings only. For tablets only, remove standard screenshots from the draft. Manage tablet screenshots in the Xiaomi console.

## The live version is older

Check the submitted version and build in the Xiaomi portal. A returned version number alone cannot establish that the new build is live. Use [人工核实](../review.html#record-a-portal-check) to record the observed state. This cannot trigger release.

## Before submitting

AppPublisher checks for 1–500 characters in the release notes. An icon is required. If extracted from the APK, check the preview before agreeing to replace the store icon. [Check preflight actions](../publish.html#confirm-preflight)

## Can I reuse a rejected build number?

If 493 is live and 494 was rejected, preflight can match the rejection and allow a fixed 494 after verifying the live version. The [Xiaomi update guide](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1248) describes same-version replacement when the APK hash changes. Metadata-only edits still upload the original file and may return [error -92](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1134). Check the portal before changing the build.
