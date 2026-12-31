---
title: Back up and restore the local library
description: Save packages, credentials, drafts and the SQLite database before upgrading. Restore a matching snapshot and check pending requests.
---

# Backup and recovery

## Back up the whole library

1. Wait for active work to finish and confirm drafts are saved. Select **退出** (Quit) in the tray or menu bar. Closing the window allows background writes.
2. On Windows, open `%LOCALAPPDATA%\AppPublisher` in File Explorer and copy the entire `packages` folder. On macOS, locate the library in the sandbox's Application Support folder.
3. Check the SQLite files, package copies and Windows credential directory where applicable. Keep the originals and a dated backup with restricted access. Retain the original Windows user or macOS Keychain.

## Move to another computer

For credentials and bindings, [export an encrypted account backup](./accounts.html#transfer-accounts). Import it and verify access again. The file excludes packages, drafts, release history and authorization.

To preserve work, also keep a complete library backup. Copying a folder alone may leave credentials unreadable under another user. Keep the original machine and user until you have checked credentials, drafts and packages.

## Upgrade an older library

The v12 database migration keeps history from earlier app merges and deletions visible. After upgrading, deleting an app also hides its history with no restore option in the app. Existing draft packages and actions keep independent settings. You can switch each back to shared defaults. Refresh previously accepted live submissions manually after upgrading.

::: warning Databases older than v9
Migration permanently removes old simulation accounts, bindings, drafts, batches, reviews and copies used exclusively by them. A copy may be the last available file. Verify the backup first. Imported records, real data and shared copies remain.
:::

## Roll back

Quit the newer app completely and save its entire library separately. Restore the complete pre-upgrade snapshot with the matching old app version. Avoid mixing database and package files from different versions.

Restoring local data cannot undo a store request. Check the portal for recent uploads, submissions and releases first. [Check uncertain submissions](./publish.html#check-a-submission) and [review progress](./review.html).
