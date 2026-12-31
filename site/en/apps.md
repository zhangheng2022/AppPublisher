---
title: Manage apps and import signed APKs and IPAs
description: Register an existing listing, import a signed build from disk or HTTPS, check signatures and manage local copies without losing originals.
---

# Apps and packages

![Importing a package for a sample app](../assets/import.png)

## Register an app and import a build

1. In **应用管理 → 创建应用** (Apps → Create app), enter the app name and Android package name or iOS bundle ID. Add both platforms now or add the other later. Choose **创建并选择渠道** (Create and choose stores).
2. [Verify the store accounts](./accounts.html). Once all match, drop or select the signed APK or IPA for the platform. Import copies the file locally and calculates SHA-256 without uploading it to a store. Retry failed imports individually.
3. Check versions, signatures and copies in app details. Investigate any change of signing identity. Identical files share a copy. Reimporting verifies the signature again and restores a cleared copy. Older unassigned imports can be matched from the home page.
4. In **管理缓存** (Manage cache), select and preview copies before clearing them. Originals and history remain. Cleanup is manual by default. Optional automatic rules apply across apps by last use or versions kept per platform and full identifier. Pending and in-use copies are protected.

Windows uses `%LOCALAPPDATA%\AppPublisher\packages`. On macOS, use Application Support in the sandbox. Treat the files and SQLite index as sensitive.

Builds with the bundled APK verifier check signatures offline at import and preflight. Keep the `apk-verifier` folder intact. No extra Java or Android SDK is required. Unsigned APKs and failed verifications are blocked. IPA verification uses codesign on macOS.

## Import from a link

1. Choose **从链接导入** (Import from link). Use a trusted direct HTTPS file URL up to 6 GiB, on port 443, without embedded credentials, URL fragments or redirects.
2. Enter **预期 SHA-256** (Expected SHA-256) as 64 hexadecimal characters if provided. Select **下载并校验** (Download and verify), then check the identifier, version and signature.
3. Get a fresh link if it expired. If the digest differs, stop and check the version and digest with the publisher. You can also import a local download. Keep URLs containing tokens out of support messages.

## Link or remove records

- For a matching name or cross-platform identifier, **关联已有应用** adds a platform to an existing app. **仍然单独创建** keeps separate entries. An identifier cannot be registered twice on one platform. Previously merged apps keep their history.
- **删除应用** hides the app and its release history with no restore option. Confirming releases its identifiers, removes channel bindings, permanently deletes drafts and clears cached builds. Accounts, original files and store listings remain. Locked copies are retried on the next launch.
- Importing the same file again starts a new app. Set up its channels again. History retained by older versions after deleting an app stays visible until you [remove it manually](review.html#delete-release-records).
- **移除平台** removes one platform. Keep at least one identifier. Other platforms keep their packages, drafts and bindings.
- **删除安装包** removes a package record, including an unassigned import. The original stays. Drafts, unfinished releases and reviews protect their packages.
- **删除草稿** is available in app details and store selection without store verification. For just a custom icon, expand the store under **准备发布** and use **移除图标**.
- **移除待恢复绑定** removes a pending binding in account details or store settings without changing existing accounts or bindings.

Deletion is permanent. [Back up](./backup.html) and resolve outstanding uploads, reviews and releases first.
