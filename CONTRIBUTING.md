# 参与 AppPublisher

请先查看已有 Issue。修复问题时附最小复现，用合成数据演示变化。涉及真实上传、提审、放行或数据迁移的修改，请先在 Issue 说明边界和恢复方式。

## 提交改动

1. 从最新的 `main` 创建分支，每次专注一个改动。
2. 阅读[架构说明](docs/architecture.md)，遵循现有 Forui Neutral 与简体中文界面。新增行为应有对应测试，失败和恢复路径也要覆盖。
3. 测试仅使用临时库、合成账号与模拟 HTTP。请勿上传真实安装包、凭证、账号备份、商店回执或未经脱敏的截图。安全问题请按[安全政策](SECURITY.md)私下报告。
4. 运行下方检查，提交 PR 时注明平台、验证结果及已知限制。界面改动请附明暗主题和窄窗截图，并验证键盘操作。
5. 仅提交有权贡献的内容。项目自有代码使用 [GPL-3.0-only](LICENSE)，引入第三方内容时注明来源与许可。

## Windows 严格验收

目前仅开放公开 Beta。参见 [M9 复验及回退步骤](docs/m9-acceptance.md)、[首版验收结果](docs/m9-results.md)和[第二台实体电脑验收单](docs/m9-windows-checklist.md)。正式交付前，同一 ZIP 必须通过开发机及第二台实体机验收，未测项目不算通过。

## 本地开发

使用 Flutter 3.50.4（Dart 3.14.4）、Forui、Riverpod 和 go_router。依赖版本见 [pubspec.lock](pubspec.lock)。Windows 需要 Visual Studio 的“使用 C++ 的桌面开发”工作负载，macOS 需要 Xcode。

首次开发或依赖变更后，在仓库根目录解析依赖并运行本地检查。

```sh
flutter pub get
dart run tool/check.dart
```

[检查脚本](tool/check.dart)依次检查格式、执行严格静态分析和全部测试。失败时立即停止，保留源文件。格式问题可用 `dart format lib test tool` 修复。

| 平台 | 本机运行 | 调试构建 |
| --- | --- | --- |
| Windows | `flutter run -d windows` | `flutter build windows --debug --no-pub` |
| macOS | `flutter run -d macos` | `flutter build macos --debug --no-pub` |

### 内置 APK 验签

发行构建前，将 `JAVA_HOME` 指向目标平台和架构的完整 Eclipse Temurin JDK 21，运行 `python tool/release/apk_verifier.py`，再执行 Flutter 桌面构建。脚本从 Google Maven 下载并校验固定版本的 apksig，编译只读验签入口，使用 jlink 生成 `build/apk-verifier`。更换架构或升级 JDK 后重新生成，`flutter clean` 后也需重新生成。Windows 发布流程会检查打包结果，macOS 构建时将目录复制到应用的 Resources，分发前还需在目标 Mac 验证签名及沙箱权限。

本地开发可省略生成步骤，此时尝试使用系统 Android SDK 和 Java。不要提交生成的运行环境、测试 APK 或密钥。

开发前请阅读[仓库约定](AGENTS.md)和[架构规范](docs/architecture.md)。常用入口如下。

| 需要修改的内容 | 源码与测试 |
| --- | --- |
| 桌面会话、路由、主题 | [应用组装](lib/app/) · [会话测试](test/app/local_repositories_test.dart) |
| 页面与编辑状态 | [功能目录](lib/ui/features/) · [组件测试](test/ui/features/) |
| 数据结构、发布规则 | [共享模型](lib/data/models/) · [模型测试](test/data/models/) |
| 账号、安装包、预检、队列 | [业务仓库](lib/data/repositories/) · [仓库测试](test/data/repositories/) |
| 数据库、验签、凭证、更新、商店协议 | [服务目录](lib/data/services/) · [服务测试](test/data/services/) |
| 合成数据与独立验收 | [测试夹具](test/data/fixtures/) · [验收脚本](tool/acceptance/) |

## GitHub Actions

推送到 `main` 或向其提交、更新 PR 时，[Windows CI](.github/workflows/ci.yml) 使用锁定依赖运行上述检查并构建 Windows Release。提交和标签都不会自动发布安装包。

### 维护官网

在仓库根目录使用 Node.js 24、npm 和已登录的 GitHub CLI。Windows PowerShell 请使用 7 及以上版本。

