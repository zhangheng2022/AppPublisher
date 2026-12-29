import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../publisher_shell.dart';
import '../../shared/sections.dart';
import '../packages/import_panel.dart';
import '../packages/library_view_model.dart';
import '../releases/queue_list.dart';
import '../releases/release_date.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apps =
        ref.watch(libraryProvider).value?.library.apps ?? const <int, String>{};

    final vm = ref.read(libraryProvider.notifier);
    final drafts = {
      for (final id in apps.keys)
        if (vm.hasDraft(id)) id,
    };

    return PublisherPage(
      title: '发布工作台',
      children: [
        QueueList(
          headerBuilder: (batch, version) {
            final attention = batch?.attention == true;
            final primaryDraft = drafts.isNotEmpty && !attention;
            final task = batch == null
                ? null
                : GestureDetector(
                    key: ValueKey(('batch', batch.id)),
                    excludeFromSemantics: true,
                    behavior: HitTestBehavior.opaque,
                    onTap: () => context.push('/releases/batch/${batch.id}'),
                    child: DetailRow(
                      icon: Icon(
                        attention
                            ? FLucideIcons.circleAlert
                            : FLucideIcons.cloudUpload,
                        color: attention ? context.theme.colors.error : null,
                      ),
                      title: '${batch.name} · $version  #${batch.id}',
                      description:
                          '${batch.summary} · ${releaseDate(batch.created)}',
                      action: FButton(
                        mainAxisSize: .min,
                        variant: primaryDraft ? .outline : .primary,
                        suffix: const Icon(FLucideIcons.arrowRight),
                        onPress: () =>
                            context.push('/releases/batch/${batch.id}'),
                        child: Text(attention ? '查看待办批次' : '查看进度'),
                      ),
                    ),
                  );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                if (task != null || drafts.isNotEmpty)
                  TaskPanel(
                    key: const ValueKey('work'),
                    spacing: 0,
                    children: [
                      if (attention) ?task,
                      if (attention && drafts.isNotEmpty) const FDivider(),
                      for (final id in drafts.take(1))
                        DetailRow(
                          key: ValueKey(id),
                          icon: const Icon(FLucideIcons.filePenLine),
                          title: apps[id]!,
                          description: '草稿 · 核对包和发布方式',
                          action: FButton(
                            mainAxisSize: .min,
                            variant: primaryDraft ? .primary : .outline,
                            suffix: const Icon(FLucideIcons.arrowRight),
                            onPress: () => context.push('/publish/$id'),
                            child: const Text('继续草稿'),
                          ),
                        ),
                      if (!attention && drafts.isNotEmpty && task != null)
                        const FDivider(),
                      if (!attention) ?task,
                    ],
                  ),
                ImportPanel(
                  key: const ValueKey('import'),
                  home: true,
                  secondary: task != null || drafts.isNotEmpty,
                ),
                if (drafts.length > 1) ...[
                  const SectionHeading('其他草稿'),
                  for (final id in drafts.skip(1))
                    FItem(
                      key: ValueKey(id),
                      prefix: const Icon(FLucideIcons.filePenLine),
                      title: Text(apps[id]!, maxLines: 4),
                      subtitle: const Text('继续草稿'),
                      suffix: const Icon(FLucideIcons.chevronRight),
                      onPress: () => context.push('/publish/$id'),
                    ),
                ],
              ],
            );
          },
        ),
        if (drafts.length < apps.length) ...[
          const SizedBox(height: 24),
          const SectionHeading('准备发布'),
          for (final id in apps.keys.where((key) => !drafts.contains(key)))
            FItem(
              prefix: const Icon(FLucideIcons.package),
              title: Text(apps[id]!, maxLines: 4),
              subtitle: const Text('选择渠道与安装包'),
              suffix: const Icon(FLucideIcons.chevronRight),
              onPress: () => context.push('/publish/$id'),
            ),
        ],
        const SizedBox(height: 24),
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            mainAxisSize: .min,
            size: .sm,
            variant: .outline,
            prefix: const Icon(FLucideIcons.bookOpen),
            onPress: () => context.go('/guide'),
            child: const Text('查看准备指南'),
          ),
        ),
      ],
    );
  }
}
