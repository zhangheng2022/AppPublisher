# AppPublisher 架构深度检查与重构方案

检查基线为 `11ce642`，Windows x64，Flutter 3.50.4，Dart 3.14.4。这是重构前的检查记录，带行号的链接指向检查时的源码。第五节的七个阶段已完成。后续目录调整将模型、仓库和服务按职责分组，本文的目录树保留当时的方案。现行开发约定见[架构规范](architecture.md)与[仓库指南](../AGENTS.md)。

**先修复跨页退出时的草稿保护，再调整架构。** 已用合成数据复现保存失败后切页仍允许退出的问题。此前已保存的版本仍在，最后一次编辑可能丢失。当前检查未修改应用行为。

**推荐保留现有顶层分层，在内部按业务责任拆分。** 最有价值的调整是让应用会话统一管理退出与资源释放，让队列提供发布记录查询，让商店规则可以脱离 HTTP 客户端使用。保留业务页面目录、单库事务和渠道协议位置。下文用相同场景评估了完整按业务重组的替代方案。

## 一、优先处理哪些问题

| 优先级 | 证据与影响 | 建议和验收标准 |
| --- | --- | --- |
| P1 已复现 | 保存失败后切换导航，应用允许退出，未写入的草稿可能丢失。 | 根会话检查所有未保存草稿。写入仍失败时取消退出，能定位并重试对应草稿。 |
| P1 已确认边界 | [README 第 15 行](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/README.md#L15) 的离线验收提示容易被误解。环境变量只在 [UpdateService.installed](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/update_service.dart#L77) 生效。[商店连接](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/stores/store_client.dart#L86)仍由账号授权控制，队列照常启动。 | 明确“停用更新检查”的范围。离线验收使用独立临时库、合成账号和替身传输，不能依赖该开关隔离已授权任务。未观察到真实外联。 |
| P2 已确认 | 更新控制器依赖路由表，路由表又依赖页面和更新控制器，16 个库互相可达。修改安装判断要同时理解导航与会话。 | 入口提供即时读取导航状态的回调。复查导入图无环，嵌套路由、对话框和编辑页仍阻止安装。 |
| P2 已测量 | 首页显示 4 批，记录页显示 20 批，但都会先读取匹配的全部批次。1,000 批的同步读取与筛选中位耗时为 16.19 ms。 | 让列表读取摘要，详情按需读取。保留关注项优先级、筛选计数、排序及分页。对照同一基准复测。 |
| P2 维护风险 | 安装包仓库持有发布仓库和队列，账号存储提供全库事务。拆分时容易导致提前关闭连接或破坏原子交接。 | 在一个会话内组装依赖。用一次连接、一把锁、一次关闭和事务失败回滚证明行为等价。 |
| P3 维护风险 | 公用按钮、大小格式化、渠道资料规则依赖具体页面或网络实现。 | 只提取已有多个使用方的组件及规则。对比跨功能导入数和受影响测试。 |

优先级按数据损失、误操作风险和改动影响范围排列。P1 的离线提示属于使用边界，未证实存在绕过账号授权的行为。以下所有修改均为建议。

### 草稿问题的复现与修复边界

[编辑器](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/publish/publish_page.dart#L107)注册退出监听，销毁时移除。[侧栏和顶部导航](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/publisher_shell.dart#L107)直接调用 `go`。[视图模型](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/publish/publish_view_model.dart#L102)在离开时重试保存，失败后仍会在内存中保留输入。[自动更新](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/updates/update_controller.dart#L158)会遍历 `openDrafts`，普通退出缺少同等范围的检查。

在临时 Widget 测试中复用了 [LiveFixture](../test/data/fixtures/live_fixture.dart) 与[现有失败注入方式](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/ui/features/publish/publish_page_test.dart#L38)。直接路由切换和点击侧栏两次实验结果一致。

1. 在独立临时库导入合成 APK，覆盖 `localRepositories`，进入 `/publish/1`。在该库的 `drafts` 表上注册更新前抛出 `disk full` 的 SQLite 触发器，通过 `vm.edit` 修改文案。
2. 确认 `vm.unsaved == true`，请求 `tester.binding.handleRequestAppExit()`，得到 `cancel`。
3. 点击侧栏“准备指南”，等待进入 `/guide`。再次请求退出得到 **`exit`**，此时 `openDrafts.single.unsaved == true`，数据库读回的文案仍是旧值。

这是 Flutter 退出请求的实测结果，未在真实用户库或桌面进程上执行关机。建议把退出监听移到 [DesktopSession](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/main.dart#L20)，复用已有草稿集合和保存逻辑。退出时逐一检查，任何未保存或忙碌草稿都应阻止退出并给出返回入口。自动更新保留自身的空闲、路由和队列限制。避免让页面和根会话重复保存。

未来回归用例应覆盖两个应用同时编辑、离开后持久写入失败、释放失败条件后重试、重新打开临时库读回最新输入。只在保存成功后释放干净的编辑器状态，不能直接给整个 `publishProvider` 开启自动销毁。

## 二、现状和依赖证据

```mermaid
flowchart TD
  Main["main / DesktopSession"] --> App["AppPublisher"]
  App --> Router["routerProvider"]
  Router --> Shell["PublisherShell"]
  Router --> Pages["业务页面"]
  Pages --> Shell
  Shell --> Updates["UpdateController"]
  Updates -->|读取路由和返回栈| Router
  Main -->|本地库就绪后启动队列| Local["localRepositories"]
  Pages --> VM["业务状态与命令"]
  VM --> Local
  Local --> A["AccountRepository"]
  Local --> P["PackageRepository"]
  P --> Q["ReleaseQueue"]
  P --> R["PublishRepository"]
  Q --> S["PackageStore / SQLite"]
  R --> S
  S --> AS["AccountStore"]
  A --> AS
  S --> T["TaskStore / DraftStore"]
  Pages -->|通过 queue.tasks 读取| T
```

箭头表示关键依赖或通过对象访问的关系。图省略了无关页面和协议调用。下列导入统计只计算源码声明，未将运行时调用当作导入。

| 范围 | Dart 文件 | 物理行数 | 职责 |
| --- | ---: | ---: | --- |
| 入口与 app | 4 | 223 | 会话、路由、主题 |
| ui | 23 | 6,124 | 壳、状态、页面和依赖组装 |
| data 下的模型 | 5 | 611 | 安装包、账号、草稿、任务、审核 |
| data/repositories | 8 | 2,455 | 业务协调与队列 |
| data/services | 17 | 4,343 | 文件、SQLite、凭证、更新、商店协议 |
| 合计 | 57 | 13,756 | 含注释和空行 |

- 全量执行 `graphify extract lib --code-only --no-gitignore --out build/graphify-audit-11ce642`，得到 1,224 个节点、1,846 条边。Graphify 报告修复 576 个字段，未跳过节点或边。增量结果多一个节点，因此仅使用全量结果定位代码。
- 独立解析全部本地 `import`、`export` 和 `part`，按所属库折叠 9 个分文件，得到 **48 个 Dart 库、181 条本地库依赖**。未发现本地导出边。由 `main.dart` 可达所有库，数据层未反向导入 UI 或 app。20 个直接运行依赖均有导入依据。没有足够证据删除整个源码文件或依赖，这不证明每个成员都被调用。
- 以双向可达性检查，唯一多库强连通分量有 16 个库。最短示例为 [router.dart:17](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/app/router.dart#L17) → [publisher_shell.dart:8](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/publisher_shell.dart#L8) → [update_controller.dart:7](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/updates/update_controller.dart#L7) → 路由表。仅在内存图中删去最后一条边，循环数归零。静态循环不会自动导致运行时递归。
- `ui/features` 之间有 17 条跨功能导入。发布、记录页面导入账号页面使用 [OptionButton](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/accounts/accounts_page.dart#L302)，发布、记录、更新导入安装包面板使用 [fileSize](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/packages/import_panel.dart#L11)。这五条依赖可消除。首页和应用详情嵌入 `QueueList` 属于实际功能复用。
- UI 到服务有 10 条导入，其中 3 条属于 [localRepositories](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/local_repositories.dart#L16) 的依赖组装。其余包括安装包解析、更新和 4 处渠道校验。不能只按导入次数判定越层。反例是发布页没有导入 `task_store.dart`，却能通过 [q.tasks.steps](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/releases/queue_pages.dart#L818) 读取内部键 `intent`。
- 以连续 9 个非空、非导入、非整行注释的代码行作精确比对，去首尾空白且窗口至少 145 字符，未找到跨文件完全相同的窗口。主要重复风险是规则分散，例如任务终态同时出现在 [TaskPhase.terminal](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/release_tasks.dart#L23)、[文件保护](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/task_store.dart#L138)和[待处理查询](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/task_store.dart#L360)。应以枚举全量用例检验一致性。

### 文件大小容易掩盖的边界

| Dart 库及分文件 | 合计行数 | 应单独验证的责任 |
| --- | ---: | --- |
| [store_client](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/stores/store_client.dart#L19) 与 4 个分文件 | 1,619 | 共享鉴权、写前校验、流式上传与各渠道响应解析。优先隔离 [Android 多渠道分支](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/stores/android.dart#L155)。 |
| [queue_pages](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/releases/queue_pages.dart#L21) 与 review_panel | 1,153 | 列表、设置、批次、单目标确认、审核放行。列表不应解释商店操作意图。 |
| [publish_page](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/publish/publish_page.dart#L20) 与 batch_panel | 1,127 | 编辑器退出、批量编辑、单目标选项。保留焦点恢复和逐字段覆盖语义。 |
| [release_queue](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/release_queue.dart#L16) 与 live_queue、review_queue | 1,012 | 调度、发送、结果核对、审核。拆分必须共享账号互斥、关闭、暂停和更新状态。 |
| [account_repository](../lib/data/repositories/accounts/account_repository.dart) 与 account_transfer | 566 | 凭证写入、失败清理、绑定迁移。现有事务与回滚测试较完整，暂不优先拆分。 |

`part` 共享同一库的私有成员。增加分文件不会自动形成独立接口。应按独立变更与测试需求决定拆分，不设固定行数阈值。

## 三、两套架构如何选择

### A · 保留分层，拆开会话、查询与业务规则（推荐）

下图是建议完成后的依赖方向。应用会话创建对象并传入依赖，业务层自己不读取路由表。入口只负责组装，发布校验和状态变更继续由仓库负责。

```mermaid
flowchart TD
  Entry["main / 根会话"] -->|创建和释放| Session["app/local_repositories"]
  Entry --> Router["app/router"]
  Entry -->|提供实时导航判断| Update["更新控制器"]
  Entry -->|退出前保存| Drafts["已打开的草稿"]
  Router --> UI["按业务划分的页面"]
  UI --> Update
  UI --> VM["功能状态 / 发布记录查询"]
  VM --> Repo["安装包、账号、发布仓库与队列"]
  Session -->|同一会话| Repo
  Repo --> Data["本地库与事务"]
  Repo --> Store["渠道协议"]
  Store --> Vault["CredentialVault"]
  VM --> Rules["纯业务规则"]
  Repo --> Rules
```

建议目录树列出所有生产源码的去向。花括号列出同目录文件，文件名统一省略 `.dart`。新增文件仅在对应责任迁移时创建。

```text
lib/
  main
  app/
    app  router  theme  local_repositories
  ui/
    publisher_shell
    shared/{option_button,file_size}
    features/
      home/home_page
      guide/guide_page
      accounts/{accounts_page,accounts_view_model,account_form,backup_page,bindings_page,remove_account_page}
      packages/{apps_page,cache_page,import_panel,library_view_model}
      publish/{publish_page,publish_view_model,batch_panel,preflight_panel,target_options}
      releases/{releases_page,queue_list,queue_settings_page,batch_page,job_panel,review_panel}
      updates/{update_controller,update_page}
  data/
    accounts  packages  publishing  release_tasks  review
    repositories/
      account_repository  account_transfer
      package_repository  retention
      publish_repository
      release_queue  live_queue  review_queue
    services/
      package_store  account_store  draft_store  task_store  library_migrations
      package_reader  android_manifest  signature_check
      credential_vault  account_backup  update_service  windows_update
      stores/{store_client,android,apple,xiaomi,review_status,validation}
test/
  app/  ui/  data/  tool/       按职责镜像，跨功能夹具仍在 test/data/
tool/
  check.dart  acceptance/  release/
windows/  macos/  assets/  docs/  .github/workflows/
```

**为何推荐 A。** 现有 UI 已按业务组织，数据层无循环。把发布查询、会话生命周期和渠道规则拆开就能直接减少一次业务改动需要了解的模块。大范围搬迁无法消除安装包、草稿和任务必须共用的事务。A 的代价是实现一个完整功能仍需在 UI、仓库和服务之间跳转。

### B · 将业务实现迁到功能目录

```text
lib/
  main
  app/{app,router,theme,local_repositories}
  ui/{publisher_shell,shared/}
  features/
    home/ui/         guide/ui/
    packages/
      ui/            应用、导入、缓存、视图模型
      packages  package_repository  retention
      package_reader  android_manifest  signature_check
    accounts/
      ui/            账号、绑定、备份、视图模型
      accounts  account_repository  account_transfer  account_backup
    publish/
      ui/            草稿、批量、预检、视图模型
      publishing  publish_repository
    releases/
      ui/            历史、详情、设置、审核
      release_tasks  review  release_queue  live_queue  review_queue
    updates/
      ui/            更新页、控制器
      update_service  windows_update
  data/services/
    package_store  account_store  draft_store  task_store  credential_vault
    stores/{store_client,android,apple,xiaomi,review_status,validation}
test/
  features/{home,guide,packages,accounts,publish,releases,updates}/
  app/  ui/  data/  tool/
tool/  windows/  macos/  assets/  docs/  .github/workflows/
```

B 让同一业务的页面和实现更容易一起查找。按此布局，21 个功能文件、5 个模型、8 个仓库文件、6 个专用服务和 1 个组装文件共 **41 个现有源码路径**改变。按现有包导入扫描，26 个测试或夹具文件及 3 个验收脚本直接引用这些路径。此数未计重写相对导入、拆分新文件和文档链接。

B 还要改变现行 `ui/features`、仓库与服务的目录约定。若共享存储直接导入业务模型，功能目录和存储目录会双向依赖。选用 B 前要先把持久化所需的共享类型留在数据层或明确边界，否则文件位置相近但依赖更难追踪。若后续多次需求都集中在某一功能、且能独立维护其模型与存储，可先用更新功能试点。

### 相同改动下的比较

| 具体改动 | A 的预计影响 | B 的预计影响 | 判断 |
| --- | --- | --- | --- |
| 退出时保存所有草稿 | 根会话、草稿集合和编辑器，复用更新前保存判断 | 根会话仍需协调发布、更新两个模块 | 两者都需应用级处理。 |
| 增加任务状态并支持重启 | 任务模型、TaskStore、队列和界面映射 | 发布记录模块内较集中，仍跨公共存储和安装包保护 | B 便于查找，A 更容易维持现有数据契约。 |
| 修改清理保护条件 | 先改唯一引用汇总点，再核对草稿与任务存储 | 安装包模块仍需获得发布和任务引用 | 两者都应共享同一份保护结果。 |
| 修改一个渠道的资料字段 | 纯规则、协议适配、对应表单与测试 | 同样涉及公共协议、账号和发布模块 | 更有价值的是分离纯规则与网络请求。 |
| 单独演进桌面更新 | 入口、更新控制器、服务及测试分散 | 可把控制器、更新服务和测试放在同一功能下 | B 有局部优势，仍需通过根会话判断能否退出。 |

## 四、关键路径和不可破坏的行为

### 发布、重启与审核

1. 导入只接收 IPA、APK。[签名状态](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/packages.dart#L3)区分已验证和仅检测到结构。现有逻辑允许后者单独确认风险后继续，不能在迁移中把它标成已验证。无签名、签名不明、验签失败继续阻断。无需构建或重新签名用户安装包。
2. [发布确认](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/publish_repository.dart#L427)重新预检并核对修订号、指纹、部分发布及风险选择。真实确认、入队、剩余草稿写回共用事务。通知在提交之后发出。人工绑定、历史模拟记录不能作为授权。
3. [队列恢复](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/release_queue.dart#L308)把结果不明的请求转为查询。[写前复核](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/release_queue.dart#L234)检查账号修订、开关、目标绑定、包标识、版本和文件摘要。[发送前](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/live_queue.dart#L232)重新检查暂停和账号状态，记录操作意图及尝试号。不要将未知结果并入普通重试，无法确认时保留人工核对。
4. [审核与放行](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/review_queue.dart#L41)分开处理。人工记录不得授权放行。Apple 需单独确认、复核目标构建，并在请求前[持久化意图](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/review_queue.dart#L169)。丢失回执只能查询。保留[二次确认界面](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/releases/review_panel.dart#L140)。
5. 现有[真实渠道替身测试](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/data/repositories/live_store_test.dart#L444)覆盖重启只查、暂停和取消。[审核测试](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/data/repositories/review_queue_test.dart#L184)覆盖丢失放行回执、撤权、人工记录和构建变化。仍需补充启动定时调度与关闭交错的用例，直接调 `tick()` 时会等待工作完成，有定时器时任务异步运行。

### 安装包清理和升级

- [protected](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/package_repository.dart#L35)汇总进程持有、[草稿](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/draft_store.dart#L25)和[非终态任务](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/task_store.dart#L138)引用。[清理预览与执行](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/package_repository.dart#L292)会重新读取保护集合，策略保存时还会与用户同意的摘要取交集。审批后新增引用仍应阻止删除。
- [清理策略](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/retention.dart#L69)按版本保留时还保护同版本变体。手动逐文件删除只按具体引用保护，不能把版本分组规则无条件套到手动清理。
- [旧库迁移](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/package_store.dart#L146)还考虑完整历史确认、已完成任务与真实副本引用。清除旧模拟数据后，文件删除在事务提交后进行，文件占用时留待以后复核。这个集合与日常清理目的不同，两者应保留独立语义。
- 已有[进程持有](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/data/repositories/package_repository_test.dart#L147)、[跨目标双包](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/data/repositories/publish_repository_test.dart#L121)、[交接回滚](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/data/repositories/release_queue_test.dart#L50)和[混合库升级](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/test/data/repositories/release_queue_test.dart#L82)用例。补一个完整时序用例，先预览、再新增草稿引用、确认入队、取消但结果不明、最终核实。每一步都检查磁盘文件和数据库引用。

### 发布记录的读取成本

[QueueList](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/ui/features/releases/queue_pages.dart#L49)在队列通知后重建，先调用 [TaskStore.batches](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/task_store.dart#L368) 加载匹配文件及任务，逐任务解码确认载荷，再在界面里筛选和分页。[进度更新](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/live_queue.dart#L214)也能触发刷新。当前批次查询已经批量读取文件，问题在于范围过大。

| 合成历史批次 | 全部应用中位耗时 | 指定应用中位耗时 |
| ---: | ---: | ---: |
| 100 | 3.099 ms | 2.197 ms |
| 1,000 | 16.193 ms | 14.236 ms |

运行 [history.dart](../tool/acceptance/history.dart)，每组预热一次后取五次中位数。结果包含读取和匹配计数，样本只有一个应用，不能据此推断多应用选择性或实际掉帧。另有独立的调度开销，[pending](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/task_store.dart#L360)逐任务加载文件，正常调度首轮读取后又取一次。先用待处理任务夹具测查询次数，再决定是否复用批量读取。

建议先为首页与历史页增加只读摘要查询，按批次筛选、排序和分页，避免按任务行分页截断多目标批次。详情仍以 ID 读取完整记录，保留 [21 批翻页测试](../test/ui/features/releases/queue_list_test.dart)。验收时增加一批包含多个渠道、同状态不同渠道、筛选后回到第一页、首页待处理优先四种样本。新旧查询在相同条件下返回相同 ID 顺序、汇总和页数。

## 五、按文件迁移、验收和回退

每阶段单独提交，先补行为测试再动生产代码。下列阶段均不需要更改 SQLite 版本、枚举持久化名称、凭证引用、应用数据目录、路由路径或远端请求格式。

| 顺序 | 文件和操作 | 验收与回退 |
| --- | --- | --- |
| 1. 保护输入 | 将 `publish_page.dart` 的应用退出监听移至 `main.dart` 根会话。在 `publish_view_model.dart` 复用 `openDrafts`，合并更新与普通退出共同的草稿保存判断。补充 README 离线验收说明。 | 先固定第一节的失败用例。切页后未保存时仍拦截，重试成功才允许退出。若失败保留已验证的拦截逻辑，暂停后续迁移。 |
| 2. 消除路由环 | 由入口为 `update_controller.dart` 提供实时导航判断，移除对 `app/router.dart` 的导入。保留原路由白名单与 `canPop()`，无法取得导航状态时推迟安装。 | 模拟安装启动前和退出前路由变化，确认两次判断均生效，失败恢复队列。复查循环数。回退仅撤销回调接线。 |
| 3. 隔离共享 UI | 把 `accounts_page.dart` 的 `OptionButton` 移到 `ui/shared/option_button.dart`，把 `import_panel.dart` 的 `fileSize` 移到 `ui/shared/file_size.dart`。保留账号页布局和安装包选择逻辑。 | 更新全部使用方和分文件的所属库，保留键盘、明暗主题、窄窗和文件大小显示测试。按组件独立回退。 |
| 4. 分离读取与命令 | 在 `task_store.dart` 增加批次摘要查询，`release_queue.dart` 对外提供查询和可用动作。让 UI 无需解释 `remote_steps.intent`。拆出 `queue_list.dart`、`queue_settings_page.dart`、`batch_page.dart`、`job_panel.dart`，让 `review_panel.dart` 通过明确参数接收操作。 | 更新 `app/router.dart`、`home_page.dart`、`apps_page.dart`、`releases_page.dart` 和相关测试。核查分页、历史基准及审核确认。保留旧读取实现直到结果一致，回退只换回读取路径。所有引用迁完才删除空的 `queue_pages.dart`。 |
| 5. 收拢会话所有权 | 移动 `ui/local_repositories.dart` 到 `app/local_repositories.dart`。扩展现有会话记录，以同一连接和 reader 创建包、账号、发布仓库及队列。移除 `PackageRepository` 对 `publishing` 和 `queue` 的隐式创建。入口负责启动，会话负责有序关闭。 | 同步调整 `main.dart`、各 Provider、更新退出、8 个直接导入该文件的测试或夹具，以及经 `packages.queue`、`packages.publishing` 访问的调用方。首次加载、初始化失败、导入中关闭、二次打开均只持有一把锁。回退整个组装变更，禁止两个会话并存。 |
| 6. 隔离事务和迁移 | 将 [AccountStore.transaction](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/account_store.dart#L39) 的共享事务能力放到数据库所属层，由各存储复用。将 `package_store.dart` 的版本迁移拆到 `library_migrations.dart`。保持单一事务、外键校验、提交后清理的顺序。 | 分开提交事务归属和迁移提取。重跑升级、凭证清理、确认入队失败和回滚测试。先用临时库比对表、引用及文件。结构调整失败时回退代码，禁止用旧表覆盖真实库。 |
| 7. 分离发布规则 | 从 `publish_page.dart` 提取 `target_options.dart`。将 `validation.dart` 中 UI 需要的纯能力规则归入 `publishing.dart`，业务字段使用普通 Dart 类型。协议字段映射和请求校验继续放在 `services/stores/`。 | 复用批量覆盖、预检、暂存后追加提审及七渠道替身测试。逐渠道对照请求次序、次数和字段，出现差异按渠道回退。暂不把共享鉴权和写前检查复制到各渠道。 |

**会话切换时最容易破坏的细节。** [PackageRepository.close](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/package_repository.dart#L55) 在导入中只发出取消，真正关闭存储延迟到[导入结束](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/repositories/package_repository.dart#L143)。迁移后应先停止队列和活动客户端，等待导入清理临时文件，再释放存储与锁。不要让 Provider 销毁和安装更新各自关闭一遍。保留账号初始化失败时的资源清理、凭证孤立项重试以及更新重启的独立验证入口。

### 保留和暂缓删除的文件

- [CredentialVault](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/credential_vault.dart#L11) 继续隔离 Windows 与 macOS 凭证实现。[StoreAccess](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/lib/data/services/stores/store_client.dart#L99) 读取凭证前后复查账号状态。账号备份继续走专用服务，测试只使用合成凭证。
- `mock_confirmations` 名称虽有历史痕迹，但仍承载真实确认，不能按名字删除。保留数据库迁移、旧枚举兼容性、历史夹具与原子交接测试。
- 保留 `test/data/` 共用夹具。[历史基准](../tool/acceptance/history.dart)、[大包验收](../tool/acceptance/large_packages.dart)、[Windows 数据准备](../tool/acceptance/windows_seed.dart) 都引用测试代码，移动夹具必须同步检查这些入口。
- [pubspec.yaml](../pubspec.yaml) 声明 `assets/logo.png`，桌面图标分别由 [Runner.rc](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/windows/runner/Runner.rc#L55) 和 [macOS 工程](https://github.com/zhangheng2022/AppPublisher/blob/11ce642d2837551dc1f78909b57d102afbfc2832/macos/Runner.xcodeproj/project.pbxproj#L486) 引用。保持 Windows 与 macOS 原生资源、生成插件注册文件、锁文件和供应商示例原位。保留 `tool/check.dart`、验收与发布脚本的独立职责。
- [Windows CI](../.github/workflows/ci.yml) 在普通变更中执行严格检查和 Release 构建。启动升级及安装器验收受版本输入控制。当前工作流没有对应的 macOS 构建检查，建议在可用的 Mac 上验证钥匙串、文件选择与拖入授权、出站网络权限和签名工具调用。

## 六、验证基线和仍缺少的证据

| 检查 | 本次结果 |
| --- | --- |
| `dart run tool/check.dart` | 92 个 Dart 文件格式无变化，严格静态分析无问题，161 项测试通过。 |
| `flutter test --no-pub --coverage --coverage-path=build/architecture-4f98266.info` | 161 项通过。LCOV 列出的 56 个生产文件执行了 5,841 / 6,860 行，即 85.1%。`main.dart` 未进入报告。 |
| `flutter test --no-pub tool/acceptance/history.dart` | 100 和 1,000 批的读取、排序与筛选断言通过。 |
| 临时草稿退出实验 | 两次均复现了未保存时切页后允许退出。此实验独立于 161 项常规测试。 |
| `flutter build windows --debug --no-pub` | Windows x64 Debug 构建通过。未启动真实应用库。 |

覆盖率与首轮检查在 `4f98266` 上运行。检查过程中 HEAD 变更至 `11ce642`，两提交之间仅 `tool/acceptance/windows.py` 的打包图标核对有变化，Dart 源码和测试相同。覆盖率只统计 LCOV 列出的可执行行，不代表分支覆盖、平台兼容性或真实商店联调结果。

| 区域 | 已执行 / 可执行行 | 优先补充的证据 |
| --- | ---: | --- |
| 数据仓库 | 1,267 / 1,341 | 定时器并发运行、关闭过程、跨模块失败回滚 |
| 商店服务目录 | 890 / 939 | 继续使用替身验证写前状态、超时、错序回执和撤权 |
| UI 整体 | 2,365 / 3,071 | 跨路由退出、状态销毁、详情刷新与大批次筛选 |
| `local_repositories.dart` | 3 / 15 | 真实组装路径使用隔离目录，校验初始化失败后释放锁 |
| `update_controller.dart` | 51 / 105 | 空闲判断、二次检查与安装失败后恢复调度 |
| `windows_update.dart` | 0 / 44 | 在专用隔离环境验证安装与回退，不从单测安装更新 |
| `signature_check.dart` | 68 / 147 | 外部工具不可用、超时及平台特有分支，使用合成样本 |

各行范围有重叠。仓库含 24 个常规测试文件和 7 个辅助 Dart 文件。本次未执行 macOS 构建、真实签名安装升级、GiB 级大包复测或真实商店请求。没有收集真实凭证、安装包、数据库或敏感日志。上述验证只支持检查基线，不能视作未来重构已完成验收。
