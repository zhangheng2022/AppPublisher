import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/models/accounts.dart';
import '../../../data/repositories/accounts/account_repository.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import 'accounts_page.dart';
import 'accounts_view_model.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({required this.exporting, super.key});
  final bool exporting;
  @override
  State<BackupPage> createState() => _BackupState();
}

class _BackupState extends State<BackupPage> {
  final password = TextEditingController();
  final repeat = TextEditingController();
  XFile? file;
  AccountImport? preview;
  String? error, result;
  bool working = false;

  @override
  void dispose() {
    password.dispose();
    repeat.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (working) return;
    setState(() {
      working = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) error = e is AccountError ? e.message : '操作失败，请检查文件和访问权限后重试';
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> unlock(AccountsViewModel vm) => run(() async {
    if (password.text.trim().isEmpty) throw const AccountError('请输入备份密码');
    if (widget.exporting) {
      if (password.text != repeat.text) throw const AccountError('两次输入的密码不一致');
      final path = await vm.exportBackup(password.text);
      if (!mounted || path == null) return;
      result = '备份已保存到\n$path';
    } else {
      final plan = await vm.previewBackup(file!.path, password.text);
      if (!mounted) return;
      preview = plan;
    }
    password.clear();
    repeat.clear();
  });

  String summary(AccountImport plan, List<BindingChoice> links) {
    final added = plan.rows
        .where((r) => !r.skip && r.ready && r.target == null)
        .length;
    final reused = plan.rows.where((r) => !r.skip && r.target != null).length;
    final skipped = plan.rows.where((r) => r.skip).length;
    int count(BindingAction action) =>
        links.where((l) => l.action == action).length;
    final unresolved = plan.rows.where((r) => !r.ready).length;
    if (unresolved > 0) return '还有 $unresolved 个账号需要选择目标、改名或跳过。';
    return '账号  新增 $added · 复用 $reused · 跳过 $skipped\n'
        '绑定  待核验 ${count(BindingAction.add)} · 暂存 ${count(BindingAction.wait)} · 已有 ${count(BindingAction.keep)} · 冲突 ${count(BindingAction.conflict)}';
  }

  @override
  Widget build(
    BuildContext context,
  ) => AccountPage(widget.exporting ? '导出备份' : '导入备份', (state, vm) {
    final busy = working || state.busy;
    final data = state.data;
    final plan = preview;
    final theme = context.theme;
    Widget button(String text, VoidCallback? action, {bool primary = false}) =>
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            mainAxisSize: .min,
            variant: primary ? .primary : .outline,
            onPress: busy ? null : action,
            child: Text(text),
          ),
        );
    Widget field(String label, TextEditingController c) => FTextField(
      control: .managed(controller: c),
      label: Text(label),
      obscureText: true,
      enabled: !busy,
      autocorrect: false,
      enableSuggestions: false,
    );
    if (result != null) {
      return [
        TaskPanel(
          children: [
            DetailRow(
              icon: const Icon(FLucideIcons.circleCheck),
              title: widget.exporting ? '导出完成' : '导入完成',
              description: result!,
            ),
          ],
        ),
      ];
    }
    return [
      if (plan == null)
        TaskPanel(
          spacing: 0,
          children: [
            if (widget.exporting) ...[
              DetailRow(
                icon: const Icon(FLucideIcons.download),
                title: '加密导出账号',
                description:
                    '${data.accounts.where((a) => !a.deleting).length} 个账号 · ${data.links.length} 条绑定 · ${data.waiting.length} 条待恢复',
              ),
              const SizedBox(height: 8),
              const Text('备份包含完整凭证和私钥。请设置独立的长密码并单独保管，密码遗失后无法恢复备份。'),
            ] else ...[
              const DetailRow(
                icon: Icon(FLucideIcons.folderOpen),
                title: '从本机备份恢复',
                description: '选择 .apbackup 文件。解密后可预览账号和绑定，确认前不会写入。',
              ),
              const SizedBox(height: 12),
              button(
                file == null ? '选择备份文件' : '重新选择文件',
                () => run(() async {
                  final selected = await vm.selectBackup();
                  if (mounted && selected != null) {
                    file = selected;
                    password.clear();
                  }
                }),
                primary: file == null,
              ),
              if (file != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(file!.name),
                ),
            ],
            if (widget.exporting || file != null) ...[
              const SizedBox(height: 18),
              field('备份密码', password),
              if (widget.exporting) ...[
                const SizedBox(height: 12),
                field('再次输入密码', repeat),
              ],
              const SizedBox(height: 18),
              button(
                widget.exporting ? '选择保存位置' : '解密并预览',
                () => unlock(vm),
                primary: true,
              ),
            ],
          ],
        )
      else ...[
        Text('导入预览', style: theme.typography.display.lg),
        const Text('新账号默认不联网。已有绑定不会被覆盖，恢复后需重新核验。'),
        ...review(plan, busy, vm),
      ],
      if (busy) const Text('正在处理，请稍候…'),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(error!, style: TextStyle(color: theme.colors.error)),
        ),
    ];
  });

  List<Widget> review(AccountImport plan, bool busy, AccountsViewModel vm) {
    final links = plan.bindings;
    final report = summary(plan, links);
    final conflicts = [
      for (final l in links)
        if (l.action == BindingAction.conflict)
          '${l.row.market.label} · ${l.identity.identifier} 存在其他绑定或待恢复项',
    ];
    return [
      for (final row in plan.rows) ...[
        const SizedBox(height: 20),
        Text(
          '${row.market.label} · ${row.original}',
          style: context.theme.typography.display.lg,
        ),
        if (row.candidates.length > 1) ...[
          const Text('多个账号凭证相同，请选择目标或跳过。'),
          for (final a in row.candidates)
            FItem(
              title: Text(a.display, maxLines: 4),
              subtitle: Text(
                '${a.status} · ${plan.local.forAccount(a.id).length} 个绑定',
              ),
              prefix: Icon(
                !row.skip && row.target == a
                    ? FLucideIcons.circleCheck
                    : FLucideIcons.circle,
              ),
              onPress: busy
                  ? null
                  : () => setState(() {
                      row.target = a;
                      row.skip = false;
                    }),
            ),
        ] else if (row.rename) ...[
          const Text('同名账号的凭证不同或不可用，请改名另存或跳过。'),
          FTextField(
            key: ObjectKey(row),
            label: const Text('新账号名称'),
            enabled: !busy && !row.skip,
            maxLength: 60,
            control: .managed(
              onChange: (value) => setState(() => row.alias = value.text),
            ),
          ),
        ] else
          Text(row.target == null ? '新增本机账号' : '复用 ${row.target!.display}'),
        if (row.rename || row.candidates.length > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: OptionButton(
              '跳过此账号',
              row.skip,
              busy ? null : () => setState(() => row.skip = !row.skip),
            ),
          ),
        for (final l in links.where((l) => l.row == row))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${l.app.name} · ${l.identity.identifier} · ${l.action.label}',
            ),
          ),
      ],
      const SizedBox(height: 20),
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.theme.colors.border)),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Text(report),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FButton(
            mainAxisSize: .min,
            onPress: busy || !plan.ready
                ? null
                : () => run(() async {
                    final ok = await vm.importBackup(plan);
                    if (!mounted || !ok) return;
                    preview = null;
                    result = [
                      report,
                      for (final row in plan.rows.where((r) => r.skip))
                        '${row.market.label} · ${row.original} 已按选择跳过',
                      ...conflicts,
                      '请在「渠道配置」核验恢复的绑定。',
                    ].join('\n');
                  }),
            child: const Text('确认导入'),
          ),
          FButton(
            mainAxisSize: .min,
            variant: .outline,
            onPress: busy
                ? null
                : () => setState(() {
                    preview = null;
                    error = null;
                  }),
            child: const Text('重新预览'),
          ),
        ],
      ),
      const SizedBox(height: 8),
    ];
  }
}
