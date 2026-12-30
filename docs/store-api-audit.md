# 七渠道发布 API 复核

2026-12-29，以 AppPublisher `7d9b425` 为修复前基线。对照当天能公开访问的官方文档、Apple OpenAPI 4.6.1 和 [apkgo 6337a41](https://github.com/KevinGong2013/apkgo/tree/6337a41ad7468ee73cc84f9d40e2551fd480c330/pkg/store)。apkgo 用于核对 Android 六渠道。Apple 以官方规范为准。范围为已有应用、已签名安装包的版本更新。

所有商店请求由本地模拟 HTTP 接收。下文的成功条件指客户端如何判断响应。未连接真实账号、上传真实文件、提交真实审核或放行。各渠道账号资格、正式签名接受情况、真实回包差异和上架时延仍需在发版窗口确认。OPPO 类型、小米设备范围等新字段可能改变资料指纹。旧任务若因指纹变化暂停，应保留原批次及文件，先核实后台状态再重新预检。

2026-12-30 补充七渠道修复结果，详见[隔离验收记录](channel-acceptance.md)。`v2:` 指纹对映射递归排序，保留列表顺序。旧确认按原始键序复核，无法匹配时不放宽校验。

## 华为 AppGallery Connect

- [查询应用](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-app-info-query-0000001158365045/)使用 OAuth 客户端凭证。接口携带 Bearer 与 `client_id`，查包名对应的唯一应用和全网在架版本，检查 `ret.code`。
- [获取 OBS 地址](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-upload-url-new-0000001111685200/)和[上传文件](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-upload-file-new-0000001111845090/)使用文件名、字节数和 SHA-256。本轮修复遗漏的 `urlInfo` 层，保留旧扁平回包兼容。核对 Host、长度和返回的 SHA-256，按下发的签名头 PUT，只有 HTTP 200 才继续。
- [文件绑定](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-app-file-info-0000001111685202/)按参数表和 apkgo 使用 `fileType=5` 与 `files` 列表，`fileDestUrl` 取对象 ID。官方示例将列表写成单个对象，保留为实测项。apkgo 的旧上传流程与本项目的 OBS 流程不同。
- 解析出目标版本后再写[语言资料](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-language-info-update-0000001158245057/)，每种语言的 `newFeatures` 上限修正为 1000 字。[提交发布](https://developer.huawei.com/consumer/cn/doc/APPGallery-connect-References/agcapi-app-submit-0000001158245061/)使用全网类型，预约附带时区偏移。分别核对待审与在架构建。境外注册开发者需另核对 `chineseMainlandFlag`，当前未提供该选项。

## 荣耀

- 按[API 传包服务指引](https://developer.honor.com/cn/doc/guides/101359)，表单获取令牌，Bearer 调用应用 ID、详情、当前申请及文件接口。校验 `code`、包名、应用 ID、文件名、正数对象 ID 及秒级过期时间。过期或缺失有效期时停止传包。
- 上传 APK 后绑定 `objectId`。单一语言自动选定，多语言先手选并按语言隔离历史资料。语言更新明确传 `setAll=0`，保留其他语种。简介最多 8000 字，一句话介绍最多 80 字，可省略。提审返回的 `releaseId` 用于精确查审，预约使用 `releaseType=2`。
- 跟踪中的自动复查改为每 3 小时一次。审核通过后保存申请 ID，重启后通过当前申请和详情核对在架构建，避免重复查询已通过的审核单。人工刷新与网络错误退避另行处理。

## 小米

- [自动发布指南](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=1134)规定查询和推送使用 multipart。核对 `RequestData`、`apk`、可选 `secondApk`、图标和各截图的 MD5 清单，按平台公钥分段生成 PKCS#1 v1.5 加密的十六进制 `SIG`。
- 检查 `result=0`、更新资格及最新包版本。更新使用 `synchroType=1`，推送直接触发审核。预约 `onlineTime` 为毫秒时间戳。查询回显 `suitableType` 时核对并沿用，避免将平板覆盖范围改为手机。查询缺失时须核实并手选手机、平板或两者。隐私网址留空按 ApkGo 兼容方式省略，预检提示可能被拒。
- 查询文档没有承诺申请级审核状态或 `onlineVersionCode`。回显版本仅作提示，须在后台核实在架状态。需要测试账号的应用仍须在商店端核实结构化资料，不把测试密码写入草稿。

## OPPO

- [鉴权](https://open.oppomobile.com/documentation/page/info?id=10998)使用秒级时间戳、令牌和业务字段，按 ASCII 键序对原始值计算 HMAC-SHA256，输出小写 `api_sign`。[上传](https://open.oppomobile.com/documentation/page/info?id=11003)每份文件单独领取一次性签名，核对 `errno` 和回显的扩展名、大小、MD5。
- [普通包详情](https://open.oppomobile.com/documentation/page/info?id=11004)用于复用资料。[发布版本](https://open.oppomobile.com/documentation/page/info?id=10999)补齐商务联系人、年龄等级、适配设备检查，限制简介标点和长度、介绍长度与截图数量。普通应用采用文档建议的 3 至 5 张竖图。合作游戏需要额外版号、资质和封面，识别到类型 8 时阻止按普通应用送审。沿用商店资源地址，遵守[传包 FAQ](https://open.oppomobile.com/documentation/page/info?id=12442)。
- 发布传 `apk_url` 数组及每包的 CPU 类型、URL、MD5。预约使用北京时间。区分[异步任务](https://open.oppomobile.com/documentation/page/info?id=11001)和[审核状态](https://open.oppomobile.com/documentation/page/info?id=11176)。不同构建的双包受理回查及双包审核改查[多包详情](https://open.oppomobile.com/documentation/page/info?id=11005)，逐个匹配 CPU 和构建号。可精确归属的任务状态 3 单独记录失败，归属冲突或缺失时保持待核实。单侧、重复或两侧状态不一致均不确认整组在架。

## vivo

- [签名说明](https://dev.vivo.com.cn/documentCenter/doc/327)要求毫秒时间戳和 HMAC-SHA256。签名包含公共参数和业务参数，排除文件体。明确为游戏（`appType=2`）时拦截普通应用更新。检查网关 `code` 和业务 `subCode`。
- [单包](https://dev.vivo.com.cn/documentCenter/doc/332)、[32 位](https://dev.vivo.com.cn/documentCenter/doc/513)及[64 位](https://dev.vivo.com.cn/documentCenter/doc/514)上传分别取得流水号。校验包名、版本码及 MD5，本轮增加回显版本名冲突拦截。
- [单包更新](https://dev.vivo.com.cn/documentCenter/doc/343)带版本码、流水号及 MD5，[分包更新](https://dev.vivo.com.cn/documentCenter/doc/517)按架构传 `apk32` 和 `apk64`。预约传 `onlineType=2` 和 `scheOnlineTime`。[应用详情](https://dev.vivo.com.cn/documentCenter/doc/346)按[状态字典](https://dev.vivo.com.cn/documentCenter/doc/344)交叉检查审核、销售和构建号。

## 腾讯应用宝

- [应用更新 API](https://wikinew.open.qq.com/index.html#/iwiki/4015262492)使用主账号、应用 ID、包名和秒级时间戳。按原始参数名升序拼接，URL 编码前计算 HMAC-SHA256，表单 POST。检查 `ret`。
- 先查详情与更新状态，再领取 COS 预签名地址。本轮将 `serial_number` 校验前移至 PUT 之前。上传不附加业务鉴权，更新时按架构绑定流水号和 MD5，纯 64 位包显式关闭 32 位标记。预约使用秒级 `deploy_time`。
- 更新审核响应不保证携带构建号。缺少归属的驳回原因只作提示，人工核实不能绕过远端阻断。通过状态配合详情版本一致才可认领在架。

## Apple App Store Connect

- 核对 [OpenAPI 4.6.1](https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip) 及[审核提交](https://developer.apple.com/documentation/appstoreconnectapi/review-submissions)。ES256 JWT 使用 Key ID、签发时间、15 分钟有效期和目标受众。团队密钥用 Issuer ID，个人密钥用用户主体。
- 依次创建上传和文件、校验分段范围及签名请求头、PUT、PATCH 确认文件。本轮增加文件 ID 和交付状态检查，失败回包不能产生成功回执。送达后处理超过 24 小时改为每小时只读查询，未解决的审核单需先在后台处理。上传完成后再次核对应用、iOS 版本、构建 ID、构建号、处理状态和有效期。
- 核对草稿、语言、审核项目、构建、发布方式与预约时间后提交。手动放行仍需独立确认。地区内联查询上限 50 条，改为读取可用性资源 ID 后分页查询 v2 地区集合。仅审核通过、可下载、版本可分发且存在可售地区时认领上架。已有远端构建无法比对本地文件摘要，需用户核对来源后同意复用。
