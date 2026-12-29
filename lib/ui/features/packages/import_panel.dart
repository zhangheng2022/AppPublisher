import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
import '../../../app/local_repositories.dart';
import '../../shared/file_size.dart';
import 'library_view_model.dart';

// When adding a package from an editor, return the hash to that editor.
Future<void> _details(BuildContext context, LocalPackage package) async {
  final source = GoRouterState.of(context).extra;
  final picked = await context.push<String>(
    '/apps/package/${package.hash}',
    extra: source is int ? source : null,
  );
  if (picked != null && context.mounted && context.canPop()) {
    context.pop(picked);
  }
}

class ImportPanel extends ConsumerStatefulWidget {
  const ImportPanel({
    this.preferred,
    this.home = false,
    this.secondary = false,
    super.key,
  });
  final int? preferred;
  final bool home, secondary;
  @override
  ConsumerState<ImportPanel> createState() => _ImportPanelState();
}

class _ImportPanelState extends ConsumerState<ImportPanel> {
  bool hovering = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(libraryProvider);
    final state = async.value;
    final vm = ref.read(libraryProvider.notifier);
    final enabled = state != null && !state.busy;
    final theme = context.theme;
    final compact = widget.preferred != null && widget.secondary;
    final quiet = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final pending =
        state?.library.packages.where(
          (p) =>
              p.appId == null &&
              !state.batch.any((item) => item.hash == p.hash),
        ) ??
        const <LocalPackage>[];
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
            vm.drop(details.files, preferred: widget.preferred);
          },
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: compact
                ? const EdgeInsets.symmetric(vertical: 8, horizontal: 14)
                : EdgeInsets.all(widget.home && !widget.secondary ? 22 : 14),
            decoration: BoxDecoration(
              border: Border.all(
                color: hovering ? theme.colors.primary : theme.colors.border,
              ),
              borderRadius: BorderRadius.circular(12),
              color: hovering
                  ? theme.colors.secondary
                  : widget.secondary
                  ? theme.colors.background
                  : theme.colors.card,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 14,
              children: [
                if (compact)
                  Text(hovering ? '松开以导入' : '拖入已签名的 IPA 或 APK', style: quiet)
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      Text(
                        hovering ? '松开以导入' : '拖入已签名的 IPA 或 APK',
                        style: theme.typography.display.lg.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text('可多选，文件只复制到本机', style: quiet),
                    ],
                  ),
                if (async.hasError)
                  FButton(
                    mainAxisSize: .min,
                    onPress: () => ref.invalidate(localRepositories),
                    child: const Text('重新打开'),
                  )
                else if (state?.busy == true)
                  FButton(
                    variant: .outline,
                    mainAxisSize: .min,
                    onPress: vm.cancel,
                    child: const Text('取消导入'),
                  )
                else
                  FButton(
                    size: compact ? .sm : .md,
                    variant: widget.secondary ? .outline : .primary,
                    mainAxisSize: .min,
                    onPress: enabled
                        ? () => vm.choose(preferred: widget.preferred)
                        : null,
                    prefix: const Icon(FLucideIcons.folderOpen),
                    child: Text(state == null ? '正在打开' : '选择安装包'),
                  ),
              ],
            ),
          ),
        ),
        if (async.hasError) Text('无法打开本地数据。请关闭其他窗口或检查文件夹权限。', style: quiet),
        if (state?.message case final String message) Text(message),
        if (state != null &&
            (widget.preferred == null || vm.batchTarget == widget.preferred))
          for (final (i, item) in state.batch.indexed)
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
                if (package != null && !item.retry) {
                  final action = PackageAction(package, enabled: enabled);
                  return LayoutBuilder(
                    builder: (context, size) => size.maxWidth >= 500
                        ? Row(
                            spacing: 12,
                            children: [
                              Expanded(child: detail),
                              action,
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              detail,
                              Align(
                                alignment: Alignment.centerLeft,
                                child: action,
                              ),
                            ],
                          ),
                  );
                }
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
        if (widget.preferred == null && pending.isNotEmpty) ...[
          Text('待确认归属 · ${pending.length}', style: theme.typography.body.md),
          for (final item in pending) PackageRow(item),
        ],
      ],
    );
  }
}

class PackageAction extends StatelessWidget {
  const PackageAction(
    this.item, {
    this.enabled = true,
    this.primary = false,
    super.key,
  });
  final LocalPackage item;
  final bool enabled, primary;

  @override
  Widget build(BuildContext context) {
    if (!item.cached || item.info.signature.status.blocked) {
      return Text(item.cached ? item.info.signature.status.label : '请重新导入原包');
    }
    final app = item.appId;
    return FButton(
      mainAxisSize: .min,
      size: .sm,
      variant: primary ? .primary : .outline,
      onPress: !enabled
          ? null
          : () {
              if (app == null) {
                context.push('/apps/package/${item.hash}', extra: 'assign');
              } else if (GoRouterState.of(context).extra == app &&
                  context.canPop()) {
                context.pop(item.hash);
              } else {
                context.push('/publish/$app', extra: item.hash);
              }
            },
      child: Text(app == null ? '确认归属' : '用此包准备发布'),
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
