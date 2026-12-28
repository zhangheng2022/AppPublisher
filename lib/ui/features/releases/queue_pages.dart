import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/accounts.dart';
import '../../../data/review.dart';
import '../../../data/publishing.dart';
import '../../../data/release_tasks.dart';
import '../../../data/repositories/release_queue.dart';
import '../../../data/services/stores/validation.dart';
import '../../local_repositories.dart';
import '../../publisher_shell.dart';
import '../accounts/accounts_page.dart';
import '../packages/import_panel.dart';
import '../publish/publish_view_model.dart';

part 'review_panel.dart';

String _date(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 19);
String _builds(ReleaseBatch batch) =>
    batch.jobs.map((j) => j.version).toSet().join(' / ');

class QueueList extends ConsumerStatefulWidget {
  const QueueList({this.home = false, this.appId, super.key});
  final bool home;
  final int? appId;
  @override
  ConsumerState<QueueList> createState() => _QueueListState();
}

class _QueueListState extends ConsumerState<QueueList> {
  bool? live;
  int? app;
  Market? market;
  String? status;
  bool filters = false;
  static const _pageSize = 20;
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
        final all = q.tasks.batches(app: appId);
        if ((home || appId != null) && all.isEmpty) {
          return const SizedBox.shrink();
        }
        final legacy = home || appId != null ? null : q.tasks.legacy;
        final states = <String, int>{};
        final apps = {for (final batch in all) batch.app: batch.name};
        final channels = all.expand((b) => b.jobs).map((j) => j.market).toSet();
        final pending = [
          for (final v in [false, true])
            if (all.where((b) => b.live == v && b.attention).length case final n
                when n > 0)
              '${v ? "真实" : "模拟"}待办 $n 批',
        ];
        final mixed = all.any((b) => b.live) && all.any((b) => !b.live);
        final environment = mixed ? live ?? false : null;
        final scoped = all.where(
          (b) =>
              (environment == null || b.live == environment) &&
              (app == null || b.app == app),
        );
        final filtered = <ReleaseBatch>[];
        for (final b in scoped) {
          final jobs = b.jobs.where(
            (j) => market == null || j.market == market,
          );
          for (final j in jobs) {
            if (j.review != null || filters) {
              states.update(j.status, (n) => n + 1, ifAbsent: () => 1);
            }
          }
          if (jobs.any((j) => status == null || j.status == status)) {
            filtered.add(b);
          }
        }
        final compact = home && status == null;
        final pages = (filtered.length + _pageSize - 1) ~/ _pageSize;
        final current = page < pages ? page : 0;
        final visible = compact
            ? [
                ...filtered.where((b) => b.attention),
                ...filtered.where(
                  (b) => !b.attention && b.jobs.any((j) => !j.phase.terminal),
                ),
                ...filtered.where(
                  (b) => !b.attention && b.jobs.every((j) => j.phase.terminal),
                ),
              ].take(4)
            : filtered.skip(current * _pageSize).take(_pageSize);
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
                    '发布队列 · ${all.length} 批',
                    style: context.theme.typography.display.lg,
                  ),
                  OptionButton(
                    '队列设置',
                    false,
                    () => context.push('/releases/settings'),
                  ),
                ],
              ),
              if (all.isNotEmpty) ...[
                if (pending.isNotEmpty)
                  Text(
                    pending.join('  ·  '),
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
                    if (mixed)
                      for (final v in [false, true])
                        OptionButton(
                          '${v ? "真实批次" : "模拟批次"} · ${all.where((b) => b.live == v).length}',
                          environment == v,
                          () => setState(() {
                            live = v;
                            page = 0;
                            status = null;
                            app = null;
                            market = null;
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
                if (filtered.isEmpty) const Text('没有符合条件的批次，请调整筛选。'),
                const SizedBox(height: 8),
              ],
              if (q.error case final String error)
                FItem(
                  title: Text(error),
                  subtitle: const Text('点击重试'),
                  onPress: q.restart,
                ),
              if (all.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text('还没有发布记录。请先在工作台确认发布。'),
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
                    Text('第 ${current + 1} / $pages 页 · ${filtered.length} 批'),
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
                    '${b.live ? '真实' : '模拟'} · ${b.name} · ${_builds(b)}  #${b.id}',
                    maxLines: 5,
                  ),
                  subtitle: Text(
                    '${b.summary}\n${_date(b.created)} · ${b.jobs.length} 个目标',
                    maxLines: 10,
                  ),
                  suffix: const Icon(FLucideIcons.chevronRight),
                  onPress: () => context.push('/releases/batch/${b.id}'),
                ),
              if (home && all.length > 4)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OptionButton(
                    '全部批次',
                    false,
                    () => context.go('/releases'),
                  ),
                ),
              if (legacy != null && legacy.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('历史模拟确认 · 未执行', style: context.theme.typography.body.md),
                for (final item in legacy)
                  FItem(
                    title: Text('${item.name} · #${item.id}'),
                    subtitle: Text(_date(item.at)),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class QueueSettingsPage extends ConsumerStatefulWidget {
  const QueueSettingsPage({super.key});
  @override
  ConsumerState<QueueSettingsPage> createState() => _Settings();
}

class _Settings extends ConsumerState<QueueSettingsPage> {
  final inputs = [for (int i = 0; i < 3; i++) TextEditingController()];
  bool? increasing;
  String? error;

  void load(QueueSettings s) {
    inputs[0].text = s.parallel.toString();
    inputs[1].text = s.retries.toString();
    inputs[2].text = s.seconds.toString();
    increasing = s.increasing;
  }

  @override
  void dispose() {
    for (final c in inputs) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(queueProvider);
    if (q != null && increasing == null) load(q.tasks.settings);
    return PublisherPage(
      title: '队列设置',
      backTo: '/releases',
      maxWidth: 680,
      children: [
        if (q != null) ...[
          const Text('设置适用于所有批次。同一账号依次执行，双包算一个任务。调低上限不会中断上传。'),
          for (final (i, label) in [
            '同时执行的任务数（1–20）',
            '自动重试次数（0–10，填 0 关闭）',
            '首次重试间隔（1–3600 秒）',
          ].indexed)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: FTextField(
                control: .managed(controller: inputs[i]),
                label: Text(label),
                keyboardType: TextInputType.number,
              ),
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OptionButton(
                '固定间隔',
                !increasing!,
                () => setState(() => increasing = false),
              ),
              OptionButton(
                '递增间隔',
                increasing!,
                () => setState(() => increasing = true),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(increasing! ? '重试间隔每次增至 3 倍。已安排的重试时间不变。' : '已安排的重试时间不变。'),
          if (error != null)
            Text(error!, style: TextStyle(color: context.theme.colors.error)),
          const SizedBox(height: 22),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OptionButton('保存设置', true, () {
                int number(int i) => int.tryParse(inputs[i].text.trim()) ?? -1;
                try {
                  q.configure((
                    parallel: number(0),
                    retries: number(1),
                    seconds: number(2),
                    increasing: increasing!,
                  ));
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/releases');
                  }
                } catch (e) {
                  setState(
                    () => error = e is DraftError ? e.message : '保存失败，请重试',
                  );
                }
              }),
              OptionButton(
                '恢复默认值',
                false,
                () => setState(() {
                  load(defaultSettings);
                  error = null;
                }),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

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
        children: [Text('正在打开队列…')],
      );
    }
    return StreamBuilder<void>(
      stream: queue.updates,
      builder: (context, _) {
        final b = queue.tasks.batches(id: id).firstOrNull;
        if (b == null) {
          return const PublisherPage(
            title: '任务详情',
            backTo: '/releases',
            children: [Text('未找到此批次')],
          );
        }
        final settings = queue.tasks.settings;
        return PublisherPage(
          live: b.live,
          title: '任务详情 · #$id',
          backTo: '/releases',
          children: [
            Text(
              '${b.name} · ${_builds(b)}',
              style: context.theme.typography.display.xl,
            ),
            const SizedBox(height: 6),
            Text('${_date(b.created)} · ${b.jobs.length} 个目标'),
            const SizedBox(height: 8),
            Text(
              b.summary,
              style: context.theme.typography.body.md.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (queue.error case final String error)
              FItem(
                title: Text(error),
                subtitle: const Text('点击重试'),
                onPress: queue.restart,
              ),
            const SizedBox(height: 14),
            _BatchControls(queue, b),
            const SizedBox(height: 12),
            Text(
              '同时执行最多 ${settings.parallel} 个任务 · 最多自动重试 ${settings.retries} 次',
              style: context.theme.typography.body.sm,
            ),
            for (final j in b.jobs) _JobPanel(queue, j, key: ValueKey(j.id)),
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
  bool cancelling = false;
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
          cancelling = false;
        });
      } catch (_) {
        setState(() => error = '操作未完成，请重新核对任务');
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (pending.isNotEmpty && cancelling) ...[
          Text(
            '将停止 ${pending.map((j) => "${j.market.label} · ${j.identifier}").join("、")} 的后续操作。已发出的请求仍需核实，已提交的审核不会撤回。',
          ),
          for (final j in b.jobs.where(
            (j) => j.phase.uncertain || j.phase == TaskPhase.submitted,
          ))
            Text(
              '${j.market.label} · ${j.identifier} · ${j.phase.label} · ${j.receipt ?? (j.next?.name ?? "提审")}',
            ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OptionButton('确认取消批次', true, () => run(() => q.cancel(b.id))),
              OptionButton(
                '返回修改',
                false,
                () => setState(() => cancelling = false),
              ),
            ],
          ),
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (pending.isNotEmpty) ...[
                OptionButton(
                  b.paused ? '恢复批次' : '暂停批次',
                  false,
                  () => run(() => q.pause(b.id, !b.paused)),
                ),
                OptionButton(
                  '取消批次',
                  false,
                  () => setState(() => cancelling = true),
                ),
              ],
              OptionButton(
                '队列设置',
                false,
                () => context.push('/releases/settings'),
              ),
            ],
          ),
        if (error != null) Text(error!),
      ],
    );
  }
}

class _JobPanel extends StatefulWidget {
  const _JobPanel(this.q, this.job, {super.key});
  final ReleaseQueue q;
  final ReleaseTask job;
  @override
  State<_JobPanel> createState() => _JobState();
}

enum _Prompt { cancel, review, upload }

class _JobState extends State<_JobPanel> {
  _Prompt? prompt;
  bool history = false;
  String? error;
  final identifier = TextEditingController(),
      buildNumber = TextEditingController();
  final changes = <String, String>{};
  late final notes = TextEditingController(text: widget.job.notes);
  PublishAction? choice;
  Timer? wake;
  @override
  void dispose() {
    identifier.dispose();
    wake?.cancel();
    buildNumber.dispose();
    notes.dispose();
    super.dispose();
  }

  void run(void Function() action) {
    try {
      action();
      setState(() {
        prompt = null;
        error = null;
      });
    } catch (e) {
      setState(() => error = e is DraftError ? e.message : '操作未完成，请重新核对');
    }
  }

  @override
  Widget build(BuildContext context) {
    final j = widget.job, q = widget.q;
    final theme = context.theme;
    final quiet = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final time = ((j.due - q.now) / 1000).ceil();
    final done = j.phase.terminal || j.stopped;
    final waiting = j.phase == TaskPhase.waiting;
    final retryable =
        j.phase == TaskPhase.failed || waiting || j.phase == TaskPhase.blocked;
    final limited = retryable && q.retryLimited(j);
    final deadline = limited ? j.due : j.review?.limited ?? 0;
    final delay = deadline - q.now;
    wake?.cancel();
    if (delay > 0) {
      wake = Timer(Duration(milliseconds: delay), () => setState(() {}));
    }
    final manual = j.live ? j.market.liveManual : j.market.manual;
    final review =
        choice ?? (manual ? PublishAction.manual : PublishAction.review);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.colors.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 6,
              children: [
                Text(
                  '${j.market.label} · ${j.input["alias"]} #${j.account}',
                  style: theme.typography.display.lg,
                ),
                FBadge(variant: .secondary, child: Text(j.status)),
              ],
            ),
            Text(
              '${j.identifier} · ${j.input["title"]}\n${j.remote}',
              style: quiet,
            ),
            Text(
              j.action.label,
              style: theme.typography.body.md.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (j.notes.isNotEmpty) Text('更新说明 · ${j.notes}'),
            if (j.input['origin'] case final int origin)
              Text('修复自任务 #$origin', style: quiet),
            if (j.review != null) _ReviewPanel(q, j, key: ValueKey(j.id)),
            for (final f in j.files) ...[
              Text(
                '${f.role == "single" ? "" : "${f.role} 位 · "}${f.name} · ${f.version} (${f.build})',
              ),
              FDeterminateProgress(value: f.offset / f.size),
              Text(
                '${fileSize(f.offset)} / ${fileSize(f.size)} · ${(100 * f.offset / f.size).floor()}%${f.receipt == null
                    ? ""
                    : j.live
                    ? " · 商店已接收"
                    : " · ${f.receipt}"}${f.expires == null ? "" : " · ${f.expired(q.now) ? "已过期" : "有效至 ${_date(f.expires!)}"}"}',
                style: quiet,
              ),
            ],
            if (j.receipt != null)
              Text(
                '${j.live ? "商店申请编号" : "模拟提审编号"} · ${j.receipt}',
                style: quiet,
              ),
            if (j.review == null && j.message.isNotEmpty)
              Text(
                j.message,
                style: theme.typography.body.sm.copyWith(
                  color:
                      j.phase == TaskPhase.blocked ||
                          j.phase == TaskPhase.failed
                      ? theme.colors.error
                      : null,
                ),
              ),
            if (waiting)
              Text(
                '已自动重试 ${j.retries} 次 · 剩余 ${(q.tasks.settings.retries - j.retries).clamp(0, 10)} 次 · ${time > 0 ? "$time 秒后重试" : "等待调度"}',
              ),
            if (limited) Text('重试受限 · ${_date(j.due)} 后可手动重试'),
            if (j.batchPaused && !done) const Text('本批次已暂停，恢复批次后才能继续。'),
            if (!done && prompt == _Prompt.cancel) ...[
              const Text('停止此目标的后续操作？已发出的请求仍需核实，已受理的提审不会撤回。'),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OptionButton(
                    '确认取消目标',
                    true,
                    () => run(() => q.cancel(j.batch, target: j.id)),
                  ),
                  OptionButton(
                    '返回修改',
                    false,
                    () => setState(() => prompt = null),
                  ),
                ],
              ),
            ] else if (!j.held &&
                j.phase == TaskPhase.staged &&
                prompt == _Prompt.review) ...[
              if (j.live) ...[
                const Text('确认后将用暂存文件更新商店资料并提交真实审核。请勿填写密钥或密码。'),
                for (final field in j.market.fieldsForUpdate.entries)
                  FTextField(
                    key: ValueKey(field.key),
                    label: Text(field.value),
                    control: .managed(
                      initial: TextEditingValue(
                        text:
                            changes[field.key] ??
                            (j.input['extras']
                                    as Map<String, dynamic>)[field.key]
                                as String? ??
                            '',
                      ),
                      onChange: (value) =>
                          changes[field.key] = value.text.trim(),
                    ),
                  ),
              ],
              FTextField(
                label: const Text('核对更新说明'),
                control: .managed(controller: notes),
                minLines: 2,
                maxLines: 5,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (manual)
                    OptionButton(
                      '手动上架',
                      review == PublishAction.manual,
                      () => setState(() => choice = PublishAction.manual),
                    ),
                  OptionButton(
                    '审核通过后自动上架',
                    review == PublishAction.automatic,
                    () => setState(() => choice = PublishAction.automatic),
                  ),
                ],
              ),
              if (j.files.any((f) => f.expired(q.now)))
                const Text('上传结果已过期，重新上传前会请你确认。'),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OptionButton(
                    j.live ? '确认真实提审' : '确认模拟提审',
                    true,
                    () => run(
                      () =>
                          q.submit(j.id, review, notes.text, details: changes),
                    ),
                  ),
                  OptionButton(
                    '返回修改',
                    false,
                    () => setState(() => prompt = null),
                  ),
                ],
              ),
            ] else if (!j.held &&
                j.phase == TaskPhase.expired &&
                prompt == _Prompt.upload) ...[
              Text('只重新上传已过期的文件，然后继续 · ${j.action.label}'),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OptionButton('确认重传', true, () => run(() => q.reupload(j.id))),
                  OptionButton(
                    '返回修改',
                    false,
                    () => setState(() => prompt = null),
                  ),
                ],
              ),
            ] else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (!done) ...[
                    OptionButton(
                      j.paused ? '恢复目标' : '暂停目标',
                      false,
                      () =>
                          run(() => q.pause(j.batch, !j.paused, target: j.id)),
                    ),
                    if (!j.held) ...[
                      if (retryable)
                        OptionButton(
                          '重试此目标',
                          false,
                          limited ? null : () => run(() => q.retry(j.id)),
                        ),
                      if (j.phase == TaskPhase.staged)
                        OptionButton(
                          '继续提审',
                          true,
                          () => setState(() => prompt = _Prompt.review),
                        ),
                      if (j.phase == TaskPhase.expired)
                        OptionButton(
                          '重新上传',
                          false,
                          () => setState(() => prompt = _Prompt.upload),
                        ),
                    ],
                    OptionButton(
                      '取消目标',
                      false,
                      () => setState(() => prompt = _Prompt.cancel),
                    ),
                  ],
                  if (j.phase.uncertain)
                    OptionButton(
                      '查询提交结果',
                      false,
                      () => run(() => q.reconcile(j.id)),
                    ),
                  OptionButton(
                    history ? '收起记录' : '操作记录',
                    false,
                    () => setState(() => history = !history),
                  ),
                ],
              ),
            if (j.live && j.phase == TaskPhase.unknown) ...[
              const Text('请登录商店后台核对该版本的文件和提审记录。确认结果将结束本地任务，不会撤回商店操作。'),
              FTextField(
                label: const Text('完整包标识'),
                control: .managed(controller: identifier),
              ),
              FTextField(
                label: const Text('构建号'),
                control: .managed(controller: buildNumber),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final sent in [
                    false,
                    if (q.tasks.steps(j.id)['intent'] == 'review') true,
                  ])
                    OptionButton(
                      sent ? '已确认商店受理' : '确认未提审，结束任务',
                      false,
                      () => run(
                        () => q.resolveManually(
                          j.id,
                          identifier.text.trim(),
                          buildNumber.text.trim(),
                          submitted: sent,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (j.phase == TaskPhase.verifyReceipt && !j.held)
              if (q.unverified(j) case final file?) ...[
                Text('核对暂存文件 · ${file.name} (${file.build})'),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final valid in [true, false])
                      OptionButton(
                        valid ? '已核实有效，继续' : '标记暂存已过期',
                        false,
                        () => run(
                          () => q.verifyFile(j.id, file.hash, valid: valid),
                        ),
                      ),
                  ],
                ),
              ],
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colors.error)),
            if (history)
              for (final event in q.tasks.history(j.id))
                Text('${_date(event.at)}  ${event.text}', style: quiet),
          ],
        ),
      ),
    );
  }
}
