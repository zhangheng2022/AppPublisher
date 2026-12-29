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
  const ImportPanel(this.preferred, this.identity, {super.key});
  final int preferred;
  final Identity identity;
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
    final format = widget.identity.platform == 'iOS' ? 'IPA' : 'APK';
    final quiet = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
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
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border.all(
                color: hovering ? theme.colors.primary : theme.colors.border,
              ),
              borderRadius: BorderRadius.circular(12),
              color: hovering ? theme.colors.secondary : theme.colors.card,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 14,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    Text(
                      hovering ? '松开以导入' : '拖入已签名的 $format',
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
                    variant: .outline,
                    mainAxisSize: .min,
                    onPress: enabled
                        ? () => vm.choose(widget.preferred, widget.identity)
                        : null,
                    prefix: const Icon(FLucideIcons.folderOpen),
                    child: Text('选择 $format'),
                  ),
              ],
            ),
          ),
        ),
        if (async.hasError) Text('无法打开本地数据。请关闭其他窗口或检查文件夹权限。', style: quiet),
        if (state?.message case final String message) Text(message),
        if (state != null &&
            (vm.batchIdentity == widget.identity &&
                vm.batchTarget == widget.preferred))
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
