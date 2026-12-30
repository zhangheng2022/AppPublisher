import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
import '../../../app/local_repositories.dart';
import '../../shared/file_size.dart';
import 'library_view_model.dart';

void _details(BuildContext context, LocalPackage package) =>
    context.push('/apps/package/${package.hash}');

class ImportPanel extends ConsumerStatefulWidget {
  const ImportPanel(
    this.preferred,
    this.identity, {
    required this.candidates,
    required this.selected,
    required this.multiple,
    required this.onSelect,
    super.key,
  });
  final List<LocalPackage> candidates;
  final Set<String> selected;
  final bool multiple;
  final ValueChanged<LocalPackage>? onSelect;
  final int preferred;
  final Identity identity;
  @override
  ConsumerState<ImportPanel> createState() => _ImportPanelState();
}

class _ImportPanelState extends ConsumerState<ImportPanel> {
  bool hovering = false, history = false, remote = false;
  final url = TextEditingController(), digest = TextEditingController();
  @override
  void dispose() {
    url.dispose();
    digest.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(libraryProvider);
    final state = async.value;
    final vm = ref.read(libraryProvider.notifier);
    final enabled = state != null && !state.busy;
    final theme = context.theme;
    final format = widget.identity.platform == 'iOS' ? 'IPA' : 'APK';
    final quiet = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final current = widget.candidates.where(
      (p) => widget.selected.contains(p.hash),
    );
    final others = widget.candidates.where(
      (p) => !widget.selected.contains(p.hash),
    );
    final hasHistory = widget.onSelect != null && others.isNotEmpty;
    final quickPick = current.isEmpty && others.length == 1;
    final active =
        state != null &&
        vm.batchIdentity == widget.identity &&
        vm.batchTarget == widget.preferred;
    Widget file(LocalPackage p, {required bool selected}) {
      final info = p.info;
      return FItem(
        prefix: const Icon(FLucideIcons.package),
        title: Text(
          p.filename,
          maxLines: 6,
          style: theme.typography.body.md.copyWith(fontWeight: .w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            Text(
              '${info.version} (${info.build}) · ${info.apkKind?.label ?? "IPA"} · ${fileSize(p.size)}',
              maxLines: 4,
            ),
            Text(
              info.signature.status.label,
              maxLines: 3,
              style: info.signature.status == Signature.verified
                  ? quiet
                  : quiet.copyWith(
                      color: theme.colors.brightness == .dark
                          ? const Color(0xffffbd75)
                          : const Color(0xff924000),
                    ),
            ),
          ],
        ),
        suffix: selected
            ? const Icon(FLucideIcons.chevronRight, size: 16)
            : Text(widget.multiple ? '设为共用' : '使用此包'),
        onPress: !enabled
            ? null
            : selected
            ? () => _details(context, p)
            : () {
                setState(() => history = false);
                widget.onSelect!(p);
              },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        DropTarget(
          enable: enabled && ModalRoute.isCurrentOf(context) == true,
          onDragEntered: (_) => setState(() => hovering = true),
          onDragExited: (_) => setState(() => hovering = false),
          onDragDone: (details) {
            setState(() => hovering = false);
            vm.drop(details.files, widget.preferred, widget.identity);
          },
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(
                color: hovering ? theme.colors.primary : theme.colors.border,
              ),
              borderRadius: BorderRadius.circular(10),
              color: hovering
                  ? theme.colors.secondary
                  : theme.colors.background,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                if (hovering || current.isEmpty && widget.onSelect != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      spacing: 6,
                      children: [
                        const Icon(FLucideIcons.fileUp),
                        Text(hovering ? '松开以导入' : '拖入已签名的 $format'),
                        Text('文件仅复制到本机，可多选', style: quiet),
                      ],
                    ),
                  )
                else
                  for (final p in current) file(p, selected: true),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (async.hasError)
                      FButton(
                        mainAxisSize: .min,
                        onPress: () => ref.invalidate(localRepositories),
                        child: const Text('重新打开'),
                      )
                    else if (active && state.busy)
                      FButton(
                        variant: .outline,
                        mainAxisSize: .min,
                        prefix: const Icon(FLucideIcons.hourglass),
                        onPress: vm.cancel,
                        child: const Text('取消导入'),
                      )
                    else
                      FButton(
                        size: .sm,
                        variant: current.isEmpty && widget.onSelect != null
                            ? .primary
                            : .outline,
                        mainAxisSize: .min,
                        onPress: enabled
                            ? () => vm.choose(widget.preferred, widget.identity)
                            : null,
                        prefix: const Icon(FLucideIcons.folderOpen),
                        child: Text(
                          widget.onSelect == null
                              ? '导入 $format'
                              : current.isEmpty
                              ? '选择 $format'
                              : '更换 $format',
                        ),
                      ),
                    if (enabled)
                      FButton(
                        size: .sm,
                        variant: .ghost,
                        mainAxisSize: .min,
                        onPress: () => setState(() {
                          remote = !remote;
                          if (!remote) {
                            url.clear();
                            digest.clear();
                          }
                        }),
                        child: Text(remote ? '收起链接' : '从链接导入'),
                      ),
                    if (hasHistory && !quickPick)
                      FButton(
                        size: .sm,
                        variant: .ghost,
                        mainAxisSize: .min,
                        onPress: enabled
                            ? () => setState(() => history = !history)
                            : null,
                        child: Text(
                          history ? '收起历史包' : '历史包（${others.length}）',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (state?.message case final message?)
          Text(message, style: TextStyle(color: theme.colors.error)),
        if (remote && enabled) ...[
          FTextField(
            label: Text('$format 下载直链（最大 6 GiB）'),
            hint: 'https://…',
            control: .managed(controller: url),
          ),
          FTextField(
            label: const Text('预期 SHA-256（可选）'),
            control: .managed(controller: digest),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              mainAxisSize: .min,
              size: .sm,
              onPress: () async {
                final address = url.text, sha = digest.text;
                url.clear();
                digest.clear();
                setState(() => remote = false);
                await vm.download(
                  address,
                  sha,
                  widget.preferred,
                  widget.identity,
                );
              },
              child: const Text('下载并校验'),
            ),
          ),
        ],
        if (hasHistory && (quickPick || history))
          for (final p in others) file(p, selected: false),
        if (async.hasError) Text('无法打开本地数据。请关闭其他窗口或检查文件夹权限。', style: quiet),
        if (active)
          for (final (i, item) in state.batch.indexed)
            if (!widget.candidates.any((p) => p.hash == item.hash) ||
                widget.onSelect == null)
              Builder(
                builder: (context) {
                  final package = item.hash == null
                      ? null
                      : state.library.find(item.hash!);
                  final status = item.status == '待确认' && package?.appId != null
                      ? '已导入'
                      : item.status;
                  final detail = FItem(
                    title: Text(item.name, maxLines: 12),
                    subtitle: Text(
                      [
                        if (package != null)
                          '${package.info.identity.identifier} · ${package.info.version}',
                        if (item.progress case final double n when n < 1)
                          '$status ${(n * 100).floor()}%'
                        else
                          status,
                        if (package != null &&
                            item.status == '已存在' &&
                            package.appId == null)
                          '待确认',
                        if (package?.cached == false) '副本已清理',
                      ].join(' · '),
                      maxLines: 8,
                      style: item.retry
                          ? TextStyle(color: theme.colors.error)
                          : null,
                    ),
                    suffix: item.retry
                        ? FButton(
                            size: .sm,
                            variant: .outline,
                            mainAxisSize: .min,
                            onPress: enabled ? () => vm.retry(i) : null,
                            child: const Text('重试'),
                          )
                        : package == null
                        ? null
                        : const Icon(FLucideIcons.chevronRight),
                    onPress: package == null
                        ? null
                        : () => _details(context, package),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      detail,
                      if (item.progress case final double n)
                        FDeterminateProgress(value: n),
                    ],
                  );
                },
              ),
      ],
    );
  }
}

