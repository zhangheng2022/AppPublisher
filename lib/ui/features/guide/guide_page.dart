import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show SelectableText;
import 'package:url_launcher/url_launcher.dart';

import '../../../data/models/accounts.dart';
import '../../publisher_shell.dart';
import '../../shared/feedback.dart';
import '../../shared/sections.dart';

class GuidePage extends StatelessWidget {
  const GuidePage({super.key});

  Future<void> _open(BuildContext context, String path) async {
    final url = Uri.https(
      'zhangheng2022.github.io',
      '/AppPublisher/$path.html',
    );
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } on Exception {
      // Keep the address available when no browser can open it.
    }
    if (!context.mounted) return;
    await showPublisherDialog<void>(
      context,
      '无法打开浏览器',
      (dialog) => dialogContent(
        children: [const Text('请复制网址后手动访问。'), SelectableText(url.toString())],
        actions: [
          FButton(
            mainAxisSize: .min,
            onPress: () => Navigator.pop(dialog),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PublisherPage(
    title: '使用教程与常见问题',
    maxWidth: 760,
    children: [
      const TaskPanel(
        children: [
          DetailRow(
            icon: Icon(FLucideIcons.bookOpen),
            title: '更新前需要准备什么？',
            description: '准备已上架应用的包名或 Bundle ID、有访问权限的商店账号，以及已签名的 APK 或 IPA。',
          ),
        ],
      ),
      const _Topics('更新已上架的应用', [
        (
          Text('1. 创建应用并核验渠道'),
          '在「应用管理 → 创建应用」填写名称和包标识，点击「创建并选择渠道」。选中账号后点击「确认并核验」，授权所选账号查询商店，不会上传或提审。核对应用名称和线上版本。已有应用可从详情选择「发布新版本」或「继续草稿」。',
        ),
        (
          Text('2. 导入已签名的安装包'),
          '核验通过后拖入或选择 APK、IPA，也可用「从链接导入」下载并校验。核对版本、构建号和签名。需要单独换包时展开对应渠道，再点「下一步：准备发布」。',
        ),
        (
          Text('3. 选择发布方式并预检'),
          '填写更新说明，逐个核对商店资料和发布方式。小米上传即提审，只想暂存时请移出小米。预约上架不会延迟上传。「开始预检」只查询商店，全部通过后再逐项复核真实操作。',
        ),
        (
          Text('4. 确认上传并跟踪审核'),
          '确认上传或提审后，在「发布记录」按批次查看每个目标。仅上传的目标可另行「继续提审」。商店受理后可「刷新审核状态」。Apple 手动放行需审核通过后选择「立即上架」，核对构建并单独确认真实上架。',
        ),
      ]),
      _Topics('安装包准备指南', [
        for (final (format, store, guide) in _packages)
          (
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FBadge(variant: .secondary, child: Text(format)),
                Text(store),
                Text(
                  format == 'APK' || format == 'IPA' ? '支持导入' : '仅供参考',
                  style: context.theme.typography.body.sm.copyWith(
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
              ],
            ),
            guide,
          ),
      ]),
      const _Topics('常见问题', [
        (
          Text('为什么核验找不到应用？'),
          '检查账号所属团队、权限和完整包标识。应用宝还需核对 app_id。更换凭证后重新核验，或取消选择异常渠道，至少保留一个目标。',
        ),
        (
          Text('链接下载失败怎么办？'),
          '使用不含账号密码、无需跳转的 HTTPS 文件直链，最大 6 GiB。检查有效期和网络。SHA-256 不符时停止导入，向发布方核对文件和摘要。',
        ),
        (
          Text('检测到签名，为什么仍未验证？'),
          '旧记录可能只检测到签名结构。APK 可用带验签组件的完整版本重新导入或预检。IPA 需在 macOS 上用 codesign 验证。来源或签名不明时停止发布。',
        ),
        (
          Text('为什么无法确认上传？'),
          '点击「返回修复」，修复或移出未通过的渠道后重新预检。全部通过后，按提示核对签名、小米图标、Apple 草稿和渠道版本差异，确认无误再勾选。',
        ),
        (
          Text('提交结果不明，能否重试？'),
          '先在原任务「查询提交结果」，不要重发。在商店后台核对完整包标识和全部构建号，双包按 32 / 64 位顺序核对。证据不足时保留任务。只有明确失败并出现「重试此目标」时才重试。',
        ),
        (
          Text('暂存文件过期怎么办？'),
          '先在商店后台核对文件名和构建号。确认失效才选「标记暂存已过期」。选择「重新上传」会补传过期文件并继续原操作，可能提审。',
        ),
        (
          Text('商店仍显示旧版本或审核被驳回？'),
          '先刷新审核状态，到后台核对版本。人工核实只作记录，不能授权上架。驳回后可「带回草稿」，核对差异、修改资料或换包，再重新预检。',
        ),
        (
          Text('如何更新程序和备份草稿？'),
          'Windows 安装版可在「应用更新」检查更新。备份前等任务结束、草稿保存，从托盘或菜单栏「退出」，完整复制本地库 packages 目录。账号备份不含草稿、安装包和批次。保留原系统用户或钥匙串。',
        ),
      ]),
      const SizedBox(height: 24),
      const SectionHeading('官网详细指南'),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, path) in [
            ('快速开始', 'guide'),
            ('账号与授权', 'accounts'),
            ('备份与恢复', 'backup'),
            ('全部常见问题', 'faq'),
            for (final market in Market.values)
              (market.label, 'channels/${market.name}'),
          ])
            FButton(
              size: .sm,
              mainAxisSize: .min,
              variant: .outline,
              suffix: const Icon(FLucideIcons.externalLink),
              onPress: () => _open(context, path),
              child: Text(label),
            ),
        ],
      ),
    ],
  );

  static const _packages = [
    ('IPA', 'App Store', '使用 iOS 发行包，核对 Bundle ID、版本号和构建号。'),
    ('APK', '安卓应用商店', '核对包名、签名和版本码。使用渠道包时，请核对对应商店。'),
    ('AAB', 'Google Play', '暂不支持导入 AAB。请在 Google Play 核对上传密钥、版本码和发布轨道。'),
    ('APP', '华为鸿蒙', '暂不支持导入鸿蒙 APP 包。请核对 bundleName 和版本号。单个 HAP 不能替代完整的 APP 包。'),
  ];
}

class _Topics extends StatefulWidget {
  const _Topics(this.title, this.items);
  final String title;
  final List<(Widget, String)> items;

  @override
  State<_Topics> createState() => _TopicsState();
}

class _TopicsState extends State<_Topics> {
  // Forui's managed accordion resets each item when the theme changes.
  final _expanded = <int>{};

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 24),
      SectionHeading(widget.title),
      FAccordion(
        control: .lifted(
          expanded: _expanded.contains,
          onChange: (index, expanded) => setState(() {
            if (expanded) {
              _expanded.add(index);
            } else {
              _expanded.remove(index);
            }
          }),
        ),
        children: [
          for (final (index, (title, content)) in widget.items.indexed)
            FAccordionItem(
              dividerBuilder: index == widget.items.length - 1
                  ? (_, _) => const SizedBox.shrink()
                  : FAccordionItem.defaultDividerBuilder,
              title: title,
              child: Text(content),
            ),
        ],
      ),
    ],
  );
}
