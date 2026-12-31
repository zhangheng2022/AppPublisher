import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/release_tasks.dart';
import '../../../app/local_repositories.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import 'batch_badge.dart';
import 'delete_records.dart';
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
  bool selecting = false;
  final selected = <int>{};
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
        ) = q.historyPage(
          appId: appId,
          app: app,
          market: market,
          status: status,
          group: group,
          filters: filters || appId == null && status != null,
          page: page,
        );
        final versions = visible.isEmpty ? null : q.versions(visible);
        Widget title(BatchSummary b, {TextStyle? style}) => FutureBuilder(
          key: ValueKey((versions, b.id)),
          future: versions,
          builder: (context, result) {
            final version = result.hasError
                ? '版本读取失败，请刷新'
                : result.data?[b.id] ?? '正在读取版本…';
            final prefix = appId == null || selecting ? '${b.name} · ' : '';
            return Text('$prefix$version  #${b.id}', style: style, maxLines: 5);
          },
        );
        final header = widget.headerBuilder?.call(active);
        final eligible = visible.where((b) => b.canDelete).toList();
        final chosen = eligible.where((b) => selected.contains(b.id)).toList();
        void toggleSelection() => setState(() {
          selecting = !selecting;
          selected.clear();
        });
        if (appId != null && total == 0 && q.error == null) {
          return header ?? const SizedBox.shrink();
        }
        Widget filterRow(String label, List<Widget> options) {
          final title = Text(
            label,
            style: context.theme.typography.body.sm.copyWith(
              color: context.theme.colors.mutedForeground,
            ),
          );
          final buttons = Wrap(spacing: 8, runSpacing: 6, children: options);
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: LayoutBuilder(
              builder: (context, size) {
                final scaler = MediaQuery.textScalerOf(context);
                if (size.maxWidth < scaler.scale(440)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [title, buttons],
                  );
                }
                return Row(
                  children: [
                    SizedBox(width: scaler.scale(72), child: title),
                    Expanded(child: buttons),
                  ],
                );
              },
            ),
          );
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
                    if (appId == null && total > 0) ...[
                      FButton(
                        size: .sm,
                        mainAxisSize: .min,
                        variant: .outline,
                        onPress: toggleSelection,
                        child: Text(selecting ? '取消选择' : '批量删除'),
                      ),
                      FButton(
                        size: .sm,
                        mainAxisSize: .min,
                        variant: filters ? .secondary : .outline,
                        selected: filters,
                        prefix: const Icon(FLucideIcons.listFilter),
                        onPress: () => setState(() => filters = !filters),
                        child: Text(filters ? '收起筛选' : '筛选批次'),
                      ),
                    ],
                    queueSettingsButton(context),
                  ],
                ),
              ),
              if (total > 0) ...[
                if (appId == null)
                  filterRow('批次状态', [
                    for (final item in <BatchGroup?>[
                      null,
                      ...BatchGroup.values,
                    ])
                      OptionButton(
                        item?.label ?? '全部',
                        group == item,
                        () => setState(() {
                          group = item;
                          selected.clear();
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
                          selected.clear();
                          app = null;
                          market = null;
                          status = null;
                          page = 0;
                        }),
                      ),
                  ]),
                if (pending > 0 && appId != null)
                  Text(
                    '待办 $pending 批',
                    style: context.theme.typography.body.sm,
                  ),
                if (filters || market != null)
                  filterRow('渠道', [
                    for (final m in channels)
                      if (filters || market == m)
                        OptionButton(
                          m.label,
                          market == m,
                          () => setState(() {
                            market = market == m ? null : m;
                            selected.clear();
                            page = 0;
                            status = null;
                          }),
                        ),
                  ]),
                if (filters || app != null)
                  filterRow('应用', [
                    for (final entry in apps.entries)
                      if (filters || app == entry.key)
                        OptionButton(
                          '${entry.value.runes.length > 10 ? "${String.fromCharCodes(entry.value.runes.take(10))}…" : entry.value} #${entry.key}',
                          app == entry.key,
                          () => setState(() {
                            app = app == entry.key ? null : entry.key;
                            selected.clear();
                            page = 0;
                            status = null;
                          }),
                        ),
                  ]),
                if (states.isNotEmpty || status != null)
                  filterRow('目标状态', [
                    for (final label in {
                      if (appId != null || filters || status == null)
                        ...states.keys,
                      ?status,
                    })
                      OptionButton(
                        '$label · ${states[label] ?? 0}',
                        status == label,
                        () => setState(() {
                          page = 0;
                          status = status == label ? null : label;
                          selected.clear();
                        }),
                      ),
                  ]),
                const SizedBox(height: 12),
                if (versions != null)
                  FutureBuilder(
                    future: versions,
                    builder: (context, result) => result.hasError
                        ? OptionButton('重新读取版本', false, () => setState(() {}))
                        : const SizedBox.shrink(),
                  ),
                if (matched == 0) const Text('没有符合条件的批次，请调整筛选。'),
              ],
              if (q.error case final String error) retryItem(error, q.restart),
              if (total == 0 && q.error == null) ...[
                const SizedBox(height: 12),
                TaskPanel(
                  children: [
                    DetailRow(
                      icon: const Icon(FLucideIcons.history),
                      title: '还没有发布记录',
                      description: '发布新版本后，可在这里跟踪上传与审核进度。',
                      action: FButton(
                        variant: .outline,
                        mainAxisSize: .min,
                        suffix: const Icon(FLucideIcons.arrowRight),
                        onPress: () => context.go('/'),
                        child: const Text('前往应用管理'),
                      ),
                    ),
                  ],
                ),
              ],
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
                        onChange: (next) => setState(() {
                          selected.clear();
                          page = next;
                        }),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
              ],
              if (selecting && visible.isNotEmpty)
                TaskPanel(
                  children: [
                    SectionHeading(
                      '本页可删除 ${eligible.length} 批',
                      action: FButton(
                        size: .sm,
                        mainAxisSize: .min,
                        variant: .destructive,
                        onPress: chosen.isEmpty
                            ? null
                            : () async {
                                if (await deleteRecords(context, q, chosen) &&
                                    mounted) {
                                  toggleSelection();
                                }
                              },
                        child: Text('删除所选（${chosen.length}）'),
                      ),
                    ),
                    FCheckbox(
                      label: const Text('全选本页可删除的批次'),
                      enabled: eligible.isNotEmpty,
                      value:
                          eligible.isNotEmpty &&
                          chosen.length == eligible.length,
                      onChange: (checked) => setState(() {
                        selected.clear();
                        if (checked) selected.addAll(eligible.map((b) => b.id));
                      }),
                    ),
                    FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
                    for (final b in visible)
                      FCheckbox(
                        key: ValueKey(b.id),
                        enabled: b.canDelete,
                        value: b.canDelete && selected.contains(b.id),
                        label: title(b),
                        description: Text(
                          '${releaseDate(b.created)} · ${b.channels} · ${b.summary}${b.canDelete ? "" : " · 未结束，无法删除"}',
                          maxLines: 6,
                        ),
                        onChange: (checked) => setState(() {
                          if (checked) {
                            selected.add(b.id);
                          } else {
                            selected.remove(b.id);
                          }
                        }),
                      ),
                  ],
                )
              else if (visible.isNotEmpty)
                ItemCard(
                  children: [
                    for (final b in visible)
                      _batch(
                        context,
                        b,
                        title(
                          b,
                          style: context.theme.typography.body.md.copyWith(
                            fontWeight: .w600,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _batch(BuildContext context, BatchSummary b, Widget title) {
    final theme = context.theme;
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );

    final channels = Text(
      '${b.jobs.length} 个目标 · ${b.channels}',
      style: muted,
      maxLines: 5,
    );
    final date = Text(releaseDate(b.created), style: muted);
    final status = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        BatchBadge(b.group),
        Text(b.summary, style: theme.typography.body.sm),
      ],
    );
    return FItem(
      key: ValueKey(b.id),
      style: cardItemStyle(context),
      title: LayoutBuilder(
        builder: (context, size) {
          if (size.maxWidth < MediaQuery.textScalerOf(context).scale(600)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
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
