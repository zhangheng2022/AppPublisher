# AppPublisher 多商店发布接口调研与验证计划

2026-12-25 · Windows / macOS · Flutter + Dart · 已签名安装包

**建议立项，先做已有应用的版本更新。** 一次选包可以分发到多家商店，但确认按钮必须说明每个渠道会发生什么。实际可承诺的是批量执行已确认的动作、分别报告结果。商店独立审核，无法保证同时上线，也无法保证全部撤回。

本次阅读了商店官方接口及后台帮助，核对了 Apple OpenAPI 4.6.1、Google Android Publisher v3 Discovery（revision 20261216）和一个 Dart 解析库的源码。下文的能力是文档结论，排期与产品行为是建议。真实账号验证仅覆盖 Apple 只读查询，没有上传、提审或发布任何应用。

## 三阶段改进后的联调

见[最新官方 API 复核](store-api-audit.md)和[七渠道验收清单](channel-acceptance.md)。下文保留早期调研背景。新版本区分文件送达、提审受理、审核结论和实际在架。

## M7 审核与上架

[状态映射](../lib/data/services/stores/review_status.dart)与[合成回包](../test/data/fixtures/review_fixture.dart)对应下表。字段组合用于离线验证，真实账号权限、状态码含义及返回字段仍须逐渠道联调。只读查询不能代替用户确认。表中的版本码 25 是测试数据。

