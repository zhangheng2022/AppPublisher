import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../publisher_shell.dart';
import '../../shared/sections.dart';

class GuidePage extends StatelessWidget {
  const GuidePage({super.key});

  @override
  Widget build(BuildContext context) => PublisherPage(
    title: '安装包准备指南',
    maxWidth: 760,
    children: [
      const TaskPanel(
        children: [
          DetailRow(
            icon: Icon(FLucideIcons.package),
            title: '导入前检查签名和版本',
            description: '只支持导入已签名的 IPA 和 APK。其他格式仅供参考。',
          ),
        ],
      ),
      const SizedBox(height: 20),
      const _PackageGuide(),
    ],
  );
}

class _PackageGuide extends StatefulWidget {
  const _PackageGuide();

  @override
  State<_PackageGuide> createState() => _PackageGuideState();
}

class _PackageGuideState extends State<_PackageGuide> {
  static const _packages = [
    ('IPA', 'App Store', '使用 iOS 发行包，核对 Bundle ID、版本号和构建号。'),
    ('APK', '安卓应用商店', '核对包名、签名和版本码。使用渠道包时，请核对对应商店。'),
    ('AAB', 'Google Play', '暂不支持导入 AAB。请在 Google Play 核对上传密钥、版本码和发布轨道。'),
    ('APP', '华为鸿蒙', '暂不支持导入鸿蒙 APP 包。请核对 bundleName 和版本号。单个 HAP 不能替代完整的 APP 包。'),
  ];

  // Forui's managed accordion resets each item when the theme changes.
  final _expanded = <int>{};

  @override
  Widget build(BuildContext context) => FAccordion(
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
      for (final (index, (format, store, guide)) in _packages.indexed)
        FAccordionItem(
          dividerBuilder: index == _packages.length - 1
              ? (_, _) => const SizedBox.shrink()
              : FAccordionItem.defaultDividerBuilder,
          title: Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FBadge(variant: .secondary, child: Text(format)),
              Text(store),
              Text(
                index < 2 ? '支持导入' : '仅供参考',
                style: context.theme.typography.body.sm.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
            ],
          ),
          child: Text(guide),
        ),
    ],
  );
}
