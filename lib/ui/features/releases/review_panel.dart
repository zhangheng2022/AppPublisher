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
import '../../shared/option_button.dart';
import '../publish/publish_view_model.dart';
import '../packages/library_view_model.dart';
import 'release_date.dart';

enum _ReviewAction { manual, release, repair }

class ReviewPanel extends ConsumerStatefulWidget {
  const ReviewPanel(this.queue, this.job, {super.key});
  final ReleaseQueue queue;
  final ReleaseTask job;
  @override
  ConsumerState<ReviewPanel> createState() => _ReviewPanelState();
}

class _ReviewPanelState extends ConsumerState<ReviewPanel> {
  final identifier = TextEditingController(),
      version = TextEditingController(),
      builds = TextEditingController(),
      note = TextEditingController();
  ReleaseTask get job => widget.job;
  ReleaseQueue get q => widget.queue;
  _ReviewAction? action;
  ReviewStage? decision;
  String? error;
  int? revision;
  PublishDraft? draft;
  bool busy = false;

  @override
  void dispose() {
    identifier.dispose();
    version.dispose();
    builds.dispose();
    note.dispose();
    super.dispose();
  }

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

  void reset() {
    action = null;
    decision = null;
    revision = null;
    error = null;
    draft = null;
    identifier.clear();
    version.clear();
    builds.clear();
    note.clear();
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
    final existing = draft?.rows
        .where((t) => t.market == j.market && t.identifier == j.identifier)
        .firstOrNull;
    final changed = revision != null && revision != r.revision;
    final controls = <_ReviewAction, String>{
      if (r.canRelease && j.action == PublishAction.manual)
        _ReviewAction.release: '立即上架',
      if (r.stage == ReviewStage.rejected) _ReviewAction.repair: '带回草稿',
      if (!r.stage.finished || r.source == Evidence.manual)
        _ReviewAction.manual: r.source == Evidence.manual ? '更正人工记录' : '人工核实',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const FDivider(),
        Text(
          '审核与上架 · ${r.stage.label}',
          style: theme.typography.display.lg.copyWith(fontWeight: .w600),
        ),
        Text('${r.source.label} · ${j.version} (${j.builds})', style: quiet),
        if (r.detail.isNotEmpty) Text(r.detail),
        if (r.intent case final at?)
          Text(
            '上架请求 · ${releaseDate(at)}${r.receipt == null ? "" : " · ${r.receipt}"}',
            style: quiet,
          ),
        if (r.checked > 0)
          Text('最近核实 · ${releaseDate(r.checked)}', style: quiet),
        if (r.due > 0) Text('下次查询 · ${releaseDate(r.due)}', style: quiet),
        if (r.error.isNotEmpty)
          Text(r.error, style: TextStyle(color: theme.colors.error)),
        if (limited) Text('商店限流至 ${releaseDate(r.limited)}'),
        if (deleted)
          const Text('本地应用已删除，仅保留发布记录。')
        else if (action == null)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (j.market != Market.xiaomi &&
                  (!r.stage.finished || r.source == Evidence.manual))
                OptionButton(
                  waiting ? '正在核对…' : '刷新审核状态',
                  false,
                  waiting || limited
                      ? null
                      : () => run(() => q.refreshReview(j.id)),
                ),
              OptionButton('打开商店后台', false, () => run(openStore)),
              for (final entry in controls.entries)
                OptionButton.action(
                  entry.value,
                  entry.key == _ReviewAction.release,
                  waiting || (limited && entry.key == _ReviewAction.release)
                      ? null
                      : () => run(() async {
                          if (entry.key == _ReviewAction.release) {
                            await q.refreshReview(j.id);
                            if (!mounted) return;
                            final latest = q.review(j.id)!;
                            if (!latest.canRelease) {
                              throw const DraftError('商店状态已变化，请重新核对');
                            }
                            revision = latest.revision;
                          } else {
                            revision = r.revision;
                            if (entry.key == _ReviewAction.repair) {
                              final vm = ref.read(publishProvider(j.app));
                              if (vm.unsaved || vm.busy) {
                                throw const DraftError('草稿正在保存或预检，请先完成当前编辑');
                              }
                              draft = vm.repo.read(j.app);
                            }
                          }
                          action = entry.key;
                        }),
                ),
            ],
          )
        else ...[
          Text(
            '${j.title} · ${j.market.label} ${j.market.platform} · ${j.alias} #${j.account}\n${j.identifier} · ${j.remote} · ${j.version} (${j.builds})',
          ),
          if (changed)
            const Text('记录已更新，请返回重新核对。')
          else if (action == _ReviewAction.release) ...[
            const Text('请核对账号和构建号。确认后将向商店申请上架此版本。'),
            Align(
              alignment: Alignment.centerLeft,
              child: OptionButton.action(
                '确认真实上架',
                true,
                waiting || limited
                    ? null
                    : () => run(() async {
                        await q.releaseVersion(j.id, revision: revision!);
                        if (mounted) reset();
                      }),
              ),
            ),
          ] else if (action == _ReviewAction.manual) ...[
            const Text('请先到商店核对版本。人工记录单独统计，不能用于上架。'),
            FTextField(
              label: const Text('完整包标识'),
              control: .managed(controller: identifier),
            ),
            FTextField(
              label: const Text('版本名称'),
              control: .managed(controller: version),
            ),
            FTextField(
              label: const Text('构建号（双包用 / 分隔）'),
              control: .managed(controller: builds),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final state in [
                  ReviewStage.reviewing,
                  ReviewStage.listed,
                  ReviewStage.rejected,
                ])
                  OptionButton(
                    state.label,
                    decision == state,
                    () => setState(() => decision = state),
                  ),
              ],
            ),
            FTextField(
              label: const Text('备注或驳回原因（选填）'),
              maxLength: 300,
              control: .managed(controller: note),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OptionButton.action(
                '保存核实结果',
                true,
                decision == null || waiting
                    ? null
                    : () => run(() async {
                        q.recordReview(
                          j.id,
                          revision: revision!,
                          identifier: identifier.text.trim(),
                          version: version.text.trim(),
                          builds: builds.text
                              .split('/')
                              .map((v) => v.trim())
                              .join(' / '),
                          stage: decision!,
                          note: note.text.trim(),
                        );
                        reset();
                      }),
              ),
            ),
          ] else if (action == _ReviewAction.repair) ...[
            const Text('保留通用说明和其他目标。换包后需重新预检并确认。'),
            if (existing != null) ...[
              Text(
                '当前草稿 · ${existing.action.label}\n${existing.notes ?? draft!.notes}\n${existing.hashes.whereType<String>().join(" / ")}',
              ),
              Text(
                '驳回目标 · ${j.action.label}\n${j.notes}\n${j.files.map((f) => f.hash).join(" / ")}',
              ),
              const Text('替换会覆盖此目标的安装包和设置。'),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: OptionButton(
                existing == null ? '确认带回草稿' : '替换此目标',
                false,
                waiting
                    ? null
                    : () => run(() async {
                        ref
                            .read(publishProvider(j.app))
                            .restoreRejected(
                              j.id,
                              revision: draft!.revision,
                              reviewRevision: revision!,
                              replace: existing != null,
                            );
                        reset();
                        context.go('/publish/${j.app}', extra: true);
                      }),
              ),
            ),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: OptionButton(
              existing == null ? '取消' : '保留原草稿',
              false,
              waiting ? null : () => setState(reset),
            ),
          ),
        ],
        if (error != null)
          Text(error!, style: TextStyle(color: theme.colors.error)),
      ],
    );
  }
}
