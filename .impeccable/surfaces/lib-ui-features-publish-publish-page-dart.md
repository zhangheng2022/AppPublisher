---
version: 1
slug: "lib-ui-features-publish-publish-page-dart"
primary_target: "lib/ui/features/publish/publish_page.dart"
related_targets: ["lib/ui/features/publish/batch_panel.dart","lib/ui/features/publish/target_options.dart"]
---

# 准备发布

Mode: Operate · Flutter 桌面。发布人员在桌前核对一个应用、一个渠道的安装包和发布方式。在白天和夜晚均跟随系统主题。使用现有导航、确认流程和键盘交互。先展示核对项，批量配置按需展开。

## Direction contract

**THESIS** 让单渠道用户在首屏核对安装包、签名、账号和操作结果。

**OWN-WORLD** 保留桌面中性色、清晰描边和 Forui 字体。用橙色突出预检，用图标和文字显示签名状态。

**STORY** 核对应用与目标，选包和发布方式，补充说明，预检后另行确认。折叠目标仍能看见版本与方式。

**FIRST VIEWPORT** 应用、草稿状态和批量工具在上，渠道下左右对照安装包与发布方式，下方是通用说明。预检操作固定在底部。窄窗按核对顺序折行。

**FORM** 7 · 单渠道核对表 · seed:df456fd2266e350c。选择发布方式时就地展开上线选项，保留选择。

**FINISH** "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
