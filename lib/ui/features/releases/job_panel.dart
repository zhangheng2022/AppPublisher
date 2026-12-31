import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/models/publishing.dart';
import '../../../data/models/release_tasks.dart';
import '../../../data/repositories/releases/release_queue.dart';
import '../../shared/action_row.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import '../../shared/schedule_field.dart';
import 'review_panel.dart';
import 'release_date.dart';

class JobPanel extends StatefulWidget {
  const JobPanel(this.q, this.job, {super.key});
  final ReleaseQueue q;
  final ReleaseTask job;
  @override
  State<JobPanel> createState() => _JobState();
}

class _JobState extends State<JobPanel> {
  bool reviewing = false;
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
        reviewing = false;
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
    final receipt = j.phase == TaskPhase.verifyReceipt && !j.held && !done
        ? q.unverified(j)
        : null;
    final waiting = j.phase == TaskPhase.waiting;
    final retryable =
        j.phase == TaskPhase.failed || waiting || j.phase == TaskPhase.blocked;
    final limited = retryable && q.retryLimited(j);
    final queryUntil = j.phase.uncertain ? q.pollLimitedUntil(j.id) : 0;
    final queryLimited = queryUntil > q.now;
    final deadline = queryLimited
        ? queryUntil
        : limited
        ? j.due
        : j.review?.limited ?? 0;
    final delay = deadline - q.now;
    wake?.cancel();
    if (delay > 0) {
      wake = Timer(
        Duration(milliseconds: waiting && delay > 1000 ? 1000 : delay),
        () => setState(() {}),
      );
    }
    final manual = j.market.liveManual;
    final review =
        choice ?? (manual ? PublishAction.manual : PublishAction.review);
    void history() => showDetails(context, '${j.market.label} · 操作记录', [
      for (final event in q.events(j.id))
        '${releaseDate(event.at)}  ${event.text}',
    ]);
    void togglePause() => run(() => q.pause(j.batch, !j.paused, target: j.id));

    Future<void> cancel() async {
      if (await confirmAction(
            context,
            '取消目标',
            '停止 ${j.market.label} · ${j.identifier} 的后续操作？已发出的请求仍需核实，已受理的提审不会撤回。',
          ) &&
          mounted) {
        run(() => q.cancel(j.batch, target: j.id));
      }
    }

