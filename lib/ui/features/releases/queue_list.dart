import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/release_tasks.dart';
import '../../../app/local_repositories.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import 'queue_settings_dialog.dart';
import 'release_date.dart';

class QueueList extends ConsumerStatefulWidget {
  const QueueList({this.headerBuilder, this.appId, super.key});
  final Widget Function(BatchSummary? first)? headerBuilder;
  final int? appId;
  @override
  ConsumerState<QueueList> createState() => _QueueListState();
}

class _QueueListState extends ConsumerState<QueueList> {
  int? app;
  BatchGroup? group;
  Market? market;
  String? status;
  bool filters = false;
  int page = 0;
  int? get appId => widget.appId;
  @override
  Widget build(BuildContext context) {
    final q = ref.watch(queueProvider);
    if (q == null) {
      return widget.headerBuilder?.call(null) ??
          const LocalDataStatus('正在打开队列…');
    }
    return StreamBuilder<void>(
      stream: q.updates,
      builder: (context, _) {
        final (
          :total,
          :pending,
          :active,
          :matched,
          :pages,
          :current,
          :states,
          :apps,
          :channels,
          :visible,
          :versions,
        ) = q.historyPage(
          appId: appId,
          app: app,
          market: market,
          status: status,
          group: group,
          filters: filters,
          page: page,
        );
        final header = widget.headerBuilder?.call(active);
        if (appId != null && total == 0 && q.error == null) {
          return header ?? const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header != null) ...[header, const SizedBox(height: 22)],
              SectionHeading(
                '发布队列 · $total 批',
                action: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (appId == null)
                      OptionButton(
                        filters ? '收起筛选' : '筛选批次',
                        filters,
                        () => setState(() {
                          filters = !filters;
                          app = null;
                          market = null;
                          page = 0;
                          status = null;
                        }),
                      ),
                    if (appId != null)
                      FButton(
                        size: .sm,
                        mainAxisSize: .min,
                        variant: .ghost,
                        onPress: () => showQueueSettings(context),
                        prefix: const Icon(FLucideIcons.settings2),
                        child: const Text('队列设置'),
                      )
                    else
                      OptionButton(
                        '队列设置',
                        false,
                        () => showQueueSettings(context),
                      ),
                  ],
                ),
              ),
              if (total > 0) ...[
                if (appId == null) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final item in <BatchGroup?>[
                        null,
                        ...BatchGroup.values,
                      ])
                        OptionButton(
                          item?.label ?? '全部',
                          group == item,
                          () => setState(() {
                            group = item;
                            page = 0;
                            status = null;
                          }),
                        ),
                      if (group != null ||
                          status != null ||
                          app != null ||
                          market != null)
                        OptionButton(
                          '清除筛选',
                          false,
                          () => setState(() {
                            group = null;
                            app = null;
                            market = null;
                            status = null;
                            page = 0;
                          }),
                        ),
                    ],
                  ),
                ],
                if (pending > 0 && appId != null)
                  Text(
                    '待办 $pending 批',
                    style: context.theme.typography.body.sm,
                  ),
                if (states.isNotEmpty || status != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    '按目标状态筛选',
                    style: context.theme.typography.body.sm.copyWith(
                      color: context.theme.colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final e in states.entries)
                        OptionButton(
                          '${e.key} · ${e.value}',
                          status == e.key,
                          () => setState(() {
                            page = 0;
                            status = status == e.key ? null : e.key;
                          }),
                        ),
                      if (status != null)
                        OptionButton(
                          '清除状态筛选',
                          false,
                          () => setState(() {
                            page = 0;
                            status = null;
                          }),
                        ),
                    ],
                  ),
                ],
                if (filters) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final m in channels)
                        OptionButton(
                          m.label,
                          market == m,
                          () => setState(() {
                            market = market == m ? null : m;
                            page = 0;
                            status = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final entry in apps.entries)
                        OptionButton(
                          '${entry.value.runes.length > 10 ? "${String.fromCharCodes(entry.value.runes.take(10))}…" : entry.value} #${entry.key}',
                          app == entry.key,
                          () => setState(() {
                            app = app == entry.key ? null : entry.key;
                            page = 0;
                            status = null;
                          }),
                        ),
                    ],
                  ),
                ],
                if (matched == 0) const Text('没有符合条件的批次，请调整筛选。'),
                const SizedBox(height: 8),
              ],
              if (q.error case final String error)
                FItem(
                  title: Text(error),
                  subtitle: const Text('点击重试'),
                  suffix: const Icon(FLucideIcons.refreshCw),
                  onPress: q.restart,
                ),
              if (total == 0)
                FItem(
                  title: const Text('还没有发布记录'),
                  subtitle: const Text('前往应用管理发布新版本'),
                  suffix: const Icon(FLucideIcons.chevronRight),
                  onPress: () => context.go('/'),
                ),
              if (pages > 1) ...[
                Center(
                  child: Text(
                    '第 ${current + 1} / $pages 页 · $matched 批',
                    style: context.theme.typography.body.sm,
                  ),
                ),
                const SizedBox(height: 6),
                LayoutBuilder(
                  builder: (context, bounds) {
                    final compact = bounds.maxWidth < 360;
                    return FPagination(
                      control: .lifted(
                        page: current,
                        pages: pages,
                        siblings: compact ? 0 : 1,
                        showEdges: !compact,
                        onChange: (next) => setState(() => page = next),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
              ],
              if (visible.isNotEmpty)
                FCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, b) in visible.indexed) ...[
                        if (i > 0)
                          FDivider(
                            style: .delta(padding: .value(EdgeInsets.zero)),
                          ),
                        _batch(context, b, versions[b.id] ?? '版本记录异常'),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _batch(BuildContext context, BatchSummary b, String version) {
    final theme = context.theme;
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final title = Text(
      appId == null ? '${b.name} · $version  #${b.id}' : '$version  #${b.id}',
      style: theme.typography.body.md.copyWith(fontWeight: .w600),
      maxLines: 5,
    );
    final channels = Text(
      '${b.jobs.length} 个目标 · ${b.jobs.map((j) => j.market.label).toSet().join("、")}',
      style: muted,
      maxLines: 5,
    );
    final date = Text(releaseDate(b.created), style: muted);
    final status = Text(
      '${b.group.label} · ${b.summary}',
      maxLines: 10,
      style: theme.typography.body.sm.copyWith(
        color: b.attention ? theme.colors.error : theme.colors.foreground,
      ),
    );
    return FItem(
      key: ValueKey(b.id),
      style: .delta(
        padding: .value(
          const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        ),
        backgroundColor: FVariants(null, variants: const {}),
        contentDecoration: .delta([
          .base(.shapeDelta(color: theme.colors.card)),
        ]),
      ),
      prefix: Icon(switch (b.group) {
        BatchGroup.attention => FLucideIcons.circleAlert,
        BatchGroup.running => FLucideIcons.clock,
        BatchGroup.finished => FLucideIcons.history,
      }, color: b.attention ? theme.colors.error : null),
      title: LayoutBuilder(
        builder: (context, size) {
          if (size.maxWidth < MediaQuery.textScalerOf(context).scale(600)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [title, status, channels, date],
            );
          }
          return Row(
            spacing: 16,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [title, channels],
                ),
              ),
              Expanded(child: status),
              date,
            ],
          );
        },
      ),
      suffix: const Icon(FLucideIcons.chevronRight),
      onPress: () => context.push('/releases/batch/${b.id}'),
    );
  }
}