class PackageRow extends StatelessWidget {
  const PackageRow(this.item, {super.key});
  final LocalPackage item;
  @override
  Widget build(BuildContext context) {
    final info = item.info;
    final signature = info.signature.status;
    final theme = context.theme;
    final assigned = item.appId != null;
    final status = Text(
      signature.label,
      style: theme.typography.body.sm.copyWith(
        color: signature.blocked
            ? theme.colors.error
            : theme.colors.mutedForeground,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            assigned &&
            constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(540);
        return FItem(
          style: assigned
              ? .delta(
                  backgroundColor: FVariants(null, variants: const {}),
                  contentDecoration: .delta([
                    .base(.shapeDelta(color: theme.colors.card)),
                  ]),
                  padding: .value(
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  ),
                )
              : const .context(),
          prefix: assigned ? const Icon(FLucideIcons.package) : null,
          onPress: () => _details(context, item),
          title: Text(
            item.filename,
            maxLines: 8,
            style: theme.typography.body.md.copyWith(fontWeight: .w600),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                [
                  if (!assigned) info.identity.identifier,
                  '${info.version} (${info.build})',
                  item.cached ? fileSize(item.size) : '副本已清理',
                ].join(' · '),
                maxLines: 6,
                style: theme.typography.body.sm.copyWith(
                  color: theme.colors.mutedForeground,
                ),
              ),
              if (!wide) status,
            ],
          ),
          suffix: Row(
            mainAxisSize: .min,
            spacing: 14,
            children: [
              if (wide) status,
              const Icon(FLucideIcons.chevronRight, size: 16),
            ],
          ),
        );
      },
    );
  }
}