| 渠道 | 判定在架所用样例 | 限制及待验证项 |
| --- | --- | --- |
| [Apple](https://developer.apple.com/documentation/appstoreconnectapi/review-submissions) | 应用、iOS 版本、构建和审核条目匹配，版本为 `READY_FOR_DISTRIBUTION`，至少一个可售地区返回 `AVAILABLE` | 仅手动模式且条目通过、版本待开发者放行时开放[单目标请求](https://developer.apple.com/documentation/appstoreconnectapi/app-store-version-release-requests)。需验证角色权限和地区分发延迟 |
| [华为](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-app-info-query-0000001158365045/) | 包名查到唯一应用，`releaseState=0` 且 `onShelfVersionCode=25` | 须区分待审版本与旧在架版本，核对驳回原因字段 |
| [荣耀](https://developer.honor.com/cn/doc/guides/101359) | 当前申请 ID、应用及包名一致，`auditResult=1`，申请及详情版本均为 25 | 按已保存的申请 ID 查询审核意见，当前申请改变时不得认领其在架结果。须核实详情中在架版本字段及授权 |
| [小米](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1134) | 仅当包名和在架字段 `onlineVersionCode` 均匹配本次全部构建时确认 | 允许手动刷新，缺少证据时到后台核实，保留人工更正历史 |
| [OPPO](https://open.oppomobile.com/documentation/page/info?id=11001) | 更新任务成功，详情包名一致、版本码 25、`audit_status=111`，无待更新标识 | 仅异步任务成功不能证明在架。需核对审核组合状态 |
| [vivo](https://dev.vivo.com.cn/documentCenter/doc/346) | 包名及版本码匹配，`status=3` 且 `saleStatus=1` | 核对上架范围和双包版本依据，单侧匹配不计入在架 |
| [应用宝](https://wikinew.open.qq.com/index.html#/iwiki/4015262492) | 账号应用 ID、包名及详情版本匹配，更新状态 `audit_status=3`，若带版本码须一致 | 需复核更新状态与在架版本归属，驳回结果必须能归属本次构建 |

[审核队列测试](../test/data/repositories/releases/review_queue_test.dart)逐个模拟六家可查询渠道的成功、无权限、未知状态、错误版本和损坏回包。小米验证主动刷新及人工更正历史。联调时按渠道记录账号角色、脱敏版本、查询时间、后台实际状态与接口差异，先用只读请求比对。真实放行须单独明确授权，不保留密钥、签名地址和原始回包。

## M6 接口验收

2026-12-28 核对。下表针对 [M6 请求实现](../lib/data/services/stores/) 和 [HTTP 离线测试](../test/data/repositories/releases/live_store_test.dart)。离线通过表示使用合成账号及安装包执行了请求编码、传输和响应解析，传输层返回预设数据。测试无法证明平台接受实际凭证、签名、资料和文件。后文涉及其他平台的内容仍属调研。

Apple 真实只读查询中，按 Bundle ID 查询可能返回相似应用，须逐条核对完整标识。多个历史版本可能同时处于 `READY_FOR_DISTRIBUTION`。客户端读取全部分页，核对平台和状态后按数字比较版本号。若最高版本不唯一或出现无法比较的版本号，停止核验。查询审核项目和草稿不会触发提交或放行。

| 渠道与依据 | 离线通过 | 限制与待联调项 |
| --- | --- | --- |
| [Apple 构建](https://developer.apple.com/videos/play/wwdc2025/324/?time=410) · [审核](https://developer.apple.com/documentation/appstoreconnectapi/review-submissions) | 团队 ES256、数字 App ID、分段 PUT、构建有效后创建版本、更新主语言、核对审核项目再提交。另测手动放行请求和确认拦截 | 已有版本草稿、其他审核项目或分页不完整时停止。个人密钥和团队角色需实测。M7 已接入放行确认 |
| [华为 Android](https://developer.huawei.com/consumer/cn/doc/appgallery-connect-guides/agcapi-updateapp-0000001111845352/) · [提审](https://developer.huawei.com/consumer/cn/doc/AppGallery-connect-References/agcapi-app-submit-0000001158245061/) | 客户端令牌、按包名查询、OBS 直传。仅上传停在文件回执。提审先关联文件，等两分钟再核对版本、语言资料和待发布状态，重启不重复关联 | 当前仅接入中国区 Connect API 的 APK 路径，需核实区域、角色、异步解析字段与时间 |
| [荣耀](https://developer.honor.com/cn/doc/guides/101359) | 令牌、应用及当前发布记录查询、按文件申请地址、上传、关联、更新语言、提审并记录申请 ID。模拟传输中断后不送审 | 中国区、单 APK。需核对真实资料完整性、文件绑定及审核状态枚举 |
| [小米](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1134) | RSA 加密签名字段、查询、图标与单包或双包一次推送。仅上传时零次推送，丢失回执转人工 | 无独立上传停点。未确认可用的精确审核回查接口，需核对公钥格式、图标及更新资料 |
| [OPPO 更新](https://open.oppomobile.com/documentation/page/info?id=10999) · [任务](https://open.oppomobile.com/documentation/page/info?id=11001) | 客户端令牌、签名、资料查询、文件上传、更新和异步任务查询。任务失败不会再次更新 | 需核对 API 权限、素材地址及分类。测试说明需单独填写，不自动复制可能含密码的后台说明 |
| [vivo 上传](https://dev.vivo.com.cn/documentCenter/doc/332) · [更新](https://dev.vivo.com.cn/documentCenter/doc/343) | 签名、包名、版本码、MD5 和流水号核对、暂存后补资料提审、重启核实及过期重传 | 已验证双包流水号分别引用，分包真实资格和各文件流水号有效期待核实 |
| [应用宝](https://wikinew.open.qq.com/index.html#/iwiki/4015262492) | 限定主账号及应用 ID、签名、详情和更新状态查询、COS 直传、更新，响应损坏后只查询 | 需核对主账号授权、架构映射和审核状态的版本归属。无确切依据时保持待核实 |

仅 Apple 开放选择审核后手动上架。安卓渠道须明确选择自动上架才可提审。小米、OPPO、vivo、应用宝均已离线验证双包请求，仍需验证实际账号的双包权限、架构和版本规则。上传地址限定 HTTPS 和已列出的商店域名，遇到未知域名时先核对官方配置。支持查询已知版本或任务的状态，不承诺按字节断点续传。缺少可验证回执时必须到后台核查。

有授权后先查询现有应用及线上版本。然后按账号和目标分别批准仅上传、提审和放行。小米须使用获准直接送审的版本。每次联调按操作记录日期、平台、脱敏结果及限制，勿保存真实请求体或完整响应。

## 1. 首版应该怎样用

一次性为每个产品绑定组织、商店账号、商店应用 ID、包标识和目标轨道或地区。日常发版拖入多个文件，填一份更新说明，核对每行的文件、账号、动作和上线方式，再点一次确认。缺少渠道必填字段时只拦截该渠道，禁止静默漏发。

以同一产品的五个目标为例，以下是预期的确认页，均为示例数据。

| 目标 | 选中的包 | 本次动作 | 点确认后可能看到的结果 |
|---|---|---|---|
| App Store Connect | ios.ipa | 只上传构建 | Apple 处理中，稍后确认构建可用 |
| Google Play | play.aab | 保存指定轨道草稿 | 先排查控制台待审变更，单独确认提交 edit |
| 华为 Android | huawei.apk | 上传并关联版本 | 已修改待发布版本，尚未提交审核 |
| 荣耀 | common.apk | 上传、关联并提审 | 已送审，等待审核结果 |
| 小米 | common.apk | 推送更新并进入审核 | 已受理，需到商店后台核对结果 |

**默认只选可独立完成的上传。** 文件暂存、修改草稿、提交审核、审核通过后自动上线分别标注。会触发提审或影响现有审核的渠道默认不勾选。确认时汇总“仅上传 1 家、写入草稿 2 家、提审 2 家”，列出自动上线的商店和时间。选择“仅上传”时不执行小米推送，也不替用户提交 Play edit。

## 2. 渠道能力总表

这里把华为 Android 与原生鸿蒙分开，共 11 条有官方文档依据的发布路径。下表的停点指调用流程可停留的位置。仅返回文件流水号的商店，不能据此承诺用户隔天能从后台继续编辑。

| 商店或路径 | 文件 | 账号或应用前提 | 提审前能停在哪 | 审核结果如何确认 |
|---|---|---|---|---|
| [Apple](https://developer.apple.com/videos/play/wwdc2025/324/) | IPA | 已有 App 记录、API 权限 | 构建处理完成 | 查询提交记录和版本状态 |
| [Google Play](https://developers.google.com/android-publisher/tracks) | AAB 为主，旧应用按资格用 APK | 已在控制台初始化，具备目标轨道权限 | 临时 edit，持久草稿需 commit | 按轨道查询 release 生命周期 |
| [华为 Android](https://developer.huawei.com/consumer/cn/doc/appgallery-connect-guides/agcapi-updateapp-0000001111845352/) | APK，符合条件的 AAB | 已上架，具备 Connect API 权限 | 文件上传、关联后等解析 | 查询应用状态并核对版本 |
| [华为 HarmonyOS](https://developer.huawei.com/consumer/cn/doc/app/agc-help-publish-api-guide-0000002271134665) | APP | 对应的鸿蒙应用与授权 | 关联软件包、等待编译等检查 | 查应用与软件包状态 |
| [荣耀](https://developer.honor.com/cn/doc/guides/101359) | APK | 已建安卓应用、申请 API 密钥 | 暂存后可独立绑定文件 | 按申请查询，建议每 3 小时一次 |
| [小米](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1134) | APK，支持双包 | 开放平台账号与自动发布凭证 | 更新推送会进入审核 | 官方 FAQ 明确未开放审核中或在架状态查询 |
| [OPPO](https://open.oppomobile.com/documentation/page/info?id=10998) | APK，支持多包 | 企业普通应用或合作游戏，预先建应用 | 上传文件取得平台 URL | 查询任务后另核对应用审核状态 |
| [vivo](https://dev.vivo.com.cn/documentCenter/doc/326) | APK，另有分包接口 | 账号开通 API 传包 | 文件流水号 | 查应用详情、审核和上架状态 |
| [腾讯应用宝](https://wikinew.open.qq.com/index.html#/iwiki/4015262492) | APK，支持区分架构 | 主账号、应用已上线 | COS 上传并保留流水号 | 查应用更新审核状态 |
| [魅族](https://open.flyme.cn/docs?id=333) | APK | 开发者中心创建客户端凭证 | 上传得到文件名 | 查版本列表、详情和状态字典 |
| [Samsung Galaxy Store](https://developer.samsung.com/galaxy-store/galaxy-store-developer-api/content-publish-api/user-guide-submit-an-update.html) | APK / AAB | 商业卖家资格、已售应用、API 授权 | 注册新版本并关联二进制 | 区分已售版本和更新版本 |

[360 手机开放平台](https://dev.360.cn/html/mobile/resources.html)、[百度移动应用平台](https://app.baidu.com/newapp/docs/新手指南/平台介绍/)、[阿里应用分发（豌豆荚）](https://open.9game.cn/)本轮未核实到面向普通开发者的完整公开更新接口。保留人工处理入口，等取得官方开放范围、调用说明和可测试账号后再评估。未找到公开资料不能证明平台没有合作接口。

## 3. Apple 与 Google 的关键区别

### Apple 可以从 Windows 发起上传

Apple 在 [WWDC25 第 6 分 50 秒起](https://developer.apple.com/videos/play/wwdc2025/324/?time=410)明确支持用任意平台及语言上传。通过公开 [OpenAPI 规范压缩包](https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip)查到以下步骤。

1. 用 App Store Connect 的数字 App ID 建立关联。向 `POST /v1/buildUploads` 提供 `cfBundleShortVersionString`、`cfBundleVersion`、`platform`。Bundle ID 用于核对身份，不能代替数字 ID。
2. `POST /v1/buildUploadFiles` 关联上一步 ID，提供文件名、字节数、资产类型和 UTI。规范明确列出 `com.apple.ipa`。逐条使用返回的 `uploadOperations`，按指定 URL、头、偏移和长度传输。大包可能多段。
3. `PATCH /v1/buildUploadFiles/{id}` 标记 `uploaded=true`。读取上传记录及错误，再核对 Build 的 `processingState`。文件送达、上传处理完成、构建达到 `VALID` 分别记录。若为 `INVALID`，保留错误供用户换包。
4. [选择构建](https://developer.apple.com/help/app-store-connect/manage-builds/choose-a-build-to-submit)、补版本资料、[送交 App Review](https://developer.apple.com/documentation/appstoreconnectapi/review-submissions)是后续动作。新上传的构建不会仅凭此次上传自动送交 App Store 审核。TestFlight 的测试组分发也要单独核对。

[API 授权](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api)由账号持有人申请。团队密钥要配置 Key ID、Issuer ID 和私钥，角色可限操作，范围覆盖团队所有 App。个人密钥继承用户的应用范围和角色，鉴权逻辑需区分。[Developer 可以上传](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)，[正式提审](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app)要求 Account Holder、Admin 或 App Manager。

Windows 只负责传输现成的发行包。Apple [自 2026-04-28 起的构建要求](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a/)涵盖 Xcode 26 及相应 SDK。导入包过旧或签名不合格时反馈原因，由构建方重新提供。首项验证应在没有 Xcode、Ruby 的 Windows 机器上，从 IPA 一直验证到后台出现对应的可用 Build，再在 macOS 重跑。

### Google Play 的草稿也需要一次有副作用的提交

- [Edits 使用前提](https://developers.google.com/android-publisher/edits)要求已有应用和初次上传，首次设置及必要声明由控制台完成。该页沿用 APK 旧表述，[新应用采用 AAB](https://developer.android.com/guide/app-bundle)。先按普通手机更新验证，其他设备规则单列。按[目标 API 政策](https://support.google.com/googleplay/android-developer/answer/11926878?hl=en)检查目标 SDK，避免把年度门槛写死。
- [配置 API](https://developers.google.com/android-publisher/getting_started)后，面向桌面用户优先使用[系统浏览器 OAuth 授权与 PKCE](https://developers.google.com/identity/protocols/oauth2/native-app)，只授予目标应用、轨道所需权限。发布给外部用户前核实 OAuth 同意屏幕及验证要求。[Google 密钥指南](https://docs.cloud.google.com/iam/docs/best-practices-for-managing-service-account-keys)明确不建议客户端应用采用服务账号。不要把一份服务账号 JSON 随客户端分发。
- 先查询目标轨道和版本。确认后创建 edit，读取过期时间，使用[可恢复上传](https://developers.google.com/android-publisher/upload)写入 bundle 或 APK，读取现有轨道内容，再按目标写入 `draft`、校验、提交。未提交的 edit 是临时资源。不能以新建 edit 作为无害的“连接测试”。
- **提交时显式传 `changesInReviewBehavior=ERROR_IF_IN_REVIEW`。** [commit 参考](https://developers.google.com/android-publisher/api-ref/rest/v3/edits/commit)及 [Discovery 定义](https://androidpublisher.googleapis.com/$discovery/rest?version=v3)都表明默认值会取消已有审核并重新提交。遇到冲突应停止。不要自动去掉该参数重试。另一个参数 `changesNotSentForReview` 在文档中描述的是遭拒后的情形，不能当作通用草稿保障。
- 上述保护只处理“已在审”。[Google 并发说明](https://developers.google.com/android-publisher/concurrency-considerations)还指出，提交可能把控制台里待送审的其他改动一起提交，控制台编辑也会让 API edit 失效。需单独提示并核对发布概览。无法确认干净时停在提交前，让用户选择放弃或核对后继续。
- 用 [applications.tracks.releases.list](https://developers.google.com/android-publisher/api-ref/rest/v3/applications.tracks.releases/list) 按轨道和产物匹配版本，读取[发布生命周期](https://developers.google.com/android-publisher/api-ref/rest/v3/applications.tracks.releases)。结果最多 20 条，排除过时版本。查不到时保留“待核实”。`PUBLISHED` 也可能处在分阶段发布中。
- [内部应用分享](https://developers.google.com/android-publisher/api-ref/rest/v3/internalappsharingartifacts)用于获取测试分享链接。[内部测试轨道通常可立即分发](https://support.google.com/googleplay/android-developer/answer/9859654?hl=en)，不能拿它模拟无副作用的草稿。

## 4. 国内商店的实际接入差异

### 华为 Android 与原生鸿蒙

先在开发者后台确认应用类型、区域、应用 ID 及授权。华为[服务端授权说明](https://developer.huawei.com/consumer/cn/doc/App/agc-help-connect-api-obtain-server-auth-0000002271134661/)列出 Service Account 和 API 客户端两种方式。按具体接口确认角色与授权方式，桌面端只使用开发者自己的授权，核实账号是否允许从其工作站发起请求。

- **Android** 按[升级应用版本](https://developer.huawei.com/consumer/cn/doc/appgallery-connect-guides/agcapi-updateapp-0000001111845352/)流程，获取上传地址、直传、[绑定应用文件](https://developer.huawei.com/consumer/en/doc/appgallery-connect-references/agcapi-app-file-info-0000001111685202/)，最后单独[提交审核](https://developer.huawei.com/consumer/cn/doc/AppGallery-connect-References/agcapi-app-submit-0000001158245061/)。AAB 还要核对应用签名服务、区域和包大小，不能照搬 Google Play 的限制。按[发布指南](https://developer.huawei.com/consumer/cn/doc/AppGallery-connect-Guides/agcapi-release_app-0000001111685460/)，有编译步骤时核对编译状态。遇到 [204144660](https://developer.huawei.com/consumer/cn/doc/app/agc-help-publish-api-errorcode-0000002271000673/) 时结合响应描述和后台状态区分解析、编译及配置问题，避免重传。
- **鸿蒙** 使用 [Publishing API 指南](https://developer.huawei.com/consumer/cn/doc/app/agc-help-publish-api-guide-0000002271134665)的 Upload Management 流程，再调用 [v3/app-package-info](https://developer.huawei.com/consumer/cn/doc/App/agc-help-publish-api-app-package-info-update-0000002236201250/) 关联软件包。[v3/app-submit](https://developer.huawei.com/consumer/cn/doc/App/agc-help-publish-api-app-submit-0000002271160585/) 要求资料完整，文档建议上传后等待两分钟再提审。时间到了仍应以平台处理结果为准。
- **结果** 按应用类型和发布类型解析状态。[Android 应用信息查询](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-app-info-query-0000001158365045/)中全网版本的 4 和 5 分别对应审核中、升级审核中。只判断 4 会漏掉日常更新。鸿蒙另查[对应的应用信息](https://developer.huawei.com/consumer/cn/doc/app/agc-help-publish-api-appinfo-query-0000002236041422)。

### 荣耀

[官方服务介绍](https://developer.honor.com/cn/doc/guides/101360)支持对已创建应用首次发布和更新。通过开放能力凭证取得账号级令牌，按包名查 APPID，再查详情。按[传包指引](https://developer.honor.com/cn/doc/guides/101359)依次获取上传地址、直传、调用 `update-file-info` 绑定，再按授权调用 `submit-audit`。更新发布须实际修改基础信息、多语言或文件中的至少一项。

预检用 `get-app-detail.releaseInfo` 确认在架版本，用 `get-app-current-release` 核对最新申请。两者可以不同。新包的版本码须高于在架版本及最新审核通过的版本。编辑中的申请可继续准备，已绑定的版本和可用的 APK 摘要须与本地一致。

审核中、待发布、待分阶段发布或分阶段发布尚未完成时不可再次提审。预检核对 `publishInfo` 的定时发布安排和 `get-phased-release-info` 的分阶段状态。审核通过不能单独证明已上架。`get-audit-result` 每次最多 20 个申请，建议三小时查询一次，终态后停止。URL 拉包需要外部可直接访问文件，首版选择本地直传。审核轮询与文件上传进度分开，避免用户误以为三小时后文件才上传完。

### 小米

[自动发布指南及 FAQ](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1134)明确支持新应用、更新、资料修改和 32/64 位双包。配置开发者登录邮箱及平台发放的公钥和接口私钥，不能索取账号登录密码。包查询用于核对包名和可操作性。

更新通过 `/dev/push` 发送 `synchroType=1`。文档把图标、应用名、包名、隐私链接列为必填，更新时必须提供 APK 和更新说明。按文档准备资料，联调确认是否允许复用线上图标。双包用 `apk`、`secondApk`，文件上限按 FAQ 为 2G。

**没有公开沙箱，也没有审核中或在架状态查询接口。** 推送成功只记录回执，给出后台入口和人工核实时间。响应丢失时禁止自动重复推送。不能用普通包查询结果代替审核结论。

### OPPO

[接入说明](https://open.oppomobile.com/documentation/page/info?id=10998)要求先手动建应用，当前面向企业普通应用和合作游戏。团队管理员在“我的 API”创建服务端应用取得客户端 ID 与密钥。令牌有效 48 小时，刷新后旧令牌仅短时有效，同账号并发任务应共用刷新结果。

1. [每个文件重新取得上传配置](https://open.oppomobile.com/documentation/page/info?id=11003)，上传 sign 单次有效。必须用平台返回的资源 URL。
2. [发布版本](https://open.oppomobile.com/documentation/page/info?id=10999)需要包名、版本码、APK 信息、分类、简介等资料。先读取现有资料，展示变更，再选择审核通过立即发布或定时发布。调用 `/resource/v1/app/upd` 会启动异步任务。
3. [task-state](https://open.oppomobile.com/documentation/page/info?id=11001)按包名和版本码查处理状态。请求成功仍可能得到处理失败。任务处理成功后要另查审核状态。[FAQ](https://open.oppomobile.com/documentation/page/info?id=12442)明确无沙箱，更新版本码须大于线上版本。

### vivo

[传包权限](https://dev.vivo.com.cn/documentCenter/doc/326)按账号申请，获得 access_key 和 access_secret，覆盖该账号下应用。建议走文件直传。[普通 APK 上传](https://dev.vivo.com.cn/documentCenter/doc/332)使用 `app.upload.apk.app`，上限 3G，拿到流水号。分包走对应的独立接口。

[同步更新](https://dev.vivo.com.cn/documentCenter/doc/343)通过 `app.sync.update.app` 传包名、版本码、文件流水号、文件 MD5 和上架类型。若传更新说明，限制为 5～200 字符。定时上架另传时间。应用或资料正在审核时可能拒绝更新。[详情查询](https://dev.vivo.com.cn/documentCenter/doc/346)可区分审核状态、驳回原因、上架状态及定时时间。同步响应成功后仍应查审核结果。

### 腾讯应用宝

[API 更新应用信息](https://wikinew.open.qq.com/index.html#/iwiki/4015262492)要求已成功上线、开发者主账号 user_id、access_secret、app_id 和包名。子账号不能调用。选中目标应用后从“账户管理 → API 发布接口”申请。

先 `query_app_detail` 核对身份及现有资料，再 `get_file_upload_info` 获取 COS 预签名地址和流水号，上传完成后用 `update_app` 提交本次文件流水号和需变更的资料。确认页展示立即或定时发布选项。用 `query_app_update_status` 区分审核中、驳回、通过、主动撤销。

当前文档按用户限制申请上传信息每天最多 100 次、应用更新每天最多 50 次。图标、截图等也会占文件额度。官方特别提示 COS 上传同步读取整个文件，必须用大包验证请求体长度、传输方式与内存占用，不能预先承诺支持分片恢复。

### 魅族

[开发者 API 传包接口文档](https://open.flyme.cn/docs?id=333)第 3.5～3.12 节给出完整入口。用 clientId、clientSecret 取得令牌。上传 APK 返回 `destFileName`，发布新版本时把它用作 `packageUrl`。发布还涉及分类、标签、截图、资质、隐私链接、年龄分级以及主体资料。优先验证详情中哪些字段可复用，敏感资料不默认落盘。

新版本发布、驳回修改、在架资料修改各有接口。按版本列表和详情中的状态字典核验，避免把在架旧版本当成本次成功。由于资料较多，优先级排在已验证常用渠道之后。

## 5. Samsung Galaxy Store

先确认 [Seller Portal 商业卖家资格和 API 凭证](https://developer.samsung.com/galaxy-store/galaxy-store-developer-api/get-started-with-the-gsd-api.html)。按[官方更新示例](https://developer.samsung.com/galaxy-store/galaxy-store-developer-api/content-publish-api/user-guide-submit-an-update.html)创建上传会话、传文件拿 fileKey、读取在售版本、创建更新、[添加新二进制](https://developer.samsung.com/galaxy-store/galaxy-store-developer-api/content-publish-api/add-new-binary.html)，最后单独调用 `contentSubmit`。检查原有设备覆盖、签名设置、AAB 处理结果和发布方式。同一 contentId 可以同时有 SALE 与 REGISTRATION 两条记录，不能只看 SALE。

## 6. Flutter 桌面端的实现选择

**以 Flutter + Dart 直连官方 HTTPS API 为主。** 本地任务队列、SQLite 记录、系统凭证存储即可起步。首版不搭建文件中转服务器。用户关闭软件时停止主动轮询，重启后从持久化记录核对远端。需要全天回调时再讨论服务端。

### 安装包解析

| 格式 | 读取方法与必要字段 | 必须测试的情况 |
|---|---|---|
| IPA | 只读主包 `Payload/<名称>.app/Info.plist`，兼容 XML 和二进制。提取 Bundle ID、短版本和构建号 | 嵌套 Watch App、扩展、缺少展示名、点分构建号。图标无法导出时使用占位图 |
| APK | 读取二进制 AndroidManifest、资源和 ABI。先用 [apkanalyzer](https://developer.android.com/tools/apkanalyzer) 对照包名与版本，用 [apksigner verify](https://developer.android.com/tools/apksigner) 验签 | 同包名多渠道、签名轮换、多个 ABI、资源引用、损坏包 |
| AAB | 按 [App Bundle 结构](https://developer.android.com/guide/app-bundle/app-bundle-format)读取 base 模块的 protobuf 清单，先用 [bundletool](https://developer.android.com/tools/bundletool) 作对照 | 动态模块、版本码、目标 SDK。[上传密钥与应用签名密钥](https://developer.android.com/studio/publish/app-signing)可能不同 |
| HarmonyOS APP | 按[官方包结构](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/application-package-structure-stage/)解析 pack.info、bundleName、版本和模块 | 多 HAP、缺失入口、单个 HAP、macOS 同后缀目录。只接受符合目标渠道要求的包 |

检查了 [parse_app_package 0.6.0](https://pub.dev/packages/parse_app_package/versions/0.6.0) 的[发布源码](https://pub.dev/api/archives/parse_app_package-0.6.0.tar.gz)。它只注册 APK 和 IPA 解析器。APK 路径依赖 ANDROID_HOME 和 aapt。IPA 路径整包同步读入，按文件名后缀查找 plist，还将 CFBundleVersion 转为整数。[Apple 允许点分数字](https://developer.apple.com/documentation/BundleResources/Information-Property-List/CFBundleVersion)，例如 `10.14.1`。不建议直接采用它作为统一解析器。

原型允许开发机装 SDK 工具作参照。面向普通用户交付前，用干净的 Windows 和 macOS 机器验证实际运行依赖。若仍需外部工具，提前显示缺少什么及影响哪些检查。元数据可读、签名已验证、平台处理通过各自显示，不能以其中一个代替另两个。客户端不编译、不打包、不改版本、不重签名。

### 一次任务如何防止错发

1. **匹配。** 同一产品下分别保存 iOS Bundle ID、Android applicationId、鸿蒙 bundleName。每个渠道再绑定组织、账号、商店 App ID、地区或轨道。两个 APK 同包名同版本仍可能包含不同渠道配置，出现歧义要求选文件，不能取第一个。确认前显示完整文件名、版本、架构、大小、摘要及账号。
2. **预检。** 核对线上版本、在审状态、角色、隐私链接、截图与说明字段。无法从官方接口读取的项目标为待核实。公共文案允许单渠道覆盖，超长提示具体商店和字数，不静默截断。缺少测试账号、备案或资质时列明缺项。操作前再次检查文件摘要和远端版本。
3. **执行。** 同一商店的同一应用写入串行，Play 按整个应用加锁，防止跨轨道相互失效。不同商店先限制为两路并行，按实测带宽调整。以文件流和平台指定分片上传，CPU 密集的解析放到独立 isolate。读取压缩包时限制条目数和解压大小，不将未知路径直接写到磁盘。
4. **回执。** 每个渠道单独保存任务 ID、账号引用、商店应用 ID、目标、文件 SHA-256、版本、动作、时间、允许保存的远端标识和脱敏错误。保留平台原始状态码与最近核实时间。上传进度 100% 后切换到“平台处理中”。未知状态不能算成功。
5. **凭证。** 优先评估 [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) 的 Windows 和 macOS 支持，实测长私钥、锁屏、删除和应用升级。密钥、审核测试密码、授权头、预签名 URL 及完整请求响应不进 SQLite、日志、崩溃报告或 Git。上传到商店指定存储域名时只发送该次指令要求的请求头。

### 失败处理

| 发生什么 | 客户端怎么做 |
|---|---|
| 单个分片中断 | 先查询已接收范围或按官方指令重试。没有续传协议的渠道提示重新上传 |
| 令牌或一次性上传地址失效 | 更新授权或申请新地址，检查已上传文件能否复用。重新授权不能触发再次提审 |
| 点击提交后超时、进程崩溃 | 进入“结果待核实”，先查版本、申请单或任务。无法查证时人工确认，禁止自动重发 |
| 受限、在审、资料错误、版本冲突 | 分别按限流时间等待、停止、补资料或更换包。不要循环重试 |
| 部分渠道已成功 | 只重试已明确失败的渠道。取消本地队列只停止未完成操作，已送审的版本需按商店流程处理 |

## 7. 竞品和 Fastlane 取舍

以下比较依据公开文档，未购买产品或实测其成功率。ReleaseFort 的介绍来自公开网页索引，本机直连其官网时 TLS 握手失败，未确认本地网络下的服务可用性。

| 方案 | 已展示的能力 | 对 AppPublisher 的启示 |
|---|---|---|
| [uni 多商店上传](https://uniapp.dcloud.net.cn/uni-publish/intro.html) | 列出九个渠道，支持渠道包和审核状态管理 | 参考[账号配置引导](https://uniapp.dcloud.net.cn/uni-publish/config.html)。具体状态能力逐店核实 |
| [Andpub](https://github.com/loshine/Andpub) | 国内六家安卓市场、本地桌面、统一包和渠道包 | 本地密钥和批量发 APK 已有成熟参照。官方接口有更新时以商店文档为准 |
| [ReleaseFort](https://releasefort.com/) | 浏览器端多账号 IPA 更新及上传错误解释 | Windows 上传 IPA 已有公开案例。应同时做好跨商店对账和出错指引 |
| [Fastlane](https://docs.fastlane.tools/) | [deliver](https://docs.fastlane.tools/actions/upload_to_app_store/)、[pilot](https://docs.fastlane.tools/actions/upload_to_testflight/)、[supply](https://docs.fastlane.tools/actions/upload_to_play_store/) 可处理成品包 | macOS 正式支持，Windows 部分支持，另有 Ruby 环境成本。可在开发期对照同一流程，无需设为桌面端必装项 |
| [App Store Connect CLI](https://github.com/rorkai/App-Store-Connect-CLI/blob/main/README.md) | 文档提供现成 IPA 上传、显式提交选项和 Windows 发行说明 | 可辅助定位 Apple 请求问题，不以第三方宣称替代自有客户端联调 |

值得先验证的用户价值是让一个运营人员在本机核对 IPA、AAB、多个 APK 和鸿蒙包，明确知道哪些版本会送审或上线，失败后只补做未完成的部分。现有产品说明有同类供给，公开资料不足以判断付费意愿。建议找三支已有多渠道应用的团队，记录各一次原流程和试用流程的耗时、人工切换次数、错误匹配和补救次数。

## 8. 首轮验证与投入建议

按一名熟悉 Flutter 和 HTTP 接口的开发者、测试应用与权限已备齐估算。以下是工程预算，未含商店开户、企业认证、审核等待、正式分发签名或商业化工作。目标是先验证最难假设，再决定是否扩展全部渠道。

| 阶段 | 人日估算 | 通过条件 |
|---|---:|---|
| 原型验证 | 5～8 | 无 Xcode 的 Windows 上传现成 IPA 至可用构建。Play 在独立测试应用验证临时 edit、丢弃和受控草稿。荣耀独立直传与绑定。华为分别确认 Android 和鸿蒙权限 |
| 首个可试用版本 | 再 12～18 | Apple、Play、荣耀、华为 Android 四条路径，先交付可明确停下的动作。双系统完成导入、账号隔离、确认、上传、重启核对和单渠道重试 |
| 国内扩展 | 再 12～22 | 小米、OPPO、vivo、应用宝，每家完成一次受控更新并验证失败恢复。若无 OPPO 企业权限，标注未验证并调整顺序 |
| 专项扩展 | 再 8～15 | 原生鸿蒙、魅族、三星分别通过软件包处理、资料复用和多二进制验证 |

累计约 **17～26 人日**得到四条路径的试用版，**37～63 人日**覆盖表中全部路径的首轮可用实现。首版以已有普通应用、常规更新为准。原型完成后按实测重估，尤其是解析工具分发、账号权限和跨平台验签。游戏、全部首发资料、批量改截图、灰度操作、团队审批和无人值守计划任务本轮不纳入。

### 开发前需要准备的验证材料

- **账号** 每个目标商店一个允许测试的已有应用，记录主体、角色、地区、商店 ID、是否在审、是否自动上线。优先准备 Apple、Play、荣耀、华为。凭证只在本机配置，不发到聊天或仓库。
- **文件** 可用的已签名 IPA、AAB、普通 APK、两个同名同版本但内容不同的渠道 APK、原生鸿蒙 APP。另备损坏包、旧版本、含扩展的 IPA、接近商店限制的大包。测试包与真实客户数据隔离。
- **资料** 各店当前详情、图标、分类、隐私链接、版本说明和允许用作审核的测试账号。首次联调先做只读核对，涉及写入时使用指定测试目标。没有沙箱的渠道先用本地模拟响应验证错误分支，再在明确授权下完成受控实发。

### 最小验收清单

- [ ] 不同公司同包名、同渠道多个候选文件时不能静默选择。错账号、版本过旧和文件被替换均能拦截。
- [ ] 仅上传模式抓取脱敏请求清单，确认没有提审、自动上线或 Play commit 请求。选择草稿时单独核对 Play 提交范围。
- [ ] Apple 文件上传成功而构建处理失败时显示平台错误。Play 已有审核时不会因客户端提交而取消审核。
- [ ] 华为编译延迟时不重传。荣耀查询遵守限频。小米显示需人工核实。OPPO 正确识别请求成功但异步处理失败。
- [ ] 断网、重启、过期令牌、提交回执丢失后均不会重复送审。部分成功的批次不会重新发送成功渠道。
- [ ] 在两套干净桌面环境记录大包峰值内存、用时和重传字节数，检查日志与本地数据库不含私钥、测试密码和签名地址。
- [ ] 每个渠道留一份脱敏验收记录，包括系统版本、账号角色、文件类型、最终动作、远端版本和后台核对结果。只把通过的动作标为已支持。
