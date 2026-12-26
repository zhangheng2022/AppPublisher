import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  static const _packages = [
    ('IPA', 'App Store', '准备已签名的 iOS 发行包，核对 Bundle ID、版本号和构建号。'),
    ('APK', '安卓应用商店', '核对包名、签名和版本码。使用渠道包时，确认每个文件对应的商店。'),
    ('AAB', 'Google Play', '准备使用上传密钥签名的 Android App Bundle，核对版本码和目标轨道。'),
    ('APP', '华为鸿蒙', '准备完整的鸿蒙应用发布包，核对 bundleName 和版本号。单个 HAP 不能替代 APP 包。'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return FScaffold(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: SizedBox(
            width: 560,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colors.primary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(9),
                        child: Icon(
                          FLucideIcons.cloudUpload,
                          color: theme.colors.primaryForeground,
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        'AppPublisher',
                        style: theme.typography.display.xl2.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                Text(
                  '安装包准备指南',
                  style: theme.typography.display.xl.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '展开查看各商店的安装包要求。请提前完成打包和签名。',
                  style: theme.typography.body.sm.copyWith(
                    color: theme.colors.mutedForeground,
                  ),
                ),
                const SizedBox(height: 20),
                FCard(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 4,
                    ),
                    child: FAccordion(
                      children: [
                        for (final (index, (format, store, guide))
                            in _packages.indexed)
                          FAccordionItem(
                            dividerBuilder: index == _packages.length - 1
                                ? (_, _) => const SizedBox.shrink()
                                : FAccordionItem.defaultDividerBuilder,
                            title: Row(
                              spacing: 12,
                              children: [
                                FBadge(
                                  variant: .secondary,
                                  child: Text(format),
                                ),
                                Expanded(child: Text(store)),
                              ],
                            ),
                            child: Text(guide),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
