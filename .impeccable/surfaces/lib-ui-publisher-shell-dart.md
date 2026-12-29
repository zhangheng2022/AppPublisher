---
version: 1
slug: "lib-ui-publisher-shell-dart"
primary_target: "lib/ui/publisher_shell.dart"
related_targets: ["lib/ui/features/home/home_page.dart","lib/ui/features/packages/apps_page.dart","lib/ui/features/accounts/accounts_page.dart","lib/ui/features/releases/queue_list.dart","lib/ui/features/guide/guide_page.dart","lib/ui/features/updates/update_page.dart"]
---

# 桌面工作台与发布流程

Mode: Operate · 负责发布的人员在桌前使用 Windows 或 macOS。白天与夜间均跟随系统主题。准备指南以阅读为主。

## Direction contract

**THESIS** 让用户在每一步看清当前状态、下一步操作和操作后果。工作台优先处理需要人工介入的任务。

**OWN-WORLD** 沿用 AppPublisher 的中性色、Forui 桌面控件和中文系统字体。橙色突出当前主操作，选中状态显示标记，破坏性操作独立确认。

**STORY** 从待办或草稿进入，核对安装包、绑定和发布方式。先解决预检问题，再确认真实上传和提审。未知结果先核实，审核通过后按原有规则放行。

**FIRST VIEWPORT** 1264 × 681 下保留侧栏。工作台先显示任务和草稿，再提供拖放和选包入口。列表对齐名称与状态，表单限制行宽。320 像素宽时操作折行，固定栏不遮挡正文。

**FORM** seed: none (pinned) “智能任务优先”“单个应用、一个渠道，先核对包和发布方式”。

**FINISH** "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
