# AppPublisher 许可说明

SPDX-License-Identifier: GPL-3.0-only

AppPublisher 的自有程序代码及本站自有代码采用 GNU 通用公共许可证第 3 版，仅限此版本。完整条款见 [LICENSE](LICENSE)。本声明不替代各文件已有的版权声明，不改变第三方组件、商标或历史发布物的许可。项目名称和图标不表示对其他发行版的认可。

Original AppPublisher code is licensed under the GNU General Public License, version 3 only. Existing notices and third-party licenses remain in effect.

## 对应源码

在 [Releases](https://github.com/zhangheng2022/AppPublisher/releases) 选择与安装包相同的版本，下载该标签下的 Source code。仓库包含依赖锁、构建配置、安装脚本和工作流。请按 [构建与发布说明](CONTRIBUTING.md) 核对版本号与构建号。构建自有副本无需项目的私有签名凭证。

## 第三方内容

- Flutter 引擎、插件、Dart 包、字体和图标的实际声明随程序保存在 `data/flutter_assets/NOTICES.Z`。版本和来源见 [pubspec.lock](pubspec.lock)。例如 Flutter 使用 BSD-3-Clause，Inter 使用 SIL Open Font License，Lucide 图标保留其原有许可。
- Windows 安装包附带 Microsoft Visual C++ 运行库，受 Microsoft 的再分发条款约束。Inno Setup 生成的安装程序适用其自身许可。
- APK 验签组件使用 [Android apksig 9.3.1](https://android.googlesource.com/platform/tools/apksig/)（Apache-2.0，许可文本见 `apk-verifier/apksig.jar` 内的 `LICENSE`）。[Eclipse Temurin 21](https://adoptium.net/temurin/releases/?version=21) 精简运行环境保留 `runtime/legal` 下的 GPL-2.0、Classpath Exception 及第三方声明。具体版本见 `runtime/release`，对应源码可在 [Temurin 21 发布记录](https://github.com/adoptium/temurin21-binaries/releases) 按版本查找。
- 商店名称归各自权利人所有，仅用于说明适配范围。第三方示例、工具和依赖请遵循各自的来源许可。发布时检查依赖与所需声明，不能将整个依赖树重新标为 GPL。
