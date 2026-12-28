# Windows 安装与更新

## 安装范围

用 [Inno Setup 6](https://jrsoftware.org/inno-setup/documentation/topic_setup_privilegesrequired.htm) 编译完整安装包。编译器只在打包机上使用。安装模式为 `lowest`，只写当前 Windows 用户的程序目录、快捷方式和卸载记录。静默升级复用同一个安装包。应用使用 Windows 自带的 PowerShell 5.1 和 .NET 做证书校验、等待程序退出和替换文件。机器策略禁止执行时请改用手动安装，保留系统的安全限制。

| 目录 | 内容 |
| --- | --- |
| `%LOCALAPPDATA%\Programs\AppPublisher\current` | 主程序、运行库、Flutter 资源、安装版本 |
| 同级 `updates` | 当前用户的更新开关、最近检查时间、下载缓存、程序备份 |
| `%LOCALAPPDATA%\AppPublisher\packages` | SQLite、凭据及用户安装包副本。程序卸载不清除这里的文件 |

## 更新来源和签名

客户端读取项目公开的 [GitHub Releases](https://github.com/zhangheng2022/AppPublisher/releases)。只考虑同时包含 `windows-x64.p7m` 和 `AppPublisher-Setup.exe` 的非草稿版本。标签格式为 `v0.1.0-beta.2` 或 `v0.1.0`。按数字比较，正式版优先于同版本的 Beta，构建号不参与排序。自动检查开关和频率仅作用于本次安装。手动检查不受频率限制。

用户确认的是已验证的 CMS 清单中的版本和摘要。发布说明作为纯文本展示。清单包含产品、平台、版本、渠道、字节数、SHA-256 和更新说明。下载地址从固定仓库和版本标签生成。检查清单签名、证书有效期和内置证书指纹后才展示更新。下载后及安装交接前均核对安装包摘要及签名者。交接时保持安装文件的只读锁。自签名不会建立 Windows 系统信任。

在证书过期前演练换证。先发布用旧证书签署、包含新证书信任配置的过渡版，验证过渡版能够安装下一版后再切换。首版只识别一个指纹，切换前需要更新客户端和签名脚本，并安排错过过渡版的用户手动安装。私钥仅在受保护的签名环境中使用。

## 恢复和验收

- 退出前检查输入活动、页面、导入、账号操作、草稿和发布队列。仍在编辑时请先处理输入并返回工作台。安装交接有新操作时取消本次退出，恢复调度。手动关闭程序会结束当前自动升级流程，可重新检查并下载。
- 安装时备份程序文件，安装后通过 `--verify-update` 启动独立的 Flutter 首帧检查，不打开本地库。安装失败、版本错误或启动检查失败时尝试恢复之前的程序。更新完成才重新打开应用，继续原有任务恢复逻辑。
- 突然断电或文件被占用可能需要手动修复。若提示升级未完成或程序打不开，先退出应用，保留 `updates\previous` 并备份完整的 `packages`，手动运行同版或新版可信安装包。若有 `previous` 或 `copying` 残留，确认修复成功后将其移出更新目录。已经迁移的数据库只能用兼容的版本打开。不要用旧库覆盖新版数据，回退前核对最近的商店请求。
- Windows 验收需在用户目录之外构建，避免绝对个人路径进入发布物。运行 `dart run tool/check.dart`、`flutter build windows --release --no-pub` 和 `python -X utf8 tool/acceptance/windows.py`。然后以独立 pwsh 进程运行 `tool/acceptance/installer.ps1`，传入 `-Package` 指向本次生成的 ZIP、`-Compiler` 指向 ISCC.exe。它用临时证书和测试目录检查首次安装、篡改、版本不符回退及升级交接，替换最后的交互式启动，不注册桌面图标和卸载信息。
- 发布前用实际签名的两个候选版本在独立普通账户里复验。核对首次安装和升级权限、快捷方式、重启、断网、磁盘不足、同机不同用户的设置与凭据隔离、卸载和重装。确认不会中断上传或重复提交结果未知的请求。正式发布仍需完成 [M9 验收](m9-acceptance.md)。
