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
import '../../shared/feedback.dart';
import '../../shared/option_button.dart';
import 'preflight_panel.dart';
import 'publish_view_model.dart';
import 'target_options.dart';

import '../accounts/accounts_view_model.dart';
import '../accounts/bindings_page.dart';
import '../packages/import_panel.dart';
import '../packages/library_view_model.dart';
import '../../shared/sections.dart';

class PublishPage extends ConsumerWidget {
  const PublishPage(this.appId, {this.repair = false, super.key});
  final bool repair;
  final int appId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final local = ref.watch(localRepositories);
    if (!local.hasValue) {
      return const PublisherPage(
        title: '准备发布',
        children: [LocalDataStatus('正在打开草稿…')],
      );
    }
    return _Editor(
      ref.watch(publishProvider(appId)),
      repair,
      key: ValueKey(appId),
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor(this.vm, this.repair, {super.key});
  final bool repair;
  final PublishViewModel vm;
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  PublishViewModel get vm => widget.vm;
  bool choosing = true, automatic = true, packages = true;
  Map<Channel, Lookup> verified = {};
  int? expanded;

  final repairKey = GlobalKey();
  final commonFocus = FocusNode();
  final notesFocus = FocusNode();
  final actionFocus = FocusNode();
  String? repairIssue;
  void fix(TargetCheck result) {
    expanded = result.target.linkId;
    repairIssue = result.errors.firstOrNull ?? '请核对发布方式';
    packages = RegExp('版本|包|副本|签名|构建|架构').hasMatch(repairIssue!);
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

  @override
  void initState() {
    super.initState();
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

  void adjust() {
    vm.save();
    if (vm.unsaved) return;
    vm.back();
    setState(() {
      automatic = false;
      choosing = true;
      repairIssue = null;
    });
  }

  void ready(List<AppLink> links, Map<Channel, Lookup> results) {
    vm.useVerified(links, results);
    setState(() {
      verified = results;
      choosing = false;
      automatic = false;
      packages = true;
      expanded = widget.repair ? vm.draft.rows.lastOrNull?.linkId : null;
    });
  }

  void assign(List<String> hashes) {
    vm.refresh();
    final messages = <String>[];
    final rows = vm.draft.rows;
    final matches = <Identity, Set<String>>{};
    for (final hash in hashes) {
      final p = vm.library.find(hash);
      if (p == null) continue;
      if (p.appId != vm.appId ||
          !rows.any((row) => row.identity == p.info.identity)) {
        messages.add('${p.filename} 与所选渠道或已确认签名不匹配，请检查归属');
        continue;
      }
      (matches[p.info.identity] ??= {}).add(hash);
    }
    for (final entry in matches.entries) {
      final files = entry.value.toList();
      if (files.length > 1) {
        final kinds = files
            .map((h) => vm.library.find(h)!.info.apkKind)
            .toSet();
        if (files.length != 2 ||
            !kinds.containsAll([ApkKind.arm32, ApkKind.arm64])) {
          messages.add('${entry.key.identifier} 有多个安装包，请从历史包中选择或展开渠道单独选包');
          continue;
        }
        if (vm.library.find(files.first)!.info.apkKind == ApkKind.arm64) {
          files.insert(0, files.removeLast());
        }
      }
      final targets = {
        for (final row in rows)
          if (row.identity == entry.key) row.linkId,
      };
      final notes = vm.applyGroup(
        identity: entry.key,
        selected: targets,
        followPackage: targets.length == 1 ? targets : const {},
        hashes: files,
        action: null,
      );
      messages.addAll(notes.where((m) => !m.contains('已换包')));
    }
    setState(() => vm.message = messages.isEmpty ? null : messages.join('\n'));
  }

  void next() {
    vm.save();
    if (vm.unsaved) return;
    setState(() {
      packages = false;
      expanded = vm.draft.rows.length == 1 ? vm.draft.rows.first.linkId : null;
      repairIssue = null;
      vm.message = null;
    });
  }

  Future<void> confirm() async {
    await vm.confirm();
    if (!mounted || vm.report != null || vm.error != null || !context.mounted) {
      return;
    }
    if (vm.lastBatch case final int id) {
      if (vm.message case final message?) showNotice(context, message);
      context.pushReplacement('/releases/batch/$id');
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final libraryState = library.value;
    final importing = libraryState?.busy ?? false;
    if (libraryState != null) vm.library = libraryState.library;
    ref.listen(libraryProvider, (previous, current) {
      if (!choosing &&
          packages &&
          previous?.value?.busy == true &&
          current.value?.busy == false &&
          ref.read(libraryProvider.notifier).batchTarget == vm.appId) {
        final hashes = current.requireValue.batch
            .map((item) => item.hash)
            .nonNulls
            .toList();
        Future.microtask(() {
          if (mounted && !choosing && packages) assign(hashes);
        });
      }
    });
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final draft = vm.draft;
        final name = vm.library.apps[vm.appId];
        final rows = draft.rows;
        final review = vm.report != null;
        final busy = importing || vm.busy;
        if (name == null) {
          return const PublisherPage(
            title: '准备发布',
            backTo: '/',
            children: [Text('未找到应用')],
          );
        }
        if (choosing && vm.unsaved && vm.error != null) {
          return PublisherPage(
            title: '恢复草稿',
            backTo: '/',
            children: [
              errorAlert(vm.error!),
              OptionButton('重试保存', false, vm.save),
            ],
          );
        }
        if (choosing && vm.busy) {
          return const PublisherPage(
            title: '准备发布',
            children: [LoadingStatus('正在检查草稿…')],
          );
        }
        if (choosing) {
          return BindingsPage(
            vm.appId,
            draft: draft,
            automatic: automatic,
            onVerified: ready,
            onBack: () {
              if (ref.read(accountsProvider).value?.busy == true) return;
              if (verified.isNotEmpty) {
                setState(() => choosing = false);
              } else if (context.canPop()) {
                context.pop();
              } else {
                context.go('/');
              }
            },
          );
        }
        final step = review
            ? 2
            : packages
            ? 0
            : 1;
        const labels = ['导入安装包', '准备发布', '预检确认'];
        final unified = rows.where((r) => !r.actionOverride);
        final missing = rows
            .where(
              (r) => r.hashes.any(
                (h) =>
                    h == null ||
                    !r.candidates(vm.library, vm.appId).any((p) => p.hash == h),
              ),
            )
            .toSet();
        final identities = rows.map((r) => r.identity).toSet();
        final status = packages && !review
            ? '${rows.length - missing.length}/${rows.length} 个渠道已选包'
            : '${rows.length} 个渠道';
        return PublisherPage(
          key: ValueKey(step),
          title: name,
          backLabel: step == 0 ? '返回' : '上一步',
          onBack: () {
            if (busy) return;
            vm.save();
            if (vm.unsaved) return;
            if (review) {
              vm.back();
            } else if (!packages) {
              setState(() {
                packages = true;
                expanded = null;
                repairIssue = null;
              });
            } else if (context.canPop()) {
              context.pop();
            } else {
              context.go('/');
            }
          },
          footer: review
              ? null
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FButton(
                        size: .sm,
                        variant: .ghost,
                        mainAxisSize: .min,
                        onPress: busy
                            ? null
                            : () async {
                                if (!await confirmAction(
                                      context,
                                      '清空草稿',
                                      '清空当前草稿？保留渠道配置和安装包。',
                                      action: '确定清空',
                                    ) ||
                                    !context.mounted ||
                                    vm.busy ||
                                    ref.read(libraryProvider).value?.busy ==
                                        true) {
                                  return;
                                }
                                vm.clear();
                                if (!vm.unsaved) {
                                  showNotice(context, '草稿已清空');
                                  context.go('/');
                                }
                              },
                        child: const Text('清空草稿'),
                      ),
                      FButton(
                        mainAxisSize: .min,
                        prefix: vm.busy
                            ? const FCircularProgress.loader(size: .sm)
                            : null,
                        suffix: vm.busy
                            ? null
                            : const Icon(FLucideIcons.arrowRight),
                        variant: missing.isNotEmpty ? .secondary : .primary,
                        onPress: busy || rows.isEmpty || missing.isNotEmpty
                            ? null
                            : packages
                            ? next
                            : vm.check,
                        child: Text(
                          vm.busy
                              ? '正在检查…'
                              : packages
                              ? '下一步：准备发布'
                              : '开始预检（${rows.length}）',
                        ),
                      ),
                    ],
                  ),
                ),
          header: Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final (i, label) in labels.indexed)
                      Semantics(
                        selected: i == step,
                        child: FBadge(
                          variant: i == step
                              ? .primary
                              : i < step
                              ? .secondary
                              : .outline,
                          child: i < step
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 5,
                                  children: [
                                    const Icon(
                                      FLucideIcons.check,
                                      size: 14,
                                      semanticLabel: '已完成',
                                    ),
                                    Text(label),
                                  ],
                                )
                              : Text('${i + 1}  $label'),
                        ),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '$status · ${vm.unsaved ? "尚未保存" : "草稿已保存"}',
                      style: context.theme.typography.body.sm.copyWith(
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                    if (!review)
                      OptionButton('调整渠道', false, busy ? null : adjust),
                  ],
                ),
              ],
            ),
          ),
          children: [
            if (vm.error case final String error) ...[
              errorAlert(error),
              if (vm.unsaved) OptionButton('重试保存', false, vm.save),
            ],
            if (review)
              PreflightPanel(vm, fix, confirm)
            else ...[
              if (packages) ...[
                if (library.hasError)
                  errorAlert('无法打开本地数据。请关闭其他窗口或检查文件夹权限。')
                else if (libraryState?.message case final String message)
                  FAlert(title: Text(message)),
                if (vm.message case final String message)
                  FAlert(title: Text(message)),
              ] else ...[
                TaskPanel(
                  children: [
                    SectionHeading(
                      '发布设置',
                      action: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final action in [
                            PublishAction.upload,
                            PublishAction.automatic,
                          ])
                            OptionButton(
                              action == PublishAction.upload
                                  ? '统一仅上传'
                                  : '统一提审 · 审核通过后自动上架',
                              unified.isNotEmpty &&
                                  unified.every((r) => r.action == action),
                              busy || unified.isEmpty
                                  ? null
                                  : () => vm.edit(() {
                                      for (final row in unified) {
                                        row.action = action;
                                      }
                                    }),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      unified.isEmpty
                          ? '所有渠道均已单独设置。展开渠道可恢复跟随统一方式。'
                          : '预检只查询商店，确认后才会上传。展开渠道可单独设置，统一修改时会跳过该渠道。',
                      style: context.theme.typography.body.sm.copyWith(
                        color: context.theme.colors.mutedForeground,
                      ),
                    ),
                    if (rows.any(
                      (r) =>
                          r.market == Market.xiaomi &&
                          r.action == PublishAction.upload,
                    ))
                      errorAlert('小米上传即提审，请选择提审方式或移出本次发布。'),
                    FTextField(
                      readOnly: busy,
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
                  ],
                ),
                const SizedBox(height: 16),
              ],
              PlatformPanels(
                children: [
                  for (final id in identities)
                    _platform(
                      context,
                      rows.where((r) => r.identity == id).toList(),
                      missing,
                    ),
                ],
              ),
              if (rows.isEmpty) const Text('请点击「调整渠道」选择本次发布范围。'),
            ],
          ],
        );
      },
    );
  }

  Widget _platform(
    BuildContext context,
    List<DraftTarget> rows,
    Set<DraftTarget> missing,
  ) {
    final identity = rows.first.identity;
    final theme = context.theme;
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    if (!packages) {
      return TaskPanel(
        children: [
          SectionHeading(
            identity.platform,
            action: Text(identity.identifier, style: muted),
          ),
          for (final row in rows) ...[
            FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
            _selected(context, row),
          ],
        ],
      );
    }
    final multiple = rows.length > 1;
    final shared = rows.where((r) => !multiple || !r.packageOverride);
    final hashes = shared.expand((r) => r.hashes).nonNulls.toSet();
    final mixed = shared.any((r) => !r.hashes.toSet().containsAll(hashes));
    final count = rows.where(missing.contains).length;
    return TaskPanel(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            SectionHeading(
              identity.platform,
              action: Text(
                count == 0
                    ? '已选包'
                    : multiple
                    ? '$count 个渠道待选包'
                    : '待选包',
                style: count == 0
                    ? muted
                    : muted.copyWith(color: theme.colors.primary),
              ),
            ),
            Text(identity.identifier, style: muted),
          ],
        ),
        ImportPanel(
          vm.appId,
          identity,
          key: ValueKey(identity),
          candidates: rows.first.candidates(vm.library, vm.appId),
          selected: mixed ? const {} : hashes,
          multiple: multiple,
          onSelect: shared.isEmpty ? null : (p) => assign([p.hash]),
        ),
        FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
        if (multiple)
          Text(
            shared.isEmpty
                ? '各渠道独立选包，展开可更换'
                : mixed
                ? '各渠道选包不同，选择共用包可统一更换'
                : '默认共用安装包，展开渠道可单独更换',
            style: muted,
          ),
        for (final row in rows)
          _selected(
            context,
            row,
            showPackage:
                multiple &&
                (row.packageOverride || missing.contains(row) || mixed),
          ),
      ],
    );
  }

  Widget _selected(
    BuildContext context,
    DraftTarget row, {
    bool showPackage = false,
  }) {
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
        .map(
          (p) => p?.cached == true
              ? '${p!.filename} · ${p.info.version} (${p.info.build})'
              : '待选包',
        )
        .toSet()
        .join(' / ');
    final theme = context.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FItem(
          style: cardItemStyle(context, padding: const EdgeInsets.all(8)),
          title: Text(
            '${row.market.label}  ·  ${account?.display ?? "原账号已删除"}',
            maxLines: 6,
            style: theme.typography.body.md.copyWith(fontWeight: .w600),
          ),
          subtitle: LayoutBuilder(
            builder: (context, size) => Wrap(
              spacing: 10,
              runSpacing: 2,
              children: [
                if (!packages && row.actionOverride) const Text('单独设置'),
                if (!packages && row.notes != null) const Text('独立更新说明'),
                if (open && !stale)
                  Text(
                    '${link.remote.name} · ${link.remote.remoteId}',
                    maxLines: 6,
                  ),
                if (verified[(identity: row.identity, market: row.market)]
                    case final Lookup lookup) ...[
                  if (lookup.issue.isEmpty ||
                      lookup.version.isNotEmpty ||
                      lookup.build.isNotEmpty)
                    Text(
                      row.market == Market.xiaomi
                          ? '商店回显（在架待核实） ${lookup.online}'
                          : '线上 ${lookup.online}',
                    ),
                  if (lookup.issue.isNotEmpty) Text(lookup.issue),
                ],
                if (!packages || showPackage)
                  Text(
                    packages
                        ? [
                            version,
                            if (row.packageOverride) '独立包',
                            if (files.any(
                              (p) =>
                                  p?.info.signature.status ==
                                  Signature.detected,
                            ))
                              Signature.detected.label,
                          ].join(' · ')
                        : '$version · ${row.action.label}',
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
            padding: EdgeInsets.symmetric(horizontal: 4, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                if (repairIssue != null)
                  Focus(
                    autofocus: true,
                    key: repairKey,
                    child: errorAlert(repairIssue!),
                  ),
                if (stale) errorAlert('账号或绑定已更改，请移除后重新选择。'),
                if (row.origin case final int origin)
                  Text('修复任务 #$origin · 请按驳回原因修改资料或换包，再重新预检。'),
                TargetOptions(
                  vm,
                  row,
                  notesFocus,
                  actionFocus,
                  packagesOnly: packages,
                  key: ValueKey((row.linkId, packages)),
                ),
                if (repairIssue != null) OptionButton('检查渠道', false, adjust),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
