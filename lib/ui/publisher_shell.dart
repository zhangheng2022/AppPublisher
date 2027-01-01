import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../app/local_repositories.dart';
import '../data/models/release_tasks.dart';
import 'features/updates/update_controller.dart';
import 'shared/feedback.dart';

final _batchNotices = StreamProvider.autoDispose<BatchSummary>((ref) async* {
  final queue = ref.watch(queueProvider);
  if (queue == null) return;
  final last = <int, String>{};
  await for (final id in queue.updates) {
    if (id == null) continue;
    final batch = queue.summary(id);
    if (batch == null) continue;
    if (batch.group == BatchGroup.running) {
      last.remove(id);
      continue;
    }
    final status = batchStatus(
      batch.jobs
          .where((j) => j.attention || j.phase.terminal)
          .map((j) => j.status),
    );
    if (last[id] == status) continue;
    last[id] = status;
    yield batch;
  }
});

enum Destination {
  apps('/', '应用管理', FLucideIcons.layoutGrid),
  releases('/releases', '发布记录', FLucideIcons.history),
  accounts('/accounts', '渠道账号', FLucideIcons.keyRound),
  guide('/guide', '使用帮助', FLucideIcons.bookOpen);

  const Destination(this.path, this.label, this.icon);
  final String path;
  final String label;
  final IconData icon;
  String get shortLabel => switch (this) {
    apps => '应用',
    releases => '记录',
    accounts => '账号',
    guide => '指南',
  };
}

class PublisherShell extends ConsumerWidget {
  const PublisherShell({required this.path, required this.child, super.key});

  final String path;
  final Widget child;

  Widget _listenForNotices(BuildContext context, WidgetRef ref, Widget? body) {
    ref.listen(_batchNotices, (_, next) {
      if (next case AsyncData(:final value)) {
        final summary = value.summary;
        final label = summary.length > 44
            ? '${value.jobs.length} 个目标 · ${value.group.label}，请查看发布记录'
            : summary;
        showNotice(
          context,
          '批次 #${value.id} · $label',
          warning: value.attention,
        );
      }
    });
    return body!;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(updatesProvider);
    Widget updateLink(bool wide) => ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final label = switch (updates.phase) {
          UpdatePhase.available => '发现新版本',
          UpdatePhase.waiting || UpdatePhase.installing => '等待更新',
          UpdatePhase.downloading => '下载中',
          UpdatePhase.failed => '更新失败',
          _ => '应用更新',
        };
        void open() => context.go('/updates');
        if (!wide) {
          final button = FButton(
            size: .sm,
            variant: path == '/updates' ? .secondary : .ghost,
            selected: path == '/updates',
            mainAxisSize: .min,
            onPress: open,
            child: label == '应用更新'
                ? const Icon(
                    FLucideIcons.download,
                    size: 16,
                    semanticLabel: '应用更新',
                  )
                : Text(label),
          );
          return label == '应用更新'
              ? FTooltip(tipBuilder: (_, _) => Text(label), child: button)
              : button;
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: FSidebarItem(
            icon: const Icon(FLucideIcons.download),
            label: Text(label),
            selected: path == '/updates',
            onPress: open,
          ),
        );
      },
    );
    final current = Destination.values.firstWhere(
      (d) => path == d.path || path.startsWith('${d.path}/'),
      orElse: () => Destination.apps,
    );
    final theme = context.theme;
    final brand = Row(
      spacing: 10,
      children: [
        Image.asset(
          'assets/logo.png',
          width: 32,
          height: 32,
          excludeFromSemantics: true,
        ),
        Flexible(
          child: Text(
            'AppPublisher',
            style: theme.typography.display.lg.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );

    Widget item(Destination d) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: FSidebarItem(
        icon: Icon(d.icon),
        label: Text(d.label),
        selected: path != '/updates' && current == d,
        onPress: () => context.go(d.path),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 720 && constraints.maxHeight >= 360;
        final sidebar = wide
            ? SizedBox(
                width: 208,
                child: FSidebar(
                  header: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 12, 18),
                    child: brand,
                  ),
                  footer: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (Platform.isWindows) updateLink(true),
                      item(Destination.guide),
                    ],
                  ),
                  children: [
                    for (final d in Destination.values)
                      if (d != Destination.guide) item(d),
                  ],
                ),
              )
            : null;
        return FScaffold(
          childPad: false,
          header: wide
              ? null
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.42,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    padding: EdgeInsets.symmetric(
                      horizontal: constraints.maxWidth < 360 ? 3 : 10,
                      vertical: 6,
                    ),
                    child: Wrap(
                      spacing: constraints.maxWidth < 360 ? 0 : 2,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final d in Destination.values)
                          FButton(
                            size: .sm,
                            variant: path != '/updates' && d == current
                                ? .secondary
                                : .ghost,
                            selected: path != '/updates' && d == current,
                            mainAxisSize: .min,
                            onPress: () => context.go(d.path),
                            child: Text(
                              constraints.maxWidth < 480
                                  ? d.shortLabel
                                  : d.label,
                              semanticsLabel: d.label,
                            ),
                          ),
                        if (Platform.isWindows) updateLink(false),
                      ],
                    ),
                  ),
                ),
          child: NoticeArea(
            wide: wide,
            child: Consumer(
              builder: _listenForNotices,
              child: Row(
                children: [
                  ?sidebar,
                  Expanded(child: child),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class PublisherPage extends StatelessWidget {
  const PublisherPage({
    required this.title,
    required this.children,
    this.backTo,
    this.backLabel = '返回',
    this.onBack,
    this.maxWidth = 1056,
    this.actions,
    this.header,
    this.footer,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final String? backTo;
  final String backLabel;
  final VoidCallback? onBack;
  final double maxWidth;
  final Widget? actions, header, footer;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow =
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(560);
        final pinHeader =
            header != null &&
            !narrow &&
            constraints.maxHeight >= 540 &&
            MediaQuery.textScalerOf(context).scale(14) <= 18;
        final padding = theme.style.pagePadding;
        final inset = narrow ? 16.0 : padding.left;
        final short =
            constraints.maxHeight < 320 ||
            (narrow && MediaQuery.textScalerOf(context).scale(14) > 18);
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    short
                        ? 6
                        : narrow
                        ? 12
                        : padding.top,
                    inset,
                    short ? 6 : 16,
                  ),
                  child: Row(
                    spacing: 8,
                    children: [
                      if (backTo != null || onBack != null)
                        FButton(
                          size: .sm,
                          variant: .outline,
                          mainAxisSize: .min,
                          prefix: const Icon(FLucideIcons.arrowLeft),
                          onPress:
                              onBack ??
                              () => context.canPop()
                                  ? context.pop()
                                  : context.go(backTo!),
                          child: Text(backLabel),
                        ),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: narrow || short
                                ? theme.typography.display.xl
                                : theme.typography.display.xl2,
                          ),
                        ),
                      ),
                      if (!narrow) ?actions,
                    ],
                  ),
                ),
                if (pinHeader)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: header,
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      inset,
                      2,
                      inset,
                      footer == null ? inset : 16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (narrow && actions != null) ...[
                          actions!,
                          const SizedBox(height: 16),
                        ],
                        if (!pinHeader && header != null) header!,
                        ...children,
                        if (short && footer != null) footer!,
                      ],
                    ),
                  ),
                ),
                if (!short && footer != null)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FDivider(
                          style: .delta(padding: .value(EdgeInsets.zero)),
                        ),
                        footer!,
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
