import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/accounts.dart';
import '../../../data/packages.dart';
import '../../../data/publishing.dart';
import '../../../data/repositories/publish_repository.dart';
import '../../../data/services/stores/validation.dart';
import '../../local_repositories.dart';
import '../../publisher_shell.dart';
import '../accounts/accounts_page.dart';
import '../packages/import_panel.dart';
import 'preflight_panel.dart';
import 'publish_view_model.dart';

part 'batch_panel.dart';

class PublishPage extends ConsumerWidget {
  const PublishPage(
    this.appId, {
    this.repair = false,
    this.live = false,
    this.packageHash,
    super.key,
  });
  final bool live;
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
      live,
      packageHash,
      key: ValueKey(appId),
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.vm, this.repair, this.live, this.packageHash, {super.key});
  final bool live;
  final String? packageHash;
  final bool repair;
  final PublishViewModel vm;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  PublishViewModel get vm => widget.vm;
  late final AppLifecycleListener lifecycle;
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
    if (!vm.unsaved && !widget.repair) vm.switchMode(widget.live);
    if (vm.draft.live == widget.live) incoming = widget.packageHash;
    vm.prepare();
    expanded =
        (widget.repair ? vm.draft.rows.lastOrNull : vm.draft.rows.firstOrNull)
            ?.linkId;
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        vm.save();
        return vm.unsaved || vm.busy
            ? AppExitResponse.cancel
            : AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    commonFocus.dispose();
    notesFocus.dispose();
    actionFocus.dispose();
    lifecycle.dispose();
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
          .where((l) => l.target.appId == id && l.live == draft.live)
          .toList();
      final selected = draft.rows;
      final groups = Market.values.where(
        (m) =>
            selected.any((r) => r.market == m) ||
            links.any((l) => vm.accounts.find(l.accountId)?.market == m),
      );
      return PublisherPage(
        key: ValueKey((review, draft.live)),
        live: draft.live,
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
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  name,
                  style: theme.typography.display.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (!review && (vm.unsaved || draft.revision > 0))
                  Text(
                    vm.unsaved
                        ? (vm.error == null ? '正在保存…' : '尚未保存')
                        : '草稿已保存',
                    style: theme.typography.body.sm.copyWith(
                      color: theme.colors.mutedForeground,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (!review && !vm.busy)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final live in [false, true])
                    OptionButton(
                      live ? '真实环境' : '模拟环境',
                      draft.live == live,
                      () {
                        if (live == draft.live) return;
                        vm.switchMode(live);
                        if (vm.draft.live != live) return;
                        incoming = null;
                        repairIssue = null;
                        setState(() {
                          generation++;
                          batchKey = GlobalKey<_BatchPanelState>();
                          clearing = false;
                          expanded = vm.draft.rows.firstOrNull?.linkId;
                        });
                      },
                    ),
                ],
              ),
            const SizedBox(height: 8),
            Text(
              draft.live
                  ? review
                        ? '确认后将上传到商店。选择提审的版本会同时送审。'
                        : '预检将查询商店，确认后才上传。尚未用真实账号验证。'
                  : vm.repo.has(vm.appId, live: true)
                  ? '另有真实草稿，切换到真实环境可继续编辑。'
                  : '仅在本机模拟，不会连接商店。',
              style: theme.typography.body.sm,
            ),
            const SizedBox(height: 18),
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
                  child: OptionButton(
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
            else ...[
              if (vm.busy) const Text('正在检查安装包和渠道…'),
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
                        key: batchKey,
                      ),
                      FTextField(
                        key: ValueKey(generation),
                        focusNode: commonFocus,
                        label: const Text('通用更新说明'),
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
                      const SizedBox(height: 24),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '发布目标 · 已选 ${selected.length}',
                            style: theme.typography.display.lg,
                          ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              OptionButton(
                                '添加安装包',
                                false,
                                () => navigate('/apps/$id'),
                              ),
                              OptionButton(
                                '渠道绑定',
                                false,
                                () => navigate('/apps/$id/channels'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (groups.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 22),
                          child: Text('还没有绑定渠道，请先点击“渠道绑定”。'),
                        ),
                      for (final market in groups) ...[
                        const SizedBox(height: 18),
                        Text(
                          market.label,
                          style: theme.typography.body.md.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        for (final row in selected.where(
                          (r) => r.market == market,
                        ))
                          _selected(context, row),
                        for (final link in links)
                          if (vm.accounts.find(link.accountId)
                              case final Account a
                              when a.market == market &&
                                  !selected.any(
                                    (r) =>
                                        r.market == market &&
                                        r.identifier ==
                                            link.target.identity.identifier &&
                                        (a.demo || r.linkId == link.id),
                                  ))
                            FItem(
                              prefix: Icon(
                                a.demo || a.online && link.matched
                                    ? FLucideIcons.square
                                    : FLucideIcons.lock,
                              ),
                              title: Text(
                                link.target.identity.identifier,
                                maxLines: 6,
                              ),
                              subtitle: Text(
                                '${a.display} · ${!a.demo && !a.online
                                    ? "请开启真实连接并重新核验"
                                    : !a.usable
                                    ? a.status
                                    : link.status}',
                              ),
                              onPress: !a.demo && (!a.online || !link.matched)
                                  ? null
                                  : () {
                                      repairIssue = null;
                                      expanded = link.id;
                                      vm.select(link, a);
                                    },
                            ),
                      ],
                      const SizedBox(height: 24),

                      if (clearing) const Text('确定清空当前草稿？安装包与渠道绑定会保留。'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (clearing) ...[
                            OptionButton('确定清空', true, () {
                              clearing = false;
                              generation++;
                              batchKey = GlobalKey<_BatchPanelState>();
                              incoming = null;
                              expanded = null;
                              repairIssue = null;
                              vm.clear();
                            }),
                            OptionButton(
                              '取消',
                              false,
                              () => setState(() => clearing = false),
                            ),
                          ] else ...[
                            FButton(
                              mainAxisSize: .min,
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
                              child: Text(
                                vm.busy ? '预检中…' : '开始预检（${selected.length}）',
                              ),
                            ),
                            if (selected.isNotEmpty || draft.notes.isNotEmpty)
                              FButton(
                                mainAxisSize: .min,
                                variant: .ghost,
                                onPress: () => setState(() => clearing = true),
                                child: const Text('清空草稿'),
                              ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ],
      );
    },
  );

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FItem(
          prefix: const Icon(FLucideIcons.squareCheck),
          title: Text(row.identifier, maxLines: 6),
          subtitle: Text(
            '${account?.display ?? "原账号已删除"} · $version · ${row.action.label}',
            maxLines: 6,
          ),
          suffix: Icon(
            open ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
          ),
          onPress: () => setState(() {
            repairIssue = null;
            expanded = open ? null : row.linkId;
          }),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 18),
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
                  )
                else
                  Text('${link.remote.name} · ${link.remote.remoteId}'),
                if (row.origin case final int origin)
                  Text('修复任务 #$origin · 请换用新构建并重新预检。'),
                _Options(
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
                OptionButton('从草稿移除', false, () => vm.remove(row)),
              ],
            ),
          ),
      ],
    );
  }
}

