import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/publishing.dart';
import '../../../data/models/release_tasks.dart';
import '../../../data/repositories/releases/release_queue.dart';
import '../../../data/models/review.dart';
import '../../shared/action_row.dart';
import '../../shared/feedback.dart';
import '../../shared/option_button.dart';
import '../publish/publish_view_model.dart';
import '../packages/library_view_model.dart';
import 'release_date.dart';

class ReviewPanel extends ConsumerStatefulWidget {
  const ReviewPanel(this.queue, this.job, this.history, {super.key});
  final VoidCallback history;
  final ReleaseQueue queue;
  final ReleaseTask job;
  @override
  ConsumerState<ReviewPanel> createState() => _ReviewPanelState();
}

class _ReviewPanelState extends ConsumerState<ReviewPanel> {
  ReleaseTask get job => widget.job;
  ReleaseQueue get q => widget.queue;
  String? error;
  int? releaseRevision;
  bool busy = false;

  Future<void> run(Future<void> Function() doWork) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await doWork();
    } catch (e) {
      if (mounted) error = e is DraftError ? e.message : '操作未完成，请核对记录后重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openStore() async {
    final host = switch (job.market) {
      Market.apple => 'appstoreconnect.apple.com',
      Market.huawei => 'developer.huawei.com',
      Market.honor => 'developer.honor.com',
      Market.xiaomi => 'dev.mi.com',
      Market.oppo => 'open.oppomobile.com',
      Market.vivo => 'dev.vivo.com.cn',
      Market.tencent => 'open.qq.com',
    };
    if (!await launchUrl(
      Uri.https(host, '/'),
      mode: LaunchMode.externalApplication,
    )) {
      throw DraftError('请在浏览器中打开 $host');
    }
  }

  Future<void> repair(ReleaseTask j, String details) async {
    final vm = ref.read(publishProvider(j.app));
    if (vm.unsaved || vm.busy) {
      throw const DraftError('草稿正在保存或预检，请先完成当前编辑');
    }
    final draft = vm.repo.read(j.app);
    final existing = draft.rows
        .where((t) => t.market == j.market && t.identifier == j.identifier)
        .firstOrNull;
    final confirmed = await confirmAction(
      context,
      '带回草稿',
      [
        details,
        '保留通用说明和其他目标。修改资料或换包后需重新预检并确认。',
        if (existing != null) ...[
          '当前草稿 · ${existing.action.label}\n${existing.notes ?? draft.notes}\n${existing.hashes.whereType<String>().join(" / ")}',
          '驳回目标 · ${j.action.label}\n${j.notes}\n${j.files.map((f) => f.hash).join(" / ")}',
          '替换会覆盖此目标的安装包和设置。',
        ],
      ].join('\n\n'),
      action: existing == null ? '确认带回草稿' : '替换此目标',
      destructive: existing != null,
      cancel: existing == null ? '取消' : '保留原草稿',
    );
    if (!confirmed || !mounted) return;
    ref
        .read(publishProvider(j.app))
        .restoreRejected(
          j.id,
          revision: draft.revision,
          reviewRevision: j.review!.revision,
          replace: existing != null,
        );
    context.go('/publish/${j.app}', extra: true);
  }

  Future<void> finish(ReleaseTask j, String details) async {
    if (await confirmAction(
      context,
      '结束处理',
      '$details\n\n此条驳回记录将移出待办，保留驳回原因和操作记录。已有草稿、其他任务和商店状态不变。',
      destructive: false,
    )) {
      q.finishRejection(j.id, revision: j.review!.revision);
    }
  }

  Future<void> record(ReleaseTask target, String title) async {
    final review = target.review!;
    final builds = target.files.length == 1
        ? '构建号 ${target.builds}'
        : target.files
              .map((file) => '${file.role} 位 · ${file.build}')
              .join(' / ');
    ReviewStage? decision;
    var note = '';
    String? problem;
    await showPublisherDialog<void>(
      context,
      title,
      (dialog) => StatefulBuilder(
        builder: (context, update) {
          final theme = context.theme;
          final muted = theme.typography.body.sm.copyWith(
            color: theme.colors.mutedForeground,
          );
          final invalidNote = note.isNotEmpty && !safeReviewText(note);
          void save() {
            try {
              final library = mounted
                  ? ref.read(libraryProvider).value?.library
                  : null;
              if (library?.apps.containsKey(target.app) != true ||
                  q.review(target.id)?.revision != review.revision) {
                throw const DraftError('记录已更新，请关闭后重新核对。');
              }
              q.recordReview(
                target.id,
                revision: review.revision,
                identifier: target.identifier,
                version: target.version,
                builds: target.builds,
                stage: decision!,
                note: note,
              );
              Navigator.pop(dialog);
            } catch (e) {
              update(() => problem = e is DraftError ? e.message : '保存失败，请重试。');
            }
          }

          return dialogContent(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    '${target.title} · ${target.version}（$builds）',
                    style: theme.typography.display.lg,
                  ),
                  Text(
                    '${target.market.label} · ${target.alias} #${target.account}',
                    style: muted,
                  ),
                  Text(
                    [
                      target.identifier,
                      if (target.remote != target.identifier)
                        'ID ${target.remote}',
                    ].join(' · '),
                    style: muted,
                  ),
                ],
              ),
              Text(
                target.files.length > 1
                    ? '请核对商店后台的两个构建号，再选择状态。'
                    : '请按商店后台显示的状态选择。',
              ),
              RadioOptions<ReviewStage>(
                optionWidth: 72,
                value: decision,
                options: {
                  for (final stage in [
                    ReviewStage.reviewing,
                    ReviewStage.listed,
                    ReviewStage.rejected,
                  ])
                    stage: stage.label,
                },
                onChange: (stage) => update(() => decision = stage),
              ),
              FTextField(
                hint: decision == ReviewStage.rejected ? '驳回原因（选填）' : '备注（选填）',
                maxLength: 300,
                control: .managed(
                  onChange: (value) => update(() => note = value.text.trim()),
                ),
                error: invalidNote ? const Text('备注限 300 字，不能含网址或凭证') : null,
              ),
              Text('仅保存到本机，不会提交审核或上架。', style: muted),
              if (problem != null) errorAlert(problem!),
            ],
            actions: [
              OptionButton('取消', false, () => Navigator.pop(dialog)),
              OptionButton.action(
                '确认保存',
                true,
                decision == null || invalidNote ? null : save,
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final j = job, r = j.review!, theme = context.theme;
    final deleted =
        ref.watch(libraryProvider).value?.library.apps.containsKey(j.app) ==
        false;
    final waiting = busy || q.reviewing(j.id);
    final limited = r.limited > q.now;
    final quiet = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final details =
        '${j.title} · ${j.market.label} ${j.market.platform} · ${j.alias} #${j.account}\n${j.identifier} · ${j.remote} · ${j.version} (${j.builds})';
    final changed = releaseRevision != null && releaseRevision != r.revision;
    final canRecord =
        r.resolution == null &&
        (!r.stage.finished || r.source == Evidence.manual);
    final release = r.canRelease && j.action == PublishAction.manual;
    final rejected = r.stage == ReviewStage.rejected && r.resolution == null;
    final manualFirst = r.stage.attention || limited;
    final manualLabel = r.source == Evidence.manual ? '更正人工记录' : '人工核实';
    final manual = waiting ? null : () => record(j, manualLabel);
    final refresh = waiting || limited
        ? null
        : () => run(() => q.refreshReview(j.id));
    final refreshLabel = waiting ? '正在核对…' : '刷新审核状态';
    void store() => run(openStore);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const FDivider(),
        Text('审核与上架 · ${r.stage.label}', style: theme.typography.display.lg),
        Text('${r.source.label} · ${j.version} (${j.builds})', style: quiet),
        if (r.resolution?.batch case final batch? when q.summary(batch) != null)
          Align(
            alignment: Alignment.centerLeft,
            child: OptionButton(
              '查看新批次 #$batch',
              false,
              () => context.push('/releases/batch/$batch'),
            ),
          ),
        if (r.detail.isNotEmpty) Text(r.detail),
        if (r.intent case final at?)
          Text(
            '上架请求 · ${releaseDate(at)}${r.receipt == null ? "" : " · ${r.receipt}"}',
            style: quiet,
          ),
        if (r.checked > 0)
          Text('最近核实 · ${releaseDate(r.checked)}', style: quiet),
        if (r.due > 0) Text('下次查询 · ${releaseDate(r.due)}', style: quiet),
        if (r.error.isNotEmpty) errorAlert(r.error),
        if (limited) Text('商店限流至 ${releaseDate(r.limited)}'),
        if (deleted) ...[
          const Text('本地应用已删除，仅保留发布记录。'),
          Align(
            alignment: Alignment.centerLeft,
            child: OptionButton('操作记录', false, widget.history),
          ),
        ] else if (releaseRevision == null)
          ActionRow(
            label: '更多审核操作 · ${j.market.label} #${j.account}',
            more: [
              if (release && canRecord)
                (manualLabel, FLucideIcons.pencil, manual),
              if (rejected && canRecord) ...[
                (refreshLabel, FLucideIcons.refreshCw, refresh),
                (
                  '结束处理',
                  FLucideIcons.circleCheck,
                  waiting ? null : () => run(() => finish(j, details)),
                ),
              ],
              if (canRecord || rejected) ...[
                ('打开商店后台', FLucideIcons.externalLink, store),
                ('操作记录', FLucideIcons.history, widget.history),
              ],
            ],
            children: [
              if (release)
                OptionButton.action(
                  '立即上架',
                  true,
                  waiting || limited
                      ? null
                      : () => run(() async {
                          await q.refreshReview(j.id);
                          if (!mounted) return;
                          final latest = q.review(j.id)!;
                          if (!latest.canRelease) {
                            throw const DraftError('商店状态已变化，请重新核对');
                          }
                          releaseRevision = latest.revision;
                        }),
                )
              else if (rejected)
                OptionButton.action(
                  '带回草稿',
                  true,
                  waiting ? null : () => run(() => repair(j, details)),
                ),
              if (canRecord && !release)
                OptionButton.action(
                  manualLabel,
                  manualFirst && !rejected,
                  manual,
                ),
              if (canRecord && !rejected)
                OptionButton.action(
                  refreshLabel,
                  !release && !manualFirst,
                  refresh,
                ),
              if (!canRecord && !rejected) ...[
                OptionButton('打开商店后台', false, store),
                OptionButton('操作记录', false, widget.history),
              ],
            ],
          )
        else ...[
          Text(details),
          if (changed)
            const FAlert(title: Text('记录已更新，请返回重新核对。'))
          else
            const FAlert(title: Text('请核对账号和构建号。确认后将向商店申请上架此版本。')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!changed)
                OptionButton.action(
                  '确认真实上架',
                  true,
                  waiting || limited
                      ? null
                      : () => run(() async {
                          await q.releaseVersion(
                            j.id,
                            revision: releaseRevision!,
                          );
                          if (mounted) releaseRevision = null;
                        }),
                ),
              OptionButton(
                '取消',
                false,
                waiting
                    ? null
                    : () => setState(() {
                        releaseRevision = null;
                        error = null;
                      }),
              ),
            ],
          ),
        ],
        if (error != null) errorAlert(error!),
      ],
    );
  }
}
