import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../app/local_repositories.dart';

class LoadingStatus extends StatelessWidget {
  const LoadingStatus(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      spacing: 10,
      children: [
        const FCircularProgress.loader(size: .sm),
        Flexible(child: Text(label)),
      ],
    ),
  );
}

class LocalDataStatus extends ConsumerWidget {
  const LocalDataStatus(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(localRepositories).hasError) return LoadingStatus(label);
    return FItem(
      prefix: const Icon(FLucideIcons.refreshCw),
      title: const Text('无法打开本地数据，点击重试'),
      subtitle: const Text('请关闭其他窗口或检查文件夹权限。', maxLines: 3),
      onPress: () => ref.invalidate(localRepositories),
    );
  }
}

/// A single task or form, kept distinct from the actions around it.
class TaskPanel extends StatelessWidget {
  const TaskPanel({required this.children, this.spacing = 12, super.key});
  final List<Widget> children;
  final double spacing;
  @override
  Widget build(BuildContext context) => FCard(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: spacing,
        children: children,
      ),
    ),
  );
}

class PlatformPanels extends StatelessWidget {
  const PlatformPanels({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final paired =
          children.length > 1 &&
          width >= 800 &&
          MediaQuery.textScalerOf(context).scale(14) <= 18;
      return Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          for (final child in children)
            SizedBox(width: paired ? (width - 16) / 2 : width, child: child),
        ],
      );
    },
  );
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {this.action, super.key});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 8,
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Semantics(
        header: true,
        child: Text(
          title,
          style: context.theme.typography.display.lg.copyWith(
            fontWeight: .w600,
          ),
        ),
      ),
      ?action,
    ],
  );
}

class DetailRow extends StatelessWidget {
  const DetailRow({
    required this.icon,
    required this.title,
    required this.description,
    this.action,
    super.key,
  });

  final Widget icon;
  final String title, description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 440;
        final row = Row(
          spacing: 14,
          children: [
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colors.secondary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: icon,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    title,
                    style: theme.typography.display.lg.copyWith(
                      fontWeight: .w600,
                    ),
                  ),
                  Text(
                    description,
                    style: theme.typography.body.sm.copyWith(
                      color: theme.colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            if (!narrow) ?action,
          ],
        );
        if (!narrow || action == null) return row;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [row, action!],
        );
      },
    );
  }
}
