import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/release_tasks.dart';
import '../../../data/repositories/releases/release_queue.dart';
import '../../../app/local_repositories.dart';
import '../../publisher_shell.dart';
import '../../shared/action_row.dart';
import '../../shared/feedback.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import 'delete_records.dart';
import 'job_panel.dart';
import 'queue_settings_dialog.dart';
import 'release_date.dart';

String _builds(ReleaseBatch batch) =>
    batch.jobs.map((j) => j.version).toSet().join(' / ');

class BatchPage extends ConsumerWidget {
  const BatchPage(this.id, {super.key});
  final int id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(queueProvider);
    if (queue == null) {
      return const PublisherPage(
        title: '任务详情',
        backTo: '/releases',
        children: [LocalDataStatus('正在打开队列…')],
      );
    }
    return StreamBuilder<void>(
      stream: queue.updates,
      builder: (context, _) {
        final ReleaseBatch? b;
        try {
          b = queue.batch(id);
        } catch (_) {
          return const PublisherPage(
            title: '任务详情',
            backTo: '/releases',
            children: [Text('无法读取此批次，请检查本地库和发布确认记录。')],
          );
        }
        if (b == null) {
          return const PublisherPage(
            title: '任务详情',
            backTo: '/releases',
            children: [Text('未找到此批次')],
          );
        }
        final settings = queue.settings;
        final muted = context.theme.typography.body.sm.copyWith(
          color: context.theme.colors.mutedForeground,
        );
        return PublisherPage(
          title: '任务详情 · #$id',
          backTo: '/releases',
          children: [
            SectionHeading(
              '${b.name} · ${_builds(b)}',
              action: _BatchControls(queue, b),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  b.summary,
                  style: context.theme.typography.body.md.copyWith(
                    fontWeight: .w600,
                  ),
                ),
                Text('${b.jobs.length} 个目标', style: muted),
                Text(releaseDate(b.created), style: muted),
                Text(
                  '最多并行 ${settings.parallel} 个任务 · 自动重试上限 ${settings.retries} 次',
                  style: muted,
                ),
              ],
            ),
            if (queue.error case final String error)
              retryItem(error, queue.restart),
            const SizedBox(height: 16),
            PlatformPanels(
              children: [
                for (final j in b.jobs) JobPanel(queue, j, key: ValueKey(j.id)),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _BatchControls extends StatefulWidget {
  const _BatchControls(this.queue, this.batch);
  final ReleaseQueue queue;
  final ReleaseBatch batch;
  @override
  State<_BatchControls> createState() => _BatchControlState();
}

class _BatchControlState extends State<_BatchControls> {
  String? error;
  @override
  Widget build(BuildContext context) {
    final b = widget.batch, q = widget.queue;
    final pending = b.jobs
        .where((j) => !j.phase.terminal && !j.stopped)
        .toList();
    void run(void Function() action) {
      try {
        action();
        setState(() {
          error = null;
        });
      } catch (_) {
        setState(() => error = '操作未完成，请重新核对任务');
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (pending.isEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              queueSettingsButton(context),
              if (q.summary(b.id) case final batch? when batch.canDelete)
                FButton(
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: .min,
                  prefix: const Icon(FLucideIcons.trash2),
                  onPress: () async {
                    if (await deleteRecords(context, q, [batch]) &&
                        context.mounted) {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/releases');
                      }
                    }
                  },
                  child: const Text('删除记录'),
                ),
            ],
          )
        else
          ActionRow(
            label: '更多批次操作',
            more: [
              (
                '队列设置',
                FLucideIcons.settings2,
                () => showQueueSettings(context),
              ),
            ],
            danger: (
              '取消批次',
              FLucideIcons.circleX,
              () async {
                final details = [
                  '将停止 ${pending.map((j) => "${j.market.label} · ${j.identifier}").join("、")} 的后续操作。已发出的请求仍需核实，已提交的审核不会撤回。',
                  for (final j in b.jobs.where(
                    (j) => j.phase.uncertain || j.phase == TaskPhase.submitted,
                  ))
                    '${j.market.label} · ${j.identifier} · ${j.phase.label} · ${j.receipt ?? (j.next?.name ?? "提审")}',
                ];
                if (await confirmAction(
                      context,
                      '取消批次 #${b.id}',
                      details.join('\n'),
                      action: '确认取消批次',
                    ) &&
                    mounted) {
                  run(() => q.cancel(b.id));
                }
              },
            ),
            children: [
              OptionButton.action(
                b.paused ? '恢复批次' : '暂停批次',
                b.paused,
                () => run(() => q.pause(b.id, !b.paused)),
              ),
            ],
          ),
        if (error != null) errorAlert(error!),
      ],
    );
  }
}
