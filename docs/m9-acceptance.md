# M9 Windows x64 内测验收

**正式验收尚未完成。** [首版记录](m9-results.md)对应 `v0.1.0-beta.1` 的自签名 ZIP。[bcebe60 验收报告](acceptance-bcebe60.md)记录了后续源码的隔离验证和交付缺口。后续 Beta 通过[手动发布工作流](../CONTRIBUTING.md#手动发布-windows-版本)生成，按各自发布页的摘要核对。验收工具包保持内部使用。真实渠道验证范围见[渠道验收记录](channel-acceptance.md)。

## 版本变化与升级

当前代码首次打开旧库时升级至 [v12](../lib/data/services/database/library_migrations.dart)。仅从 v9 以前的库升级时清除模拟业务记录和仅由模拟流程使用的缓存，保留真实数据和共用副本。新增账号默认不联网。

1. 完全退出应用。若使用已有数据，先在原 Windows 用户下备份整个 `%LOCALAPPDATA%\AppPublisher\packages` 目录和上一版本程序，核对备份完整性。第二台机器只用全新测试用户。
2. 从独立来源核对 ZIP 摘要，解压到新目录。保留 exe 同级 DLL 和 data 目录，运行 `app_publisher.exe`。启动会恢复队列，禁止把真实库用于验收。
3. 回退时完全退出，另存升级后的整库，在原电脑和原用户下将升级前的整个备份恢复到原位置，并使用旧版本程序。不要拼接数据库、缓存及凭证。恢复本地备份无法撤销商店操作，结果不明的请求须先查证，不能再次发送。

## 本地复验

在不含用户名的干净源码目录（如 D 盘的独立构建目录）根部执行。Flutter 可能把生成代码的绝对路径写入 app.so，脚本会拒绝包含开发者个人目录的产物。要求 Flutter 3.50.4、Dart 3.14.4、Windows 桌面工具链、Python 3.13、Android SDK 与 JDK。配置 `ANDROID_HOME` 或 `ANDROID_SDK_ROOT` 及 `JAVA_HOME`。按顺序逐条执行，遇到失败先修复并重新验证，避免多个 Flutter 进程同时占用 sqlite3.dll。

```powershell
flutter pub get
dart run tool/check.dart
flutter test --no-pub tool/acceptance/history.dart
flutter test --no-pub --dart-define=M8_GIB=true tool/acceptance/large_packages.dart
# JAVA_HOME 指向完整的 Eclipse Temurin JDK 21
python tool/release/apk_verifier.py
flutter build windows --debug --no-pub --target lib/main.dart
flutter build windows --release --no-pub --target lib/main.dart
python tool/acceptance/windows.py --sdk
```

上述本地构建不带 Windows 签名。首版在本地完成 Authenticode 签名。后续手动发布先用合成数据运行 `windows.py`，再由独立签名任务对 `app_publisher.exe` 签名，重新打包并验证签名与文件摘要。私钥及密码不可写入源码、日志或发布包。工作流通过不代表正式验收通过。

大文件脚本沿用 M8 指标名。三轮 1 GiB 合成样本在临时目录执行，流式请求仅发送给内存替身。APK 签名脚本只生成无代码合成 APK 的临时测试签名，不处理用户的签名材料。真实样本由获授权人员在隔离环境单独导入，严禁放进仓库、自动化测试、日志和交付物。

`windows.py` 解压本轮候选包后验证空库及 v5、v6、v7、v8 的独立合成库。核对模拟数据和独用缓存清零、进程终止重启、整库恢复、完整性和外键。混合库及真实记录保护另由单元测试验证。通过后把 ZIP、SHA-256 和现场验收单写到 `build/m9-candidate/`。该目录中的旧文件不能证明本轮通过。

## 执行记录

详见[本次验收结果](m9-results.md)和[第二台实体电脑验收单](m9-windows-checklist.md)。真实 IPA 需匹配发行端验签记录，Windows 本机只能核对签名结构。物理机和开发机须使用完全相同的 ZIP。任何一项失败、未测或证据不全都阻止正式交付。修复引起 ZIP 变化时重新跑验收。

## M10 逐渠道联调单

仅在另行授权后使用。每行记录账号角色、日期、商店应用与版本是否一致、允许的动作、脱敏响应结论、异常与复验结果。先查询后写入，逐步确认权限。任何写入结果不明时先查询或人工核实，不自动重发。商店受理、审核通过、已上架和人工核实分别记录。

| 先后 | 渠道 | 先只读核对 | 分别获准后验证 | 真实结果 |
| --- | --- | --- | --- | --- |
| 1 | 华为 | 中国区、包名、现网版本 | OBS 暂存、关联、解析等待、提审 | 未测 |
| 2 | Apple | 团队及应用角色、Bundle ID、构建 | IPA 上传、构建处理、提交审核、单目标手动上架 | 未测 |
| 3 | 荣耀 | 应用权限、当前发布记录 | 单 APK 绑定、语言资料、审核状态 | 未测 |
| 4 | OPPO | 签名、分类和素材 | 双包资格、异步任务、失败后核对 | 未测 |
| 5 | vivo | 包名、版本码、权限 | 双包流水号、过期重传确认、继续提审 | 未测 |
| 6 | 应用宝 | 主账号及应用 ID | COS 直传、架构、受理回执与版本归属 | 未测 |
| 7 | 小米 | 应用资料、公钥、图标 | 仅获准直接送审时推送，结果不明时人工核实 | 未测 |

更详细的限制见[七渠道支持范围](store-research.md)。安卓目标须明确选择自动上架才可提审。小米没有独立上传停点，不能用于仅上传试验。
