import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../publisher_shell.dart';
import 'demo_releases.dart';
import 'queue_pages.dart';

class ReleasesPage extends StatelessWidget {
  const ReleasesPage({super.key});

  @override
  Widget build(BuildContext context) => PublisherPage(
    title: '发布记录',
    children: [const QueueList(), const ReleaseExamples()],
  );
}

class ReleaseExamples extends StatefulWidget {
  const ReleaseExamples({this.home = false, this.byApp = false, super.key});
  final bool home, byApp;
  @override
  State<ReleaseExamples> createState() => _ReleaseExamplesState();
}

class _ReleaseExamplesState extends State<ReleaseExamples> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final label = widget.byApp ? '示例应用' : '示例任务';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (widget.home)
              FButton(
                mainAxisSize: .min,
                size: .sm,
                variant: .outline,
                prefix: const Icon(FLucideIcons.package),
                onPress: () => context.push('/samples'),
                child: const Text('选择示例包'),
              ),
            FButton(
              mainAxisSize: .min,
              size: .sm,
              variant: .ghost,
              prefix: Icon(
                expanded ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
              ),
              onPress: () => setState(() => expanded = !expanded),
              child: Text('${expanded ? "收起" : "查看"}$label'),
            ),
            if (widget.home)
              FButton(
                mainAxisSize: .min,
                size: .sm,
                variant: .ghost,
                prefix: const Icon(FLucideIcons.bookOpen),
                onPress: () => context.go('/guide'),
                child: const Text('查看准备指南'),
              ),
          ],
        ),
        if (expanded)
          for (final task in DemoRelease.values)
            ReleaseRow(task, byApp: widget.byApp),
      ],
    );
  }
}

class ReleaseRow extends StatelessWidget {
  const ReleaseRow(this.release, {this.byApp = false, super.key});

  final DemoRelease release;
  final bool byApp;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    final status = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(
          release == DemoRelease.pine
              ? FLucideIcons.circleAlert
              : FLucideIcons.clock,
          size: 15,
          color: release == DemoRelease.pine
              ? theme.colors.error
              : theme.colors.mutedForeground,
        ),
        Flexible(child: Text(release.status, style: theme.typography.body.sm)),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 430;
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colors.border)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: FItem(
              onPress: () => context.push('/releases/${release.name}'),
              prefix: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colors.secondary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(release.icon, size: 18),
              ),
              title: Text(
                byApp ? release.app : '${release.app}  ${release.version}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    byApp
                        ? '${release.version} · ${release.stores}'
                        : release.stores,
                  ),
                  if (compact) status,
                ],
              ),
              details: compact ? null : status,
              suffix: const Icon(FLucideIcons.chevronRight, size: 16),
            ),
          ),
        );
      },
    );
  }
}

class ReleaseDetailsPage extends StatelessWidget {
  const ReleaseDetailsPage(this.release, {super.key});

  final DemoRelease? release;

  @override
  Widget build(BuildContext context) {
    final task = release;
    return PublisherPage(
      title: task?.app ?? '找不到示例任务',
      backTo: '/releases',
      example: true,
      backLabel: '返回列表',
      children: [
        if (task != null) ...[
          Text(
            '版本 ${task.version} · ${task.stores}',
            style: context.theme.typography.body.md,
          ),
          const SizedBox(height: 16),
          for (final channel in task.channels)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: context.theme.colors.border),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          channel.store,
                          style: context.theme.typography.body.md.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          channel.file,
                          style: context.theme.typography.body.sm.copyWith(
                            color: context.theme.colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                    FBadge(variant: .secondary, child: Text(channel.status)),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
