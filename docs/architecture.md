# AppPublisher 架构规范

AppPublisher 面向 Windows 和 macOS，使用用户导入的已签名安装包准备真实发布并跟踪审核与上架。七渠道使用合成数据和 HTTP 替身测试，真实账号待联调。构建和签名由发布方完成。

当前发布链路的改动和验收结果见[审查修复与复测](project-repair-246ca17.md)，原始数据见[全项目审查与性能实测](project-audit-246ca17.md)。重构前的检查结果、候选目录和迁移顺序见[架构深度检查与重构方案](architecture-review.md)。

## 当前实现

| 位置 | 职责 | 约束 |
| --- | --- | --- |
| [main.dart](../lib/main.dart) | 创建根 `ProviderScope`，启动持久化队列，退出时检查所有打开的草稿 | 路由和主题重建不重复启动队列，切页后保存失败仍取消退出 |
| [app/app.dart](../lib/app/app.dart) | 组装 `MaterialApp.router`、简体中文本地化、`FTheme` 与 `FToaster` | 观察系统亮度和 `routerProvider` |
| [app/router.dart](../lib/app/router.dart) | 用 `ShellRoute` 组织应用管理和详情路由 | 每个根作用域持有自己的 `GoRouter`，由 `ref.onDispose` 释放 |
| [app/theme.dart](../lib/app/theme.dart) | 统一明暗配色、桌面排版与中文字体回退 | 使用 Microsoft YaHei 和 PingFang SC |
| [ui/publisher_shell.dart](../lib/ui/publisher_shell.dart) | 五个导航入口、页面标题和批次状态提示 | 根据窗口可用空间切换侧栏和顶部导航 |
| [提示与弹窗](../lib/ui/shared/feedback.dart) | 共享确认、只读详情和表单布局，保存结果以短提示展示 | 弹窗进入根导航栈，编辑期间推迟更新。批次按待办或结束状态去重，上传进度只刷新对应文件 |
| [应用管理](../lib/ui/features/home/home_page.dart) | `/` 创建应用、继续草稿、查看发布进度 | 无数据时可打开准备指南 |
| [准备发布](../lib/ui/features/publish/publish_page.dart) | `/publish/:id` 编辑单应用草稿，预检并确认选定范围 | 路由用应用 ID 定位，先核验渠道，再按平台导入安装包 |
| [应用表单](../lib/ui/features/packages/app_form.dart)、[应用详情](../lib/ui/features/packages/app_page.dart)、[安装包详情](../lib/ui/features/packages/package_page.dart) | `/apps/new`、`/apps/:id/edit`、`/apps/:id`、`/apps/package/:hash` 和 `/apps/:id/cache` | 按应用、平台和标识管理副本，路由只传 ID 或摘要 |
| [发布记录](../lib/ui/features/releases/releases_page.dart) | `/releases` 和 `/releases/batch/:id`，队列设置使用弹窗 | 按批次 ID 查看进度和控制队列。版本按当前页异步加载，缓存随库关闭释放 |
| [渠道账号](../lib/ui/features/accounts/accounts_page.dart) | `/accounts` 管理七个商店的多个账号，支持编辑、停用、迁移和删除 | 凭证保存在本机，路由仅传渠道或账号 ID |
| [渠道绑定](../lib/ui/features/accounts/bindings_page.dart) | `/apps/:id/channels` 按包标识查询、确认、更换或解绑 | 校验平台与归属，保留首次人工确认 |
| [准备指南](../lib/ui/features/guide/guide_page.dart) | `/guide` 展示 IPA、APK、AAB、鸿蒙 APP 说明 | 折叠状态只属于指南组件 |

进入详情用 `push`，返回用 `pop`，切换主导航用 `go`。

应用入口组装依赖，功能页面不导入入口。创建路由器时不要观察亮度或订阅频繁变化的业务状态。系统主题切换只更新界面，保留导航栈和阅读位置。Forui 0.28.1 的默认折叠项会在主题变化时重置，指南使用 `FAccordionControl.lifted` 和组件内的索引集合保留展开项。静态说明无需视图模型。

## 新功能放在哪里

