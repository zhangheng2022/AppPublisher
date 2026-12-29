import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/packages.dart';
import '../../../data/models/publishing.dart';
import '../../../data/repositories/publishing/publish_repository.dart';
import '../../../app/local_repositories.dart';
import '../../publisher_shell.dart';
import '../../shared/option_button.dart';
import 'preflight_panel.dart';
import 'publish_view_model.dart';
import 'target_options.dart';

part 'batch_panel.dart';

class PublishPage extends ConsumerWidget {
  const PublishPage(
    this.appId, {
    this.repair = false,
    this.packageHash,
    super.key,
  });
  final String? packageHash;
  final bool repair;
  final int appId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = ref.watch(localRepositories);
    if (!local.hasValue) {
      return PublisherPage(
        title: '准备发布',
        children: [Text(local.hasError ? '无法打开草稿，请返回工作台重试' : '正在打开草稿…')],
      );
    }
    return _Editor(
      ref.watch(publishProvider(appId)),
      repair,
      packageHash,
      key: ValueKey(appId),
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.vm, this.repair, this.packageHash, {super.key});
  final String? packageHash;
  final bool repair;
  final PublishViewModel vm;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  PublishViewModel get vm => widget.vm;
  bool clearing = false;
  int? expanded;
  String? incoming;
  var batchKey = GlobalKey<_BatchPanelState>();
  final repairKey = GlobalKey();
  final commonFocus = FocusNode();
  final notesFocus = FocusNode();
  final actionFocus = FocusNode();
  String? repairIssue;
  void fix(TargetCheck result) {
    expanded = result.target.linkId;
    repairIssue = result.errors.firstOrNull ?? '请核对发布方式';
    vm.back();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = repairKey.currentContext;
      if (target == null) return;
      final notes = result.target.notes == null ? commonFocus : notesFocus;
      if (repairIssue?.contains('更新说明') == true && notes.context != null) {
        notes.requestFocus();
        Scrollable.ensureVisible(notes.context!, alignment: 0.35);
        return;
      }
      if ((result.skip || repairIssue?.contains('上线方式') == true) &&
          actionFocus.traversalDescendants.isNotEmpty) {
        final action = actionFocus.traversalDescendants.last;
        action.requestFocus();
        if (action.context != null) {
          Scrollable.ensureVisible(action.context!, alignment: 0.4);
        }
        return;
      }
      Focus.of(target).requestFocus();
      Scrollable.ensureVisible(target, alignment: 0.12);
    });
  }

  int generation = 0;
  @override
  void initState() {
    super.initState();
    incoming = widget.packageHash;
    vm.prepare();
    expanded =
        (widget.repair ? vm.draft.rows.lastOrNull : vm.draft.rows.firstOrNull)
            ?.linkId;
  }

  @override
  void dispose() {
    commonFocus.dispose();
    notesFocus.dispose();
    actionFocus.dispose();
    vm.leave();
    super.dispose();
  }

  Future<void> navigate(String path, {String? hash}) async {
    vm.save();
    if (vm.unsaved) return;
    final pick = path == '/apps/${vm.appId}';
    final file = await context.push<String>(
      path,
      extra: pick ? vm.appId : hash,
    );
    if (!mounted) return;
    await vm.prepare();
    if (!mounted) return;
    setState(() {
      if (pick && file != null) {
        incoming = file;
        batchKey = GlobalKey<_BatchPanelState>();
      }
    });
    if (pick && file != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = batchKey.currentContext;
        if (mounted && target != null) Scrollable.ensureVisible(target);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: vm,
    builder: (context, _) {
      final theme = context.theme;
      final id = vm.appId;
      final draft = vm.draft;
      final name = vm.library.apps[id];
      final review = vm.report != null;
      final links = vm.accounts.links
          .where((l) => l.target.appId == id)
          .toList();
      final selected = draft.rows;
      final groups = Market.values.where(
        (m) =>
            selected.any((r) => r.market == m) ||
            links.any((l) => vm.accounts.find(l.accountId)?.market == m),
      );
      return PublisherPage(
        key: ValueKey(review),
        publishing: true,
        maxWidth: review ? 960 : 1056,
        footer: review || name == null ? null : _footer(context),
        title: review ? '发布预检' : '准备发布',
        backLabel: review ? '返回修改' : '返回',
        onBack: vm.busy
            ? null
            : () {
                if (review) {
                  vm.back();
                  return;
                }
                vm.save();
                if (vm.unsaved) return;
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/');
                }
              },
        children: [
          if (name == null)
            const Text('未找到此应用，请返回工作台。')
          else ...[
            if (review) ...[
              Text(
                name,
                style: theme.typography.display.lg.copyWith(fontWeight: .w600),
              ),
              const SizedBox(height: 6),
              const Text('确认后将上传到商店。选择提审的版本会同时送审。'),
              const SizedBox(height: 18),
            ],
            if (vm.message case final String message) ...[
              Text(
                message,
                style: theme.typography.body.md.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (vm.lastBatch case final int id)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OptionButton.action(
                    '查看任务进度',
                    true,
                    () => context.push('/releases/batch/$id'),
                  ),
                ),
              const SizedBox(height: 18),
            ],
            if (vm.error case final String error) ...[
              Text(error, style: TextStyle(color: theme.colors.error)),
              if (vm.unsaved)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OptionButton('重试保存', false, vm.save),
                ),
              const SizedBox(height: 12),
            ],
            if (review)
              PreflightPanel(vm, fix)
            else
              ExcludeFocus(
                excluding: vm.busy,
                child: AbsorbPointer(
                  absorbing: vm.busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _BatchPanel(
                        vm,
                        incoming,
                        (hash) => navigate('/apps/$id/channels', hash: hash),
                        addPackage: () => navigate('/apps/$id'),
                        key: batchKey,
                      ),
                      if (groups.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 22),
                          child: Text('还没有绑定渠道，请先点击“渠道绑定”。'),
                        ),
                      for (final market in groups) ...[
                        for (final row in selected.where(
                          (r) => r.market == market,
                        ))
                          _selected(context, row),
                        for (final link in links)
                          if (vm.accounts.find(link.accountId)
                              case final Account a
                              when a.market == market &&
                                  vm.selectedTarget(
                                        market,
                                        link.target.identity,
                                      ) ==
                                      null)
                            FItem(
                              prefix: Icon(
                                a.online && link.matched
                                    ? FLucideIcons.square
                                    : FLucideIcons.lock,
                              ),
                              title: Text(
                                '${market.label} · ${link.target.identity.identifier}',
                                maxLines: 6,
                              ),
                              subtitle: Text(
                                '${a.display} · ${!a.online
                                    ? "请开启真实连接并重新核验"
                                    : !a.usable
                                    ? a.status
                                    : link.status}',
                              ),
                              onPress: (!a.online || !link.matched || !a.usable)
                                  ? null
                                  : () {
                                      repairIssue = null;
                                      expanded = link.id;
                                      vm.select(link, a);
                                    },
                            ),
                      ],
                      const SizedBox(height: 8),
                      FTextField(
                        key: ValueKey(generation),
                        focusNode: commonFocus,
                        label: Text(
                          '通用更新说明',
                          style: theme.typography.body.md.copyWith(
                            fontWeight: .w600,
                          ),
                        ),
                        hint: '填写更新内容，各渠道可单独修改',
                        minLines: 2,
                        maxLines: 5,
                        control: .managed(
                          initial: TextEditingValue(text: draft.notes),
                          onChange: (v) {
                            if (v.text != draft.notes) {
                              vm.edit(() => draft.notes = v.text, typing: true);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      );
    },
  );

  Widget _footer(BuildContext context) {
    final theme = context.theme;
    final draft = vm.draft;
    final selected = draft.rows;
    final clearable = selected.isNotEmpty || draft.notes.isNotEmpty;
    final reviews = selected
        .where((r) => r.action != PublishAction.upload)
        .length;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.colors.border)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: LayoutBuilder(
        builder: (context, size) {
          final compact = size.maxWidth < 590;
          final actions = Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 6,
            children: [
              if (clearing) ...[
                OptionButton(
                  '取消',
                  false,
                  () => setState(() => clearing = false),
                ),
                FButton(
                  variant: .destructive,
                  mainAxisSize: .min,
                  onPress: vm.busy
                      ? null
                      : () {
                          clearing = false;
                          generation++;
                          batchKey = GlobalKey<_BatchPanelState>();
                          incoming = null;
                          expanded = null;
                          repairIssue = null;
                          vm.clear();
                        },
                  child: const Text('确定清空'),
                ),
              ] else ...[
                if (clearable)
                  FButton(
                    size: .sm,
                    variant: .ghost,
                    mainAxisSize: .min,
                    prefix: const Icon(FLucideIcons.trash2),
                    onPress: vm.busy
                        ? null
                        : () => setState(() => clearing = true),
                    child: const Text('清空草稿'),
                  ),
                FButton(
                  mainAxisSize: .min,
                  suffix: const Icon(FLucideIcons.arrowRight),
                  onPress: selected.isEmpty || vm.busy
                      ? null
                      : () {
                          final batch = batchKey.currentState;
                          if (batch != null && batch.unapplied) {
                            batch.showPending();
                            return;
                          }
                          incoming = null;
                          repairIssue = null;
                          vm.check();
                        },
                  child: Text(vm.busy ? '预检中…' : '开始预检（${selected.length}）'),
                ),
              ],
            ],
          );
          final help = Text(
            clearing
                ? '确定清空当前草稿？安装包与渠道绑定会保留。'
                : vm.busy
                ? '正在检查安装包和渠道…'
                : selected.isEmpty
                ? '选择发布目标后即可预检。'
                : reviews > 0
                ? '已选 $reviews 个提审目标。预检只查询商店，确认后才上传并提审。'
                : '预检只查询商店，确认后才上传。',
            style: theme.typography.body.sm.copyWith(
              color: clearing
                  ? theme.colors.error
                  : theme.colors.mutedForeground,
            ),
          );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [help, actions],
            );
          }
          return Row(
            spacing: 16,
            children: [
              Expanded(child: help),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _selected(BuildContext context, DraftTarget row) {
    final open = expanded == row.linkId;
    final account = vm.accounts.find(row.accountId);
    final link = vm.accounts.links.where((l) => l.id == row.linkId).firstOrNull;
    final stale =
        link == null ||
        account?.revision != row.accountRevision ||
        account?.usable != true;
    final files = row.hashes.map(
      (hash) => hash == null ? null : vm.library.find(hash),
    );
    final version = files
        .map((p) => p?.cached == true ? p!.info.version : '待选包')
        .toSet()
        .join(' / ');
    final theme = context.theme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: FCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FItem(
              style: .delta(
                backgroundColor: FVariants(null, variants: const {}),
                contentDecoration: .delta([
                  .base(.shapeDelta(color: theme.colors.card)),
                ]),
                padding: .value(const EdgeInsets.all(6)),
              ),
              prefix: const Icon(FLucideIcons.squareCheck),
              title: Text(
                '${row.market.label}  ·  ${account?.display ?? "原账号已删除"}',
                maxLines: 6,
                style: theme.typography.display.lg.copyWith(fontWeight: .w600),
              ),
              subtitle: LayoutBuilder(
                builder: (context, size) => Wrap(
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    Text(row.identifier, maxLines: 6),
                    if (open && !stale)
                      Text(
                        '${link.remote.name} · ${link.remote.remoteId}',
                        maxLines: 6,
                      ),
                    if (!open || size.maxWidth < 650)
                      Text(
                        '$version · ${row.action.label}',
                        maxLines: 6,
                        style: TextStyle(color: theme.colors.foreground),
                      ),
                  ],
                ),
              ),
              suffix: Icon(
                open ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
              ),
              onPress: () => setState(() {
                repairIssue = null;
                expanded = open ? null : row.linkId;
              }),
            ),
            if (open) ...[
              FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    if (repairIssue != null)
                      Focus(
                        autofocus: true,
                        child: Text(
                          repairIssue!,
                          key: repairKey,
                          style: TextStyle(color: context.theme.colors.error),
                        ),
                      ),
                    if (stale)
                      Text(
                        '账号或绑定已更改，请移除后重新选择。',
                        style: TextStyle(color: context.theme.colors.error),
                      ),
                    if (row.origin case final int origin)
                      Text('修复任务 #$origin · 请换用新构建并重新预检。'),
                    TargetOptions(
                      vm,
                      row,
                      notesFocus,
                      actionFocus,
                      key: ValueKey(row.linkId),
                    ),
                    if (repairIssue != null)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          OptionButton(
                            '补充安装包',
                            false,
                            () => navigate('/apps/${vm.appId}'),
                          ),
                          OptionButton(
                            '检查绑定',
                            false,
                            () => navigate(
                              '/apps/${vm.appId}/channels',
                              hash: row.first,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