```sh
gh api --paginate --slurp repos/zhangheng2022/AppPublisher/releases > releases.json
cd site
npm ci --ignore-scripts
npm run build
npm test
npm run preview
```

访问终端提示的地址，路径保留 `/AppPublisher/`。开发时用 `npm run dev`。站点固定使用 VitePress 2.0.0-alpha.21，升级时一并检查锁文件、搜索结果和原有页面地址。文档位于 [site](site/)，[渠道指南](site/channels/)按商店维护。请核对桌面与移动布局、键盘导航、明暗主题和下载摘要。

不要提交接口响应或生成目录。[官网工作流](.github/workflows/pages.yml)在站点文件推送至 main 或 Windows 发布工作流成功结束时重建，也可手动运行。版本数据仅在构建时读取，草稿和演练产物不进入下载中心。没有符合条件的完整版本时，构建会停止并保留现网。

### 官网搜索与统计配置

站点路径固定为 `/AppPublisher/`，中文页面保留原地址。首页、下载中心、使用文档和七个渠道指南均有对应的 [英文页面](site/en/)。修改教程或常见问题时请同步中英文内容，英文步骤保留桌面端的中文按钮名。新增页面请填写独立的标题和描述，更新 [站点测试](site/test/site.test.ts)，核对语言链接和站点地图。

在 GitHub 仓库的 Actions Variables 中配置下列公开值，再运行 Publish website。不要填写密码、完整脚本或 API 密钥。

| 变量 | 来源 |
| --- | --- |
| `GOOGLE_SITE_VERIFICATION` | Google Search Console 网址前缀资源的 HTML 验证标签 content |
| `BING_SITE_VERIFICATION` | 必应提供的 32 位十六进制验证值，用于首页 msvalidate.01 标签和备用 BingSiteAuth.xml 文件 |
| `UMAMI_WEBSITE_ID` | Umami Cloud 站点的公开 UUID |

未配置时构建省略相应标签。发布后核对首页源代码，在站长平台分别验证 `https://zhangheng2022.github.io/AppPublisher/` 并提交 [sitemap.xml](https://zhangheng2022.github.io/AppPublisher/sitemap.xml)。保留验证标签。统计使用 Umami 的单页导航功能，避免重复上报。下载事件 `download` 仅附带 language、version、file。核对安装包、ZIP 和源码各一次点击，禁用跟踪时链接仍须可用。

### 复现指定版本

检出目标标签，使用对应版本的 Flutter SDK。按发布页的完整版本号和构建号设置 pubspec.yaml 中的 version，运行 `flutter pub get --enforce-lockfile`、`dart run tool/check.dart` 和 `flutter build windows --release --no-pub`。后续 ZIP 打包步骤见 [Windows 验收脚本](tool/acceptance/windows.py)，安装器脚本见 [tool/release](tool/release/)。自建程序不包含官方签名。

### 手动发布 Windows 版本

1. 确认 `main` 的 Windows CI 已通过。打开 [Publish Windows](https://github.com/zhangheng2022/AppPublisher/actions/workflows/release.yml)，点击 **Run workflow**，选择 `main`。
2. 填写新版本和更新说明，例如 `0.1.0-beta.2+2`。完成正式验收后可填写正式版，如 `0.1.0+3`。工作流只在构建目录中更新版本，标签取 `+` 前的部分并加 `v`。仅增加构建号无法复用已有标签。
3. 默认勾选 `dry_run`，只演练到签名打包，不创建标签或 Release。确认发布时再取消勾选。运行附件保留一天，仅使用 `signed-windows-x64` 中的签名包。

工作流自动检查、构建、启动测试、签名，生成安装包、签名更新清单、ZIP 和 SHA-256。发布任务核验全部附件后才公开草稿，仅 Beta 标记为预发布。若留下草稿，先检查任务记录并处理草稿，再重新触发。工作流不会覆盖已有版本。

签名密钥仅在 `windows-signing` 环境的签名步骤使用。该环境只允许 `main`，使用 `WINDOWS_PFX_BASE64` 与 `WINDOWS_PFX_PASSWORD` 两项加密密钥。换证时同步更新[签名脚本](tool/release/sign_windows.ps1)中的证书 SHA-256 指纹，并先演练。保护好 `main` 的写入权限，合并前检查所有工作流和签名脚本改动。