    return TaskPanel(
      spacing: 9,
      children: [
        SectionHeading(
          '${j.market.label} · ${j.alias} #${j.account}',
          action: FBadge(variant: .secondary, child: Text(j.status)),
        ),
        Text('${j.identifier}  ·  ${j.title}  ·  ID ${j.remote}', style: quiet),
        Text(
          j.input['reuseBuild'] == null
              ? j.action.label
              : j.action.label.replaceFirst('上传并', '复用构建并'),
          style: theme.typography.body.md.copyWith(fontWeight: .w600),
        ),
        if (j.action == PublishAction.scheduled) ...[
          Text('预约上架 · ${j.extras[releaseTimeKey]} 北京时间 UTC+08:00'),
          if ((releaseInstant(j.extras[releaseTimeKey])
                          ?.millisecondsSinceEpoch ??
                      0) <=
                  q.now &&
              j.review?.stage.finished == false)
            const Text('预约时间已到，仍需核实商店实际状态。'),
        ],
        if (j.notes.isNotEmpty) Text('更新说明 · ${j.notes}', style: quiet),
        FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
        if (j.origin case final int origin)
          Text('修复自任务 #$origin', style: quiet),
        for (final f in j.files) ...[
          Text(
            '${f.role == "single" ? "" : "${f.role} 位 · "}${f.name} · ${f.version} (${f.build})',
          ),
          if (j.input['reuseBuild'] != null)
            Text('复用 Apple 构建 ID ${j.input["reuseBuild"]}，本地文件仅用于核对')
          else if (j.review == null)
            StreamBuilder<int>(
              key: ValueKey((j.id, j.attempt, j.phase, f.hash)),
              stream: j.phase == TaskPhase.sending ? q.progress(j, f) : null,
              builder: (context, snapshot) {
                final offset = snapshot.data ?? f.offset;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    FDeterminateProgress(value: offset / f.size),
                    Text(
                      '${fileSize(offset)} / ${fileSize(f.size)} · ${(100 * offset / f.size).floor()}%${f.receipt == null ? "" : " · 商店已接收"}${f.expires == null ? "" : " · ${f.expired(q.now) ? "已过期" : "有效至 ${releaseDate(f.expires!)}"}"}',
                      style: quiet,
                    ),
                  ],
                );
              },
            ),
        ],
        if (j.receipt != null) Text('商店申请编号 · ${j.receipt}', style: quiet),
        if (j.review != null) ReviewPanel(q, j, history, key: ValueKey(j.id)),
        if (j.review == null && j.message.isNotEmpty)
          if (j.phase == TaskPhase.blocked ||
              j.phase == TaskPhase.failed ||
              j.phase == TaskPhase.taskFailed)
            errorAlert(j.message)
          else
            Text(j.message, style: theme.typography.body.sm),
        if (waiting)
          Text(
            '已自动重试 ${j.retries} 次 · 剩余 ${(q.settings.retries - j.retries).clamp(0, 10)} 次 · ${time > 0 ? "$time 秒后重试" : "等待调度"}',
          ),
        if (queryLimited) Text('查询受限 · ${releaseDate(queryUntil)} 后可查询'),
        if (limited) Text('重试受限 · ${releaseDate(j.due)} 后可手动重试'),
        if (j.batchPaused && !done) const Text('本批次已暂停，恢复批次后才能继续。'),
        if (!j.held && j.phase == TaskPhase.staged && reviewing) ...[
          const Text('确认后将用暂存文件更新商店资料并提交真实审核。请勿填写密钥或密码。'),
          if (j.extras['languageId'] case final String language)
            Text('荣耀更新语言 · $language'),
          for (final field in j.market.fieldsForUpdate.entries)
            FTextField(
              key: ValueKey(field.key),
              label: Text(field.value),
              maxLines: field.key == localizedNotes ? 6 : 1,
              control: .managed(
                initial: TextEditingValue(
                  text: changes[field.key] ?? j.extras[field.key] ?? '',
                ),
                onChange: (value) => changes[field.key] = value.text.trim(),
              ),
            ),
          FTextField(
            label: const Text('核对更新说明'),
            control: .managed(controller: notes),
            minLines: 2,
            maxLines: 5,
          ),
          ReleaseOptions(
            manual: manual,
            value: review,
            onChange: (action) => setState(() => choice = action),
          ),
          if (review == PublishAction.scheduled)
            ScheduleField(changes, setState),
          if (j.files.any((f) => f.expired(q.now)))
            const Text('上传结果已过期，重新上传前会请你确认。'),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OptionButton.action(
                '确认真实提审',
                true,
                () => run(
                  () => q.submit(
                    j.id,
                    review,
                    notes.text,
                    details: {
                      for (final e in changes.entries)
                        if (review == PublishAction.scheduled ||
                            j.market.fieldsForUpdate.containsKey(e.key))
                          e.key: e.value,
                    },
                  ),
                ),
              ),
              OptionButton(
                '返回修改',
                false,
                () => setState(() => reviewing = false),
              ),
            ],
          ),
        ] else if (j.review == null) ...[
          if (receipt != null)
            Text('核对暂存文件 · ${receipt.name} (${receipt.build})'),
          ActionRow(
            label: '更多目标操作 · ${j.market.label} #${j.account}',
            more: [
              if (receipt != null) ('暂停目标', FLucideIcons.pause, togglePause),
              if (!done) ('操作记录', FLucideIcons.history, history),
            ],
            danger: done ? null : ('取消目标', FLucideIcons.circleX, cancel),
            children: [
              if (receipt != null)
                for (final valid in [true, false])
                  OptionButton(
                    valid ? '已核实有效，继续' : '标记暂存已过期',
                    false,
                    () => run(
                      () => q.verifyFile(j.id, receipt.hash, valid: valid),
                    ),
                  )
              else if (j.phase.uncertain)
                OptionButton.action(
                  '查询提交结果',
                  true,
                  queryLimited ? null : () => run(() => q.reconcile(j.id)),
                )
              else if (!done && !j.held) ...[
                if (retryable)
                  OptionButton.action(
                    '重试此目标',
                    true,
                    limited ? null : () => run(() => q.retry(j.id)),
                  ),
                if (j.phase == TaskPhase.staged)
                  OptionButton.action(
                    '继续提审',
                    true,
                    () => setState(() => reviewing = true),
                  ),
                if (j.phase == TaskPhase.expired)
                  OptionButton.action('重新上传', true, () async {
                    final confirmed = await confirmAction(
                      context,
                      '重新上传过期文件',
                      '${j.market.label} · ${j.alias} #${j.account}\n${j.identifier} · ${j.version} (${j.builds})\n\n只重新上传已过期的文件，然后继续 · ${j.action.label}',
                      action: '确认重传',
                      destructive: false,
                    );
                    if (confirmed && mounted) run(() => q.reupload(j.id));
                  }),
              ],
              if (done)
                OptionButton('操作记录', false, history)
              else if (receipt == null && j.phase != TaskPhase.taskFailed)
                OptionButton.action(
                  j.paused ? '恢复目标' : '暂停目标',
                  j.paused && !j.phase.uncertain,
                  togglePause,
                ),
            ],
          ),
        ],
        if (j.phase == TaskPhase.unknown) ...[
          const Text('请登录商店后台核对该版本的文件和提审记录。确认结果将结束本地任务，不会撤回商店操作。'),
          FTextField(
            label: const Text('完整包标识'),
            control: .managed(controller: identifier),
          ),
          FTextField(
            label: Text(
              j.files.length == 1 ? '构建号' : '全部构建号 · 按 32 / 64 位顺序输入，如 25 / 26',
            ),
            control: .managed(controller: buildNumber),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final sent in [
                false,
                if (q.canConfirmSubmission(j.id)) true,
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
        if (error != null) errorAlert(error!),
      ],
    );
  }
}