按 [Flutter 分层建议](https://docs.flutter.dev/app-architecture/recommendations)组织代码。首次出现对应行为时创建文件。

| 职责 | 建议位置 | 以导入 APK 为例 |
| --- | --- | --- |
| 页面 | `lib/ui/features/packages/` | 收集用户选择，展示进度、包名、版本和可执行的错误提示 |
| 视图模型 | 与页面同目录，文件名以 `_view_model.dart` 结尾 | 接收导入命令，调用仓库，维护本次交互的不可变状态 |
| 共享模型 | `lib/data/models/` | 描述安装包、签名状态和应用归属 |
| 数据仓库 | `lib/data/repositories/packages/` | 校验元数据，维护已导入记录，统一服务错误 |
| 文件服务 | `lib/data/services/packages/` | 解析安装包、检查签名 |
| 本地存储 | `lib/data/services/database/` | 维护副本索引、事务和版本迁移 |

仓库按 `accounts/`、`packages/`、`publishing/`、`releases/` 划分。服务按职责分组，凭证与账号备份在 `credentials/`，应用更新在 `updates/`，商店协议在 `stores/`。测试与源码目录对应，跨模块合成数据放在 `test/data/fixtures/`。

调用沿页面、视图模型、仓库、服务向下传递。仓库是业务数据的唯一来源，页面从状态派生展示内容。普通 Dart 对象通过构造函数接收依赖，数据层不引用页面、`BuildContext` 或路由。只有协调多个仓库或复用复杂规则时才在 `lib/domain/` 提取用例，避免仓库相互调用。

## M2 本地库

- [LibraryViewModel](../lib/ui/features/packages/library_view_model.dart) 通过 `localRepositories` 注入仓库，发布共享批次状态，打开新页面不会重复执行导入。文件选择和拖入共用同一队列。最后一批进度和重试路径只存在内存中。
- [PackageRepository](../lib/data/repositories/packages/package_repository.dart) 按文件串行复制和计算 SHA-256，校验成功后登记。取消时中止复制，已进入后台解析或验签的文件结束后丢弃结果。成功项不回滚。
- [PackageReader](../lib/data/services/packages/package_reader.dart) 在独立 isolate 检查 ZIP 结构、CRC、Android 二进制清单和 iOS 主包 plist。最多 60,000 个条目、6 GiB 展开体积，清单上限 4 MiB，Android 资源表上限 64 MiB。Android 图标按清单资源 ID 优先读取较高密度的小型 PNG 或 WebP 位图。小米预检可在独立 isolate 转换为 512×512 PNG。仅有矢量或自适应 XML 时需手动选图。签名结构检测不代表已验签。已知未签名、结构不明、验签失败的包无法新入库。
- [PackageStore](../lib/data/services/database/package_store.dart) 使用独占锁避免并发写入。SQLite 保存应用、标识映射、包元数据及全局规则，副本位置由摘要推导。先写临时文件和索引，再重命名为副本并标记可用。重启时清除半成品，按文件存在性及长度修复索引，不删除未登记的完整副本。
- [清理规则](../lib/data/repositories/packages/retention.dart) 按平台与完整标识分组。版本名相同的渠道包合并计数，Android 按组内最大版本码排序，iOS 按数字段排序。边界并列或排序不可靠时保留。启动、导入和确认后检查自动规则。手动操作先预览，删除成功才统计空间。
- M3 用本地应用 ID 与 `Identity(platform, identifier)` 对接商店，不能用显示名称匹配。任务通过 SHA-256 引用唯一包记录。`retain(hash)` 只在进程内有效，使用结束后释放。M4 草稿将引用写入 SQLite，M5 持久化任务也须在自动清理前恢复引用。

## M3 渠道账号与应用绑定

[账号备份](../lib/data/services/credentials/account_backup.dart) 使用 `APBK`、版本字节 1、16 字节随机盐和 12 字节随机 nonce 组成 33 字节认证头，后接 AES-256-GCM 加密的 UTF-8 JSON 与 16 字节标签。Argon2id v1.3 固定 64 MiB、3 次、4 通道。文件上限 16 MiB。凭证和绑定只在认证通过后解析。

[导入预览](../lib/data/repositories/accounts/account_transfer.dart) 按商店、账号类型和完整凭证匹配，不覆盖已有绑定。新增凭证先登记清理并读回，随后在同一 SQLite 事务中复核快照、写入账号和绑定、撤销清理登记。中断后只清理未被引用的凭证。v10 新增 `pending_bindings`，按本机账号、平台和完整包标识暂存。恢复时核对当前凭证及归属，写入待核验绑定并清理暂存。删除账号同步清除其暂存记录。


- [localRepositories](../lib/app/local_repositories.dart) 统一创建安装包、账号、发布仓库和队列，共用本地库独占锁与 SQLite 连接。由会话创建同一个商店访问服务并注入账号仓库、发布仓库和队列。关闭时先停止调度，关闭全部商店客户端并清空令牌，再等待导入清理临时文件，最后释放数据库和锁。[数据库迁移](../lib/data/services/database/library_migrations.dart)统一协调建表和版本升级。账号存储维护 `accounts`、`bindings` 和 `credential_cleanup`，保留原有应用、安装包和规则。
- [AccountRepository](../lib/data/repositories/accounts/account_repository.dart) 按商店、平台和完整包标识限制唯一绑定。每次写入前复核账号版本和标识归属。账号停用或替换凭证会清除匹配状态。应用宝的凭证限定一个应用 ID。
- 账号默认不联网。确认所选账号后授权查询，全部核验通过才在同一事务保存绑定。已授权且匹配的配置可自动复核。查询失败时保留原绑定。
- [DeviceVault](../lib/data/services/credentials/credential_vault.dart) 在 Windows 上用当前用户的 DPAPI 分文件保护凭证，在 macOS 上通过 flutter_secure_storage 访问钥匙串。SQLite 保存随机引用和可见元数据。更新凭证先登记清理项，写入新凭证并读回核对，再在事务内切换引用并登记旧凭证清理项。
- 删除账号前逐条或批量选择迁移或解绑。仅允许同商店且可用的目标账号。预览后再次核对并在同一事务中写入，任一失败则全部回滚。提交后才清理凭证，失败时保留待清理状态，启动时只重试清理。迁移仅修改本地绑定。

### 删除应用与历史记录

v11 在 `retired_apps` 记录停用的应用 ID。仅旧版合并的记录有 `successor`，任务加载时按原应用 ID 核验发布确认快照，再按 `successor` 展示历史记录和修复驳回。

v12 新增 `release_batches.hidden`，升级时已有批次全部可见，包括旧版删除应用时保留的历史。新版删除应用会按当前归属在同一事务中隐藏相关批次。单独删除发布记录时仅隐藏选中的批次。列表、待办、通知和详情只读取可见批次。修复草稿、重提关联、重复提交检查和应用删除校验仍读取完整历史。

删除应用时释放标识，保留历史所需的应用和文件索引，提交后才删除缓存副本。单包删除、移除平台和删除应用使用同一份 `removed_packages` 清单，启动时重试清理占用的文件。仍在登记的包标识保留签名身份比对依据，重新导入同一文件会取消删除标记。删除前检查未结束的任务和审核，拒绝未保存的编辑，完成后清除旧页面缓存。

## M4 发布草稿与确认

[预检规则](../lib/data/repositories/publishing/preflight.dart)负责逐目标校验、线上资料核对、风险与指纹。[发布仓库](../lib/data/repositories/publishing/publish_repository.dart)在确认前重新预检，并在同一事务中记录确认、创建队列任务和清空草稿。事务提交后才通知队列。

- [PublishViewModel](../lib/ui/features/publish/publish_view_model.dart) 按应用 ID 注入。选包和策略修改立即写入，文案合并 300 毫秒内的输入。保存失败保留内容供重试，离开页面废弃迟到的预检结果。根会话在退出前检查所有打开的草稿，写入失败时阻止退出并定位到相应应用。继承的文案存为 `null`，显式清空保留空字符串。
- [DraftStore](../lib/data/services/database/draft_store.dart) 为每个应用保存一份草稿，写入时检查修订号。保留账号和绑定 ID，删除或改绑不能自动修改草稿目标。
- v8 记录安装包组合与发布方式的独立设置。旧草稿和驳回修复目标默认保留两个字段。草稿按平台及包标识分组，保存本次渠道范围，临时移出不解绑。应用时重新读取绑定和副本，按字段保留独立选择，一次保存。恢复跟随须核对新值。
- [发布模型](../lib/data/models/publishing.dart) 按商店和完整标识区分目标。导入时从 APK 原生库路径识别 ARM 架构，旧缓存打开草稿时补读。双包分别存储 32 位和 64 位文件摘要。缓存预览和实际清理同时保护已保存草稿、未写入的编辑和进程内引用。写入失败时，新旧选包均保留到重试成功。
- [PublishRepository](../lib/data/repositories/publishing/publish_repository.dart) 预检按摘要去重，重读文件，复核摘要、标识、版本和签名。检查授权、绑定、选包组合、动作及最终说明。仅上传遇到强制提审的目标时阻止整批确认。商店资料按本次手填、商店返回、本地最近一次有效确认的顺序逐字段选择。自动值不会写回草稿。历史来自同一账号修订号和绑定下的真实确认快照，暂存后提审使用追加确认的资料。
- [确认页](../lib/ui/features/publish/preflight_panel.dart) 逐渠道展示预检结果。全部通过才可确认，版本差异、验签风险和新提取的小米图标分别确认。提交时重新预检，核对结果和草稿修订号。按应用和修订号唯一写入 `mock_confirmations`，同时移除本次确认的目标。复核失败不创建批次，写入失败则全部回滚。
- [发布规则](../lib/data/models/publishing.dart) 定义文案限制、资料字段与上线方式，只有 Apple 支持手动放行。[目标选项](../lib/ui/features/publish/target_options.dart)与预检共用这些规则，[渠道服务](../lib/data/services/stores/validation.dart)校验请求字段。架构识别依据目录名称，不能证明设备兼容性。

## M5 发布任务

[批次版本](../lib/data/services/database/batch_versions.dart)通过独立的只读连接异步查询已展示的批次。每个库缓存最近加载的八页，合并相同页面的并发请求。读取失败可重试，确认快照或批次发生变更时清空缓存。

- [TaskStore](../lib/data/services/database/task_store.dart) 在本地库迁移事务中创建任务表，迁移成功后才执行启动清理。确认快照、批次、目标、文件和草稿更新同事务提交。旧确认未关联批次，永不执行。读取任务时复核确认记录中的渠道、应用标识、远端 ID 和文件摘要，拒绝异常文件长度及进度。草稿、运行中引用和未结束任务共同保护缓存，取消后仍待核实的文件继续保留。未结束任务同时按文件索引和确认记录保护副本。
- [ReleaseQueue](../lib/data/repositories/releases/release_queue.dart) 跨批次按入队顺序调度。默认并发 3 个目标，同账号串行，双包顺序传输。调整上限只影响补位。批次和目标分别保存暂停状态，异步核验完成时按修订号丢弃过期结果。
- 重启时复核缓存摘要、版本、账号修订号、绑定和已有文件回执。暂存不自动追加提审，过期须明确确认重传。结果不明时只查询。
- [任务页](../lib/ui/features/releases/queue_list.dart) 通过共享队列读取批次摘要，只解析当前页版本，详情按批次 ID 加载。确认记录无法解析时，列表标记版本异常，详情页不提供操作。应用管理优先列出待处理批次，应用详情按本地应用 ID 过滤。设置与任务共用数据库。日志只写操作摘要，不存凭证、文件路径和原始响应。

## M6 真实渠道与恢复

[StoreClient](../lib/data/services/stores/store_client.dart) 统一网络访问、授权和写入前校验。[Android 入口](../lib/data/services/stores/android.dart) 分派查询、上传、提审和受理核实，[审核入口](../lib/data/services/stores/review_status.dart) 单独核实审核与上架状态。华为、荣耀、OPPO、vivo、应用宝和小米的协议与回执解释分别放在同一目录下的渠道文件。队列保留华为绑定等待、小米合并提审以及结果不明时只查询的调度规则。

- [PackageStore](../lib/data/services/database/package_store.dart) 独占打开本地库。仅从 v9 以前的库升级时在任务调度前清除旧模拟账号、绑定、草稿、确认及关联任务和审核记录。沿用既有表名 `mock_confirmations`，真实确认和关联批次必须保留。加载任务时复核环境与应用 ID。
- 按摘要汇总草稿、历史快照及全部任务引用，只清理有模拟引用且无真实引用的缓存副本。待清理摘要与数据库迁移同事务提交，校验失败回滚。提交后才删文件，遇到占用则下次启动复核后重试，重新导入会撤销清理。升级当次跳过普通自动清理。回退须恢复整库，见 [README](../README.md)。
- [StoreAccess](../lib/data/services/stores/store_client.dart) 只为已授权的账号从凭证库读取配置。同一账号和修订号共用内存令牌。只读查询返回的匹配证据限当前会话使用，手填信息不能直接转成真实授权。禁用或改绑会阻止后续写入。
- [真实预检](../lib/data/repositories/publishing/publish_repository.dart) 固定商店版本与资料指纹、账号修订号、文件摘要、动作和风险选择。确认时重查，入队时按商店、完整标识或远端 ID 查重。仅上传后追加提审须在同一事务写入独立确认和新动作。
- 预约是单独的发布方式。草稿和确认记录在 `extras` 中保存北京时间与对应的条件核实记录。时间变更或驳回修复需要重新核实。客户端在提审前和各次写入前校验时效，由渠道适配器转换时间。队列重试与审核回查时间相互独立。旧记录不附加预约。详见[七渠道验收清单](channel-acceptance.md)。
- 远程包经 HTTPS 直链流式写入导入暂存区，校验后沿用本地包归属、签名与内容摘要检查。缓存只保存文件副本，任务不能凭链接重新下载。
- [真实队列](../lib/data/repositories/releases/live_queue.dart) 复用调度器与副本保护。文件按流读取，进度表示本机传输量。网络请求不跨 SQLite 事务。每次操作先记意图和尝试号，保存可核查的构建、版本和申请标识。华为关联后等候两分钟，Apple 构建处理和 OPPO 异步任务让出并发名额。
- 进程中断后，写入结果不明的任务只查询。暂停和取消均无法撤回远端写入。无可验证范围时不自动续传，人工核对须匹配包标识与构建号。对无法自动核实的临时回执，重启后逐个核对，明确过期并再次确认后才重传相应文件。
- 新增渠道先在[合成传输](../test/data/fixtures/live_fixture.dart)补充样例，再扩展[离线用例](../test/data/repositories/releases/live_store_test.dart)。禁止把调试令牌、预签名地址和商店原始响应写入 SQLite 或日志。生产环境尚待逐账号联调。

## M7 审核与上架

- [TaskStore](../lib/data/services/database/task_store.dart) 在 v7 升级事务中创建 `reviews`，每个已提审任务一行，并给草稿目标增加 `origin`。历史真实受理记录不主动查询，首次核实后按新规则调度。新受理与建跟踪记录同事务完成，上传队列终态仍为 `submitted`。
- [ReviewQueue](../lib/data/repositories/releases/review_queue.dart) 复用桌面会话时钟和账号互斥。首次查询约 15 秒后进行，审核中约 15 分钟，等待分发或放行结果约 5 分钟，待开发者放行约 1 小时，按任务错峰。失败从 1 分钟起退避，遵守更长的 Retry-After。重复刷新共用同一请求。小米、已结束、人工记录及冲突不主动轮询。
- [状态查询](../lib/data/services/stores/review_status.dart) 只用确认快照及已保存的远端标识，不依赖本机安装包。账号或绑定发生变化时丢弃迟到结果。查询错误与业务状态分开保存。操作记录只追加，人工记录须匹配版本和全部构建号。接口与人工在架分别计数。
- [审核面板](../lib/ui/features/releases/review_panel.dart) 按单目标重新查询并显示确认信息。真实放行仅限手动模式 Apple，确认后复核修订号、申请、版本、构建及商店状态。发送前先用修订号及空意图条件抢占唯一一次写入。请求超时或进程中断只查不发，超过一天提示后台核对。放行回执与在架证据独立保存。
- [驳回修复](../lib/data/repositories/publishing/publish_repository.dart) 按草稿与审核修订号合并目标，保护未保存编辑。新建发布和带回草稿共用[历史匹配](../lib/data/services/database/task_store.dart)，预检及入队核对未决任务、账号版本、绑定、应用、渠道和每个架构的构建号。仅最近一次提交被驳回时允许同号重提，确认记录保留原任务及审核修订号。Android 仍检查在架版本，iOS 复核原 IPA 和已绑定的有效构建。新任务以 `repairOf` 关联旧任务。仅按版本码查审时，未观察到新一轮审核就返回驳回，先标为待核实。
- 批次先判断待办，再判断上传和审核是否都已结束。关联的新任务进入 `submitted` 后，原驳回退出待办并链接到新批次。人工驳回也可单独记录 `rejectionClosed`。两种操作都保留原审核证据，停止旧任务刷新。接口无法确认结果时保留人工记录，明确矛盾时仍需核实。

## Riverpod 与导航

- 使用[手写 Provider](https://riverpod.dev/docs/concepts/about_code_generation)组装依赖。共享同步状态使用 `Notifier`，异步加载使用 `AsyncNotifier`。焦点、滚动和展开项由组件管理。
- 构建界面时用 `ref.watch` 观察状态，事件回调用 `ref.read(...notifier)` 调用命令。异步操作分别展示等待、成功、空结果和失败。操作完成时核对当前账号和任务，丢弃过期结果。
- 页面级订阅随页面释放，使用 `ref.onDispose` 关闭拥有的连接或订阅。跨页面上传由应用级仓库持有，页面通过任务 ID 订阅进度。离开页面不取消上传。重启时按持久化记录核对回执。
- 新路由集中注册在 `app/router.dart`。传递稳定 ID，目标页面重新查询并校验归属。不要把凭证、文件路径或完整业务对象写入 URL。

## 发布与错误恢复

具体渠道以[多商店调研与验证计划](store-research.md)为依据。接入前要用授权的测试账号核对实际能力。

1. **导入时校验。** 检查文件格式、签名、应用标识和版本与渠道绑定是否匹配。拒绝无法确认的输入，不执行包内程序。
2. **确认后再执行。** 按渠道列出账号、目标应用、版本、轨道和动作。明确区分上传、提审与上线。上传会触发提审时单独提示并取得确认。
3. **防止重复提交。** 按账号、应用、渠道、版本和动作识别同一任务。执行中阻止重复触发。禁止在组件构建、路由重定向、Provider 初始化或[自动重试](https://riverpod.dev/docs/concepts2/retry)中发起发布。
4. **按渠道恢复。** 区分校验失败、授权失效、网络中断和商店拒绝。超时后先查回执，结果不明时标记“待核实”。只重试已确认失败且可重试的渠道。保留已成功渠道的结果。

凭证由系统安全存储保管，按账号隔离。日志只记录必要的任务标识、渠道、阶段和脱敏错误码。禁止记录令牌、请求头、完整响应或本地绝对路径。测试使用合成数据和替身，提交前检查 Git 差异与截图。

## 本地验证

首次使用或依赖变化后执行 `flutter pub get`，提交前在根目录运行 `dart run tool/check.dart`。[脚本](../tool/check.dart)依次执行以下命令，在第一处失败时返回非零退出码。

```sh
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze --no-pub --fatal-infos
flutter test --no-pub
```

[分析配置](../analysis_options.yaml)启用 `flutter_lints`、严格转换、严格类型推断和严格泛型检查。先补全类型或校验外部输入。确需忽略误报时限制到具体位置并说明原因。格式修复用 `dart format lib test tool`。原生构建按 [README](../README.md) 在对应宿主执行。

- [应用测试](../test/app/app_test.dart)通过独立的 `ProviderScope` 覆盖路由，检查替换结果、主题切换和展开状态。新增业务测试可用独立容器注入假仓库，验证失败、重复操作和账号切换。
- [应用管理测试](../test/ui/features/home/home_page_test.dart)覆盖空列表、指南入口、键盘导航和窄窗布局。[指南测试](../test/ui/features/guide/guide_page_test.dart)覆盖鼠标、Tab、回车和深色窄窗口。复用 Forui 与 `context.theme`，保留可见焦点、文字换行和滚动能力。
- [脚本测试](../test/tool/check_test.dart)在临时目录制造格式问题，验证提前退出和源文件不变。

### 目录迁移后的复查

- 在仓库根目录用 `git status --short -u` 核对未跟踪的文件，再用 `git ls-files -oi --exclude-standard -- lib test tool` 排查被忽略的源码，尤其是 `services/credentials/`。该目录只对生产和测试路径下的 Dart 源码开放，真实凭证留在系统凭证库。
- 核对 [桌面会话](../lib/app/local_repositories.dart)创建商店访问服务。数据库目录不依赖商店协议。用[会话测试](../test/app/local_repositories_test.dart)和[商店替身测试](../test/data/repositories/releases/live_store_test.dart)验证关闭、重开和连接释放。
- 移动 [Windows 更新实现](../lib/data/services/updates/windows_update.dart)时同步检查[安装器验收脚本](../tool/acceptance/installer.ps1)中的源码路径。脚本会读取该模块，并比对应用和签名脚本的证书指纹。
- 用 `flutter test --no-pub tool/acceptance/history.dart` 比较摘要与完整记录。用 [Windows 验收流程](m9-acceptance.md)验证合成数据库升级、重启和整库恢复。两项验收均从 [fixtures](../test/data/fixtures/) 读取合成样本。

本轮目录迁移以 `e38cfd2` 为代码基线。176 项测试通过，65 个生产文件组成 56 个可达 Dart 库，未发现循环导入。Windows x64 Debug、Release 和三轮 1 GiB 合成大包验收通过。桌面目录构建的 `app.so` 含本机路径，验收脚本拒绝打包。从 Git 导出源码到独立目录重建后，空库、v5–v8 升级与重启、整库恢复、合成 APK 验签和跨进程凭证读写通过。本轮只验证未签名的本地构建，未进行正式发行或真实商店操作。

## 历史验收记录

以下为旧版本实测记录，不代表当前版本提供相同功能。

### M2 验收记录

- Windows x64 已通过 Debug 和 Release 构建。用合成样本执行 `flutter test test/data` 验证解析、分组、冲突、重启恢复和清理失败。用 `flutter test test/ui/features/packages` 验证拖放回调、首次确认、规则预览和手动清理。该测试注入临时库，不打开真实文件选择器。
- 本次 Windows Flutter 测试进程导入 128 MiB 合成 IPA 耗时约 1.6 秒，每 20 毫秒采样的进程 RSS 从 217 MiB 升至 241 MiB，复制中取消约 4 毫秒生效。单次本地测量仅供参考。
- 待验证项包括 macOS 构建及沙箱授权、两端系统文件对话框与原生拖放、真实授权签名样本、apksigner 与 codesign 的实际验签。Windows 上 IPA 仅检测结构。真实商店操作不属于 M2。

### M3 验收记录

- [仓库测试](../test/data/repositories/accounts/account_repository_test.dart) 覆盖七渠道六种查询情景、升级回滚、密钥轮换、过期查询、批量迁移中途失败和清理重试。Windows 使用临时目录和合成凭证验证 DPAPI 读写及损坏隔离。
- [账号交互测试](../test/ui/features/accounts/accounts_page_test.dart) 覆盖键盘、深色窄窗、密钥遮蔽、确认和迁移。[导入流程测试](../test/ui/features/packages/import_panel_test.dart) 从拖放 APK 走到绑定、清理副本和重新打开本地库，检查绑定仍存在。
- Windows x64 已通过 Debug 和 Release 构建。macOS 构建和钥匙串、Windows 跨系统用户隔离、真实商店认证与查询尚未实测。

### M4 验收记录

- [数据测试](../test/data/repositories/publishing/publish_repository_test.dart)覆盖七个模拟目标只交接四个、双包校验、旧库迁移失败回滚、账号变化、同大小副本替换、文案覆盖、缓存保护与确认写入失败。
- [操作测试](../test/ui/features/publish/publish_page_test.dart)覆盖两个应用独立保存、写入失败重试、重复确认、窄窗深色模式和模拟流程不访问凭证。测试均使用临时库与合成样本。
- Windows x64 Debug、Release 构建通过。在独立数据目录解压启动，验证全新库和 M3 发布版创建的库升级到版本 4 后的应用与账号记录。macOS 构建、真实商店账号与接口尚未验证。

### M5 验收记录

- [队列测试](../test/data/repositories/releases/release_queue_test.dart)覆盖第二个目标写入失败整批回滚、同账号互斥、调整并发、独立暂停与取消、限流、重启和回执丢失。[组件测试](../test/ui/features/releases/batch_page_test.dart)覆盖跨页面查看部分成功、暂存后提审和只取消失败目标。
- 七渠道模拟中，Apple 上传 1 次，构建完成后单独确认提审 1 次。华为上传 1 次，荣耀首次中断后共尝试 2 次。小米仅上传时 0 次，双包模式各上传 1 次后提审 1 次。OPPO 复用 1 次上传的结果，vivo 确认过期重传后共上传 2 次。应用宝上传和提审各 1 次，重启核实不重发。
- Windows x64 Debug 和 Release 已构建。解压版使用独立目录验证新库、M4 升级、保留旧确认及暂停状态、自动恢复和受理次数。macOS 构建及真实商店联调尚未验证。

### M6 验收记录

- Windows 本地格式、严格分析、Dart MCP 分析和 108 项测试通过。保留 74 项基线，新增 34 项。真实接口均注入 HTTP 替身。覆盖鉴权或权限失败、限流、损坏回执、撤权后迟到响应、四渠道双包、混合批次、未知结果恢复、切换环境和 64 MiB 合成文件按需读取。
- Debug 调试进程使用隔离目录，热重载成功。Release 压缩包解压后验证空库启动和合成 v5 库升级，复启后华为暂停状态保留，应用宝模拟请求累计仍为两次。SQLite 完整性和外键检查通过。
- 通过深色窄窗、浅色桌面和键盘用例。macOS 已配置出站权限，构建、签名、钥匙串及沙箱网络未在 Mac 上验证。七家商店联调状态见[渠道表](store-research.md#m6-接口验收)。

### M7 验收记录

- `dart run tool/check.dart` 完成格式检查、严格分析和 138 项测试。相对 M6 新增 30 项。Dart MCP 静态分析、Windows x64 Debug 热重载和运行时检查通过。
- [审核测试](../test/data/repositories/releases/review_queue_test.dart)覆盖版本错配、双包单侧证据、限流和退避、撤权、放行并发及回执丢失、修复草稿和失败回滚。[四目标组件测试](../test/ui/features/releases/review_panel_test.dart)覆盖明暗主题、320 像素窄窗、键盘焦点、模拟放行、人工记录和驳回修复。
- 从 Windows x64 Release 压缩包解压至隔离目录，验证空库、合成 v5、合成 v6 升级及再次启动。四次退出码均为 0，SQLite 完整性和外键检查通过。暂停任务保留，应用宝模拟调用累计保持两次，审核记录一条。
- 未使用真实商店账号，未在 macOS 构建或验证。逐渠道联调项见[审核与上架](store-research.md#m7-审核与上架)。

## 重构与界面验收

以下工具供本地开发使用，统一检查只依赖 Dart 和 Flutter。项目的 [Dart MCP](../.codex/config.toml) 可执行静态分析，未连接时使用上述 CLI 命令。按任务使用 `.agents/skills/` 中的技能，不批量格式化第三方示例。

**[Graphify](https://github.com/Graphify-Labs/graphify)** 在结构调整前后分别运行对应命令。只扫描 `lib/`，图和缓存统一输出到已忽略的 `build/graphify/`，避免在源码目录生成报告。

```sh
graphify extract lib --code-only --no-gitignore --out build/graphify/before
graphify extract lib --code-only --no-gitignore --out build/graphify/after
```

对照 Dart 导入检查依赖方向。当前路径是 `main → app → router → home`，主题由 `app` 引用。静态图无法证明 Provider 覆盖、路由回调和资源释放正确，需结合源码与测试判断。

**[Ponytail](https://github.com/DietrichGebert/ponytail)** 在 full 模式下逐项核对调用者、依赖、测试和配置。优先复用现有组件。引入新抽象时说明它解决的实际问题并补充行为测试。

**[Impeccable](https://impeccable.style/docs/)** 对比真实 Flutter 渲染结果。检查明暗主题下的文字对比、间距和焦点，使用键盘展开说明，在 320 × 240 窗口滚动到末项。发布界面优先保证包名、渠道和动作可核对。工具不可用时，人工核对导入、调用者和相同场景的截图。
