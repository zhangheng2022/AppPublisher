---
title: Install, update and quit AppPublisher
description: Choose the Windows installer or ZIP, verify the download, understand update checks and exit completely before backing up.
---

# Installation and updates

## Install on Windows

1. Choose **AppPublisher-Setup.exe** from [Downloads](./download.html). For a ZIP release, extract the entire archive before running `app_publisher.exe`.
2. Windows may show an unknown publisher because the beta uses a self-signed certificate. Check the release source, SHA-256 digest, signature and [certificate fingerprint](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/m9-results.md). Stop if they do not match. You do not need to add the certificate to the system trust store.
3. The installer runs for the current user and defaults to `%LOCALAPPDATA%\Programs\AppPublisher`. A desktop shortcut is optional. Uninstalling from Windows Settings keeps the library. Each Windows user manages their own installation.

To switch from ZIP, quit and [back up the entire library](./backup.html) before running the installer. Avoid alternating versions on a migrated database.

## Automatic and manual updates

Check **应用更新** (App updates) in your installed version. ZIP and development builds lack the installer’s automatic updater.

- Beta 16 checks automatically at most once a day and asks before downloading. Installation requires 30 seconds of inactivity.
- With automatic updates enabled, Beta 18 checks every four hours and downloads automatically. After verification and 30 idle seconds, it installs and restarts. A manual check still asks before downloading and can attempt installation immediately after verification.

Setting `APP_PUBLISHER_OFFLINE=1` before launch disables app update checks. Authorized store requests and queued tasks can still run. For beta evaluation, use a separate OS user and leave store access disabled. See [Windows update details](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/windows-updates.md).

**Back up before upgrading**, especially from a database older than v9. Migration removes legacy simulation records and their exclusive package copies. See [recovery instructions](./backup.html).

## Hide or quit

Minimized windows return from the taskbar or Dock. Closing hides the window, keeps your current input and leaves started tasks running.

- **Windows** — Alt+F4 also hides the window. Click the tray icon to restore it or right-click and choose **退出** (Quit). Relaunching the installed app brings back the existing window.
- **macOS** — Use **显示主窗口** (Show main window) in the menu bar or click the Dock icon. Select **退出** or press ⌘Q to quit.

Before a backup or manual upgrade, make sure the app has exited. If a draft cannot be saved or work is still in progress, the app can cancel the exit and reopen the window.
