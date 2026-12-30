---
title: Store accounts, credentials and authorization
description: Find the account fields for all seven stores, verify an existing listing and transfer encrypted credentials without granting access.
---

# Store accounts and access

Configure credentials only when ready for real verification. Use keys issued by the developer portal. Keep secrets out of aliases, screenshots and issue reports.

## Credentials by store

| Store guide | Account fields |
| --- | --- |
| [App Store](./channels/apple.html) | Key ID and .p8 private key. Team keys also need an Issuer ID |
| [Huawei Android](./channels/huawei.html), [Honor](./channels/honor.html), [OPPO](./channels/oppo.html) | Client ID and Client Secret from each portal |
| [Xiaomi](./channels/xiaomi.html) | Developer email, platform public key file and API private key |
| [vivo](./channels/vivo.html) | access_key and access_secret |
| [Tencent MyApp](./channels/tencent.html) | Primary user_id, app_id and access_secret. Add each app ID separately |

## Verify a listing

1. Add an account under **渠道账号** (Store accounts) or during store selection. Saving credentials and checking the account box do not query a store.
2. Select at least one account for the platform and identifier. **确认并核验** (Confirm and verify) authorizes queries. Check the returned name and version. If a listing is missing, check the team, permissions and exact package name or bundle ID. Change or deselect a failing account and verify again.
3. Once all targets pass, the app saves the configuration. The creation flow goes straight to **导入安装包** (Import packages). From **渠道配置** (Store settings), choose **发布新版本** (New release).
4. A new release rechecks authorized accounts. **继续草稿** (Resume draft) checks only the draft targets. Removing a target for this release keeps the binding. Verifying a replacement account changes the saved binding.

In account details you can edit, disable, revoke access or migrate. Changed credentials or revoked access require fresh authorization and verification.

Windows protects each credential with the current user's DPAPI under `%LOCALAPPDATA%\AppPublisher\packages\credentials`. macOS uses Keychain. SQLite stores aliases, store, environment, identifiers, bindings and credential references in plain text.

## Transfer accounts

1. Select **导出备份** (Export backup). Set and confirm a long, unique password, then choose a new `.apbackup` file. It includes the full credentials of all undeleted accounts, including private keys, and app bindings. Keep the password separately. It cannot be recovered. Fix unreadable credentials before exporting.
2. On the destination, select **导入备份** (Import backup). Open only a trusted file, enter the password and check the preview. Reuse an exact credential match, choosing one if several match. For the same alias with different credentials, rename or skip it. Only **确认导入** writes changes.
3. Existing bindings stay intact. Imported accounts receive no store access. Register the matching identifier, review pending bindings under **渠道配置**, restore them and verify again.

The backup limit is 16 MiB. For packages, drafts, batches and review history, keep a [full library backup](./backup.html).
