import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../app/local_repositories.dart';
import '../../shared/option_button.dart';
import 'release_date.dart';

class QueueList extends ConsumerStatefulWidget {
  const QueueList({this.home = false, this.appId, super.key});
  final bool home;
  final int? appId;
  @override
  ConsumerState<QueueList> createState() => _QueueListState();
}

class _QueueListState extends ConsumerState<QueueList> {
  int? app;
  Market? market;
  String? status;
  bool filters = false;
  int page = 0;
  bool get home => widget.home;
  int? get appId => widget.appId;
  @override
  Widget build(BuildContext context) {
    final q = ref.watch(queueProvider);
    if (q == null) return const SizedBox.shrink();
    return StreamBuilder<void>(
      stream: q.updates,
      builder: (context, _) {
        final (
          :total,
          :pending,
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
          filters: filters,
          home: home,
          page: page,
        );
        if ((home || appId != null) && total == 0) {
          return const SizedBox.shrink();
        }
        final compact = home && status == null;
        return Padding(
          padding: EdgeInsets.only(
            top: home || appId != null ? 20 : 0,
            bottom: 16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '发布队列 · $total 批',
                    style: context.theme.typography.display.lg,
                  ),
                  OptionButton(
                    '队列设置',
                    false,
                    () => context.push('/releases/settings'),
                  ),
                ],
              ),
              if (total > 0) ...[
                if (pending > 0)
                  Text(
                    '待办 $pending 批',
                    style: context.theme.typography.body.sm,
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (!home && appId == null)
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
                  subtitle: const Text('前往工作台导入安装包'),
                  suffix: const Icon(FLucideIcons.chevronRight),
                  onPress: () => context.go('/'),
                ),
              if (!compact && pages > 1)
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OptionButton(
                      '上一页',
                      false,
                      current == 0
                          ? null
                          : () => setState(() => page = current - 1),
                    ),
                    Text('第 ${current + 1} / $pages 页 · $matched 批'),
                    OptionButton(
                      '下一页',
                      false,
                      current + 1 >= pages
                          ? null
                          : () => setState(() => page = current + 1),
                    ),
                  ],
                ),
              for (final b in visible)
                FItem(
                  prefix: Icon(
                    b.attention
                        ? FLucideIcons.circleAlert
                        : FLucideIcons.package,
                  ),
                  title: Text(
                    '${b.name} · ${versions[b.id]}  #${b.id}',
                    maxLines: 5,
                  ),
                  subtitle: Text(
                    '${b.summary}\n${releaseDate(b.created)} · ${b.jobs.length} 个目标',
                    maxLines: 10,
                  ),
                  suffix: const Icon(FLucideIcons.chevronRight),
                  onPress: () => context.push('/releases/batch/${b.id}'),
                ),
              if (home && total > 4)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OptionButton(
                    '全部批次',
                    false,
                    () => context.go('/releases'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
