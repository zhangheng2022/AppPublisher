---
title: Windows 安装、自动更新与退出
description: 了解安装版和 ZIP 版的区别、不同版本的更新机制，以及如何从系统托盘彻底退出 AppPublisher。
---

# 安装与更新

## Windows 安装与更新

在发布页选择 **AppPublisher-Setup.exe**。若该版本只提供 ZIP，请完整解压后运行 `app_publisher.exe`。旧 ZIP 没有更新器，从 ZIP 转为安装版时请先退出并备份本地库，再手动运行一次安装包。请勿让两个版本交替打开已迁移的数据库。

安装向导只为当前 Windows 用户安装，默认位置为 `%LOCALAPPDATA%\Programs\AppPublisher`，可创建桌面快捷方式。从 Windows「已安装的应用」卸载会保留本地库。不同 Windows 用户分别安装、升级和卸载。项目采用自签名证书，Windows 可能提示未知发布者。请从可信渠道核对[证书指纹](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/m9-results.md)、签名和发布页上的安装包摘要，无需导入系统信任库。

## 自动更新与手动安装

[下载中心](download.html)提供当前公开版本和对应源码。Beta 16 安装版每天最多自动检查一次，需要确认下载。更新前需连续空闲 30 秒。

Beta 18 安装版开启「自动更新」后，应用每 4 小时检查一次，发现新版本后自动下载，校验后等待应用空闲 30 秒再安装。手动检查仍需确认下载，校验通过即可尝试安装。请以本机「应用更新」页面显示的规则为准。

使用 ZIP 版或启动前设置 `APP_PUBLISHER_OFFLINE=1` 只会停用应用更新检查。已授权的商店请求和发布队列仍可运行。详见 [Windows 更新说明](https://github.com/zhangheng2022/AppPublisher/blob/main/docs/windows-updates.md)。

**升级前先退出应用，备份完整的 `packages` 目录。** 从 v9 之前的数据库升级时，旧模拟记录及其独用的安装包副本会被清理。请先阅读[备份与恢复](./backup.html)。

## 收起和退出

最小化后，从 Windows 任务栏或 macOS 程序坞恢复窗口。点击关闭按钮会隐藏窗口，当前页面和输入保留，已启动的发布任务继续运行。

- **Windows** 按 Alt+F4 也会隐藏窗口。单击系统托盘图标恢复，右键选择「退出」可完全退出。安装版再次启动会唤回原窗口。
- **macOS** 在菜单栏图标中选择「显示主窗口」或点击程序坞图标恢复。选择「退出」或按 ⌘Q 可完全退出。

备份或手动升级前请完全退出。若草稿未能保存或仍在处理，应用会取消退出并显示窗口。
