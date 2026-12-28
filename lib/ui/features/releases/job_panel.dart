import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/publishing.dart';
import '../../../data/release_tasks.dart';
import '../../../data/repositories/release_queue.dart';
import '../../../data/services/stores/validation.dart';
import '../../shared/file_size.dart';
import '../../shared/option_button.dart';
import 'review_panel.dart';
import 'release_date.dart';

class JobPanel extends StatefulWidget {
  const JobPanel(this.q, this.job, {super.key});
  final ReleaseQueue q;
  final ReleaseTask job;
  @override
  State<JobPanel> createState() => _JobState();
}

enum _Prompt { cancel, review, upload }

class _JobState extends State<JobPanel> {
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
    final manual = j.market.liveManual;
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
            if (j.review != null) ReviewPanel(q, j, key: ValueKey(j.id)),
            for (final f in j.files) ...[
              Text(
                '${f.role == "single" ? "" : "${f.role} 位 · "}${f.name} · ${f.version} (${f.build})',
              ),
              FDeterminateProgress(value: f.offset / f.size),
              Text(
                '${fileSize(f.offset)} / ${fileSize(f.size)} · ${(100 * f.offset / f.size).floor()}%${f.receipt == null ? "" : " · 商店已接收"}${f.expires == null ? "" : " · ${f.expired(q.now) ? "已过期" : "有效至 ${releaseDate(f.expires!)}"}"}',
                style: quiet,
              ),
            ],
            if (j.receipt != null) Text('商店申请编号 · ${j.receipt}', style: quiet),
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
                '已自动重试 ${j.retries} 次 · 剩余 ${(q.settings.retries - j.retries).clamp(0, 10)} 次 · ${time > 0 ? "$time 秒后重试" : "等待调度"}',
              ),
            if (limited) Text('重试受限 · ${releaseDate(j.due)} 后可手动重试'),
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
              const Text('确认后将用暂存文件更新商店资料并提交真实审核。请勿填写密钥或密码。'),
              for (final field in j.market.fieldsForUpdate.entries)
                FTextField(
                  key: ValueKey(field.key),
                  label: Text(field.value),
                  control: .managed(
                    initial: TextEditingValue(
                      text:
                          changes[field.key] ??
                          (j.input['extras'] as Map<String, dynamic>)[field.key]
                              as String? ??
                          '',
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
                    '确认真实提审',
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
            if (j.phase == TaskPhase.unknown) ...[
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
              for (final event in q.events(j.id))
                Text('${releaseDate(event.at)}  ${event.text}', style: quiet),
          ],
        ),
      ),
    );
  }
}
