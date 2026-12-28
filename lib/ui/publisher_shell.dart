import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

enum Destination {
  home('/', '发布工作台', FLucideIcons.cloudUpload),
  apps('/apps', '应用列表', FLucideIcons.layoutGrid),
  releases('/releases', '发布记录', FLucideIcons.history),
  accounts('/accounts', '渠道账号', FLucideIcons.keyRound),
  guide('/guide', '准备指南', FLucideIcons.bookOpen);

  const Destination(this.path, this.label, this.icon);
  final String path;
  final String label;
  final IconData icon;
  String get shortLabel => switch (this) {
    home => '工作台',
    apps => '应用',
    releases => '记录',
    accounts => '账号',
    guide => '指南',
  };
}

class PublisherShell extends StatelessWidget {
  const PublisherShell({required this.path, required this.child, super.key});

  final String path;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final current = Destination.values.firstWhere(
      (d) => path == d.path || path.startsWith('${d.path}/'),
      orElse: () => Destination.home,
    );
    final theme = context.theme;
    final brand = Row(
      spacing: 10,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colors.primary,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(
              FLucideIcons.cloudUpload,
              size: 18,
              color: theme.colors.primaryForeground,
            ),
          ),
        ),
        Flexible(
          child: Text(
            'AppPublisher',
            style: theme.typography.display.lg.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );

    Widget item(Destination d) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: FSidebarItem(
        icon: Icon(d.icon),
        label: Text(d.label),
        selected: current == d,
        onPress: () => context.go(d.path),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 720 && constraints.maxHeight >= 360;
        return FScaffold(
          childPad: false,
          sidebar: wide
              ? SizedBox(
                  width: 208,
                  child: FSidebar(
                    header: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 12, 18),
                      child: brand,
                    ),
                    footer: item(Destination.guide),
                    children: [
                      for (final d in Destination.values)
                        if (d != Destination.guide) item(d),
                    ],
                  ),
                )
              : null,
          header: wide
              ? null
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.42,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Wrap(
                      spacing: 2,
                      runSpacing: 2,
                      children: [
                        for (final d in Destination.values)
                          FButton(
                            size: .sm,
                            variant: d == current ? .secondary : .ghost,
                            selected: d == current,
                            mainAxisSize: .min,
                            onPress: () => context.go(d.path),
                            child: Text(
                              constraints.maxWidth < 480
                                  ? d.shortLabel
                                  : d.label,
                              semanticsLabel: d.label,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
          child: child,
        );
      },
    );
  }
}

class PublisherPage extends StatelessWidget {
  const PublisherPage({
    required this.title,
    required this.children,
    this.live,
    this.example = false,
    this.backTo,
    this.backLabel = '返回',
    this.onBack,
    this.maxWidth = 960,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final bool? live;
  final bool example;
  final String? backTo;
  final String backLabel;
  final VoidCallback? onBack;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 560;
        final inset = narrow ? 16.0 : 36.0;
        final short = constraints.maxHeight < 320;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    short
                        ? 6
                        : narrow
                        ? 12
                        : 24,
                    inset,
                    short ? 6 : 16,
                  ),
                  child: Row(
                    spacing: 8,
                    children: [
                      if (backTo != null || onBack != null)
                        FButton(
                          size: .sm,
                          variant: .ghost,
                          mainAxisSize: .min,
                          prefix: const Icon(FLucideIcons.arrowLeft),
                          onPress:
                              onBack ??
                              () => context.canPop()
                                  ? context.pop()
                                  : context.go(backTo!),
                          child: Text(backLabel),
                        ),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                (narrow || short
                                        ? theme.typography.display.xl
                                        : theme.typography.display.xl2)
                                    .copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      if (live != null || example)
                        FBadge(
                          variant: live == true ? .primary : .secondary,
                          child: Text(
                            example
                                ? '示例'
                                : live == true
                                ? '真实发布'
                                : '模拟发布',
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(inset, 2, inset, inset),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