class _Options extends StatelessWidget {
  const _Options(
    this.vm,
    this.row,
    this.notesFocus,
    this.actionFocus, {
    super.key,
  });
  final FocusNode notesFocus, actionFocus;
  final PublishViewModel vm;
  final DraftTarget row;

  @override
  Widget build(BuildContext context) {
    final market = row.market;
    final options = row.candidates(vm.library, vm.appId);
    final theme = context.theme;
    final live = vm.draft.live;
    final manual = live ? market.liveManual : market.manual;
    final upload = row.action == PublishAction.upload;
    void mode(bool dual) => vm.edit(() {
      row.packageOverride = true;
      if (row.dual == dual) return;
      row.dual = dual;
      row.suggest(vm.library, vm.appId);
    });
    void action(PublishAction a) => vm.edit(() {
      row.action = a;
      row.actionOverride = true;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (row.packageOverride || row.actionOverride)
          Text(
            '独立设置 · ${[if (row.packageOverride) "安装包", if (row.actionOverride) "发布方式"].join("、")}。批量修改时默认保留。',
            style: theme.typography.body.sm,
          ),
        if (live ? market.liveDual : market.dual)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OptionButton('单包', !row.dual, () => mode(false)),
              OptionButton('32 位 + 64 位双包', row.dual, () => mode(true)),
            ],
          ),
        if (options.isEmpty) const Text('没有可用的安装包，请重新导入。'),
        for (final (index, hash) in row.hashes.indexed) ...[
          Text(
            row.dual ? (index == 0 ? '选择 32 位包' : '选择 64 位包') : '安装包',
            style: theme.typography.body.sm.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (options.isNotEmpty &&
              hash != null &&
              !options.any((p) => p.hash == hash))
            Text(
              '原副本不可用，请恢复或重新选择',
              style: TextStyle(color: theme.colors.error),
            ),
          if (row.dual && !options.any((p) => matches(p, index)))
            const Text('没有匹配架构的 APK'),
          for (final p in options.where((p) => matches(p, index)))
            FItem(
              prefix: Icon(
                hash == p.hash ? FLucideIcons.circleCheck : FLucideIcons.circle,
              ),
              title: Text(p.filename, maxLines: 8),
              subtitle: Text(
                '${p.info.version} (${p.info.build}) · ${p.info.apkKind?.label ?? "IPA"} · ${fileSize(p.size)}\n${p.info.signature.status.label} · SHA-256 ${p.hash.substring(0, 12)}…',
              ),
              onPress: () => vm.edit(() {
                row.packageOverride = true;
                if (index == 0) {
                  row.first = p.hash;
                } else {
                  row.second = p.hash;
                }
              }),
            ),
        ],
        Focus(
          focusNode: actionFocus,
          canRequestFocus: false,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OptionButton('仅上传', upload, () => action(PublishAction.upload)),
              OptionButton('上传并提审', !upload, () {
                if (upload) {
                  action(manual ? PublishAction.manual : PublishAction.review);
                }
              }),
            ],
          ),
        ),
        if (upload && market == Market.xiaomi)
          const Text('小米上传后会自动提审。选“仅上传”将跳过小米。'),
        if (!upload) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (manual)
                OptionButton(
                  '手动上架',
                  row.action == PublishAction.manual,
                  () => action(PublishAction.manual),
                ),
              OptionButton(
                '审核通过后自动上架',
                row.action == PublishAction.automatic,
                () => action(PublishAction.automatic),
              ),
            ],
          ),
          if (!manual && row.action == PublishAction.review)
            const Text('此渠道只支持自动上架，请确认上架方式。'),
        ],
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(row.notes == null ? '使用通用说明' : '独立更新说明'),
            OptionButton(
              row.notes == null ? '单独编辑' : '改用通用说明',
              false,
              () => vm.edit(
                () => row.notes = row.notes == null ? vm.draft.notes : null,
              ),
            ),
          ],
        ),
        if (row.notes != null)
          FTextField(
            focusNode: notesFocus,
            control: .managed(
              initial: TextEditingValue(text: row.notes!),
              onChange: (v) {
                if (v.text != row.notes) {
                  vm.edit(() => row.notes = v.text, typing: true);
                }
              },
            ),
            minLines: 2,
            maxLines: 5,
            hint: '填写此目标的更新说明',
          ),
        if (live && market.fieldsForUpdate.isNotEmpty) ...[
          const Text('留空时沿用商店资料。请补齐必填项，勿填写密钥或密码。'),
          for (final field in market.fieldsForUpdate.entries)
            if (field.key == 'icon')
              Align(
                alignment: Alignment.centerLeft,
                child: OptionButton(
                  row.extras.containsKey('icon') ? '更换已选 PNG 图标' : '选择 PNG 图标',
                  false,
                  () => vm.icon(row),
                ),
              )
            else
              FTextField(
                key: ValueKey((row.linkId, field.key)),
                label: Text(field.value),
                control: .managed(
                  initial: TextEditingValue(text: row.extras[field.key] ?? ''),
                  onChange: (v) => vm.edit(() {
                    if (v.text.trim().isEmpty) {
                      row.extras.remove(field.key);
                    } else {
                      row.extras[field.key] = v.text.trim();
                    }
                  }, typing: true),
                ),
              ),
        ],
        if (!upload)
          Text(
            '${live ? "真实提审" : "模拟提审"} · ${(row.notes ?? vm.draft.notes).runes.length} / ${market.noteLimit} 字符',
          ),
      ],
    );
  }

  bool matches(LocalPackage p, int index) =>
      !row.dual ||
      p.info.apkKind == (index == 0 ? ApkKind.arm32 : ApkKind.arm64);
}
