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
      return PublisherPage(
        title: '准备发布',
        children: [Text(local.hasError ? '无法打开草稿，请返回应用管理重试' : '正在打开草稿…')],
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
  bool choosing = true, automatic = true, packages = true, clearing = false;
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
    vm.useVerified(links);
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
          messages.add('${entry.key.identifier} 有多个安装包，请指定共用包或按渠道选择');
          continue;
        }
        if (vm.library.find(files.first)!.info.apkKind == ApkKind.arm64) {
          files.insert(0, files.removeLast());
        }
      }
      final notes = vm.applyGroup(
        identity: entry.key,
        selected: {
          for (final row in rows)
            if (row.identity == entry.key) row.linkId,
        },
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
      context.pushReplacement('/releases/batch/$id');
    }
  }

  @override
  Widget build(BuildContext context) {
    final libraryState = ref.watch(libraryProvider).value;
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
            children: [Text(vm.error!), OptionButton('重试保存', false, vm.save)],
          );
        }
        if (choosing && vm.busy) {
          return const PublisherPage(
            title: '准备发布',
            children: [Text('正在检查草稿…')],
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
            .length;
        return PublisherPage(
          key: ValueKey(step),
          title: labels[step],
          publishing: true,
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
                      if (clearing) ...[
                        const Text('清空当前草稿？保留渠道配置和安装包。'),
                        OptionButton(
                          '取消',
                          false,
                          () => setState(() => clearing = false),
                        ),
                        FButton(
                          mainAxisSize: .min,
                          variant: .destructive,
                          onPress: busy
                              ? null
                              : () {
                                  vm.clear();
                                  if (!vm.unsaved) context.go('/');
                                },
                          child: const Text('确定清空'),
                        ),
                      ] else ...[
                        OptionButton(
                          '清空草稿',
                          false,
                          busy ? null : () => setState(() => clearing = true),
                        ),
                        FButton(
                          mainAxisSize: .min,
                          onPress: busy || rows.isEmpty || missing > 0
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
                    ],
                  ),
                ),
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeading(
                name,
                action: review
                    ? null
                    : OptionButton('调整渠道', false, busy ? null : adjust),
              ),
              const SizedBox(height: 8),
              Text('${rows.length} 个渠道 · ${vm.unsaved ? "尚未保存" : "草稿已保存"}'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  for (final (i, label) in labels.indexed)
                    FBadge(
                      variant: i == step ? .primary : .secondary,
                      child: Text('${i + 1}  $label'),
                    ),
                ],
              ),
              const SizedBox(height: 20),
            ],
          ),
          children: [
            if (vm.error case final String error) ...[
              Text(error, style: TextStyle(color: context.theme.colors.error)),
              if (vm.unsaved) OptionButton('重试保存', false, vm.save),
            ],
            if (review) ...[
              const Text('请核对每个渠道的安装包与发布方式。确认后将上传，选择提审的版本会同时送审。'),
              const SizedBox(height: 14),
              PreflightPanel(vm, fix, confirm),
            ] else ...[
              if (packages) ...[
                if (vm.message case final String message) Text(message),
                if (missing > 0) Text('还有 $missing 个渠道需要选择有效安装包。'),
              ] else ...[
                const Text('预检只查询商店，确认后才会上传。单独设置的渠道将保留原方式。'),
                const SizedBox(height: 10),
                Wrap(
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
                if (unified.isEmpty) const Text('所有渠道均已单独设置。展开渠道可恢复跟随统一方式。'),
                if (rows.any(
                  (r) =>
                      r.market == Market.xiaomi &&
                      r.action == PublishAction.upload,
                ))
                  const Text('小米上传即提审，请选择提审方式或移出本次发布。'),
                const SizedBox(height: 14),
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
              const SizedBox(height: 18),
              if (rows.isEmpty) const Text('请点击「调整渠道」选择本次发布范围。'),
              for (final identity in rows.map((r) => r.identity).toSet()) ...[
                SectionHeading('${identity.platform} · ${identity.identifier}'),
                if (packages) ...[
                  const SizedBox(height: 8),
                  ImportPanel(vm.appId, identity, key: ValueKey(identity)),
                  const Text('选择共用包，或展开渠道单独更换。'),
                  for (final p
                      in rows
                          .firstWhere((r) => r.identity == identity)
                          .candidates(vm.library, vm.appId))
                    FItem(
                      prefix: const Icon(FLucideIcons.package),
                      title: Text(p.filename, maxLines: 6),
                      subtitle: Text(
                        '${p.info.version} (${p.info.build}) · ${p.info.apkKind?.label ?? "IPA"} · ${p.info.signature.status.label}',
                        maxLines: 5,
                      ),
                      suffix: const Text('设为共用'),
                      onPress: busy ? null : () => assign([p.hash]),
                    ),
                ],
                const SizedBox(height: 12),
                for (final row in rows.where((r) => r.identity == identity))
                  _selected(context, row),
              ],
            ],
          ],
        );
      },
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
        .map(
          (p) => p?.cached == true
              ? '${p!.filename} · ${p.info.version} (${p.info.build})'
              : '待选包',
        )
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
                    if (verified[(identity: row.identity, market: row.market)]
                        case final Lookup lookup)
                      Text('线上 ${lookup.version}'),
                    Text(
                      packages
                          ? '$version${row.packageOverride ? " · 独立包" : ""}'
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
                      packagesOnly: packages,
                      key: ValueKey((row.linkId, packages)),
                    ),
                    if (repairIssue != null)
                      OptionButton('检查渠道', false, adjust),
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
