# 常见问题

## Windows 提示未知发布者怎么办？

Beta 使用自签名证书。请在[下载中心](download.html)和对应 Release 核对来源、文件 SHA-256 和签名证书指纹。信息不符或无法确认来源时停止安装，无需将证书导入系统信任库。

## 为什么没有 macOS 安装包？

当前公开发布的是 Windows x64 版本。macOS 需使用 Flutter 与 Xcode [从源码构建](https://github.com/zhangheng2022/AppPublisher/blob/main/CONTRIBUTING.md)。iOS 和 Android 指需要发布的应用平台。

## 为什么找不到自动更新？

仅 Windows 安装版支持更新器。ZIP 和开发构建不自动检查。Beta 16 仍需确认下载，详见[版本差异](install.html)。

## 为什么已经检测到签名，仍提示尚未验证？

检测到签名结构不代表验签成功。Android 需要 Android SDK 的 apksigner 和 Java，macOS 可用 codesign 验证。请核对签名身份和商店要求，勿将签名提示当作审核结论。

## 商店显示旧版本，可以重发吗？

不要直接重发。先在发布记录中查询提交结果，核对商店后台的包标识、版本和构建号。人工核实只作记录，不能授权上架。参阅[审核与上架](review.html)。

## 如何迁移到另一台电脑？

[账号备份](accounts.html)只包含账号凭证和绑定，不包含安装包、草稿、发布历史和授权。迁移前[完整备份本地库](./backup.html)，保留原系统用户或钥匙串。不要混用新旧数据库和安装包副本。

## 遇到其他问题怎么办？

请通过[问题反馈](https://github.com/zhangheng2022/AppPublisher/issues/new/choose)提交脱敏的复现步骤。涉及凭证或安全漏洞时请按[安全报告指南](https://github.com/zhangheng2022/AppPublisher/blob/main/SECURITY.md)私下报告。
