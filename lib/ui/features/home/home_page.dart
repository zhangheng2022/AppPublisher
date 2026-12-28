import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../publisher_shell.dart';
import '../packages/import_panel.dart';
import '../packages/library_view_model.dart';
import '../releases/queue_list.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.theme;
    final apps =
        ref.watch(libraryProvider).value?.library.apps ?? const <int, String>{};

    final vm = ref.read(libraryProvider.notifier);
    final drafts = {
      for (final id in apps.keys)
        if (vm.hasDraft(id)) id,
    };
    final heading = theme.typography.display.lg.copyWith(
      fontWeight: FontWeight.w600,
    );
    return PublisherPage(
      title: '发布工作台',
      children: [
        const ImportPanel(home: true),
        if (drafts.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('继续发布', style: heading),
          for (final id in drafts)
            FItem(
              prefix: const Icon(FLucideIcons.package),
              title: Text(apps[id]!, maxLines: 4),
              subtitle: const Text('继续草稿'),
              suffix: const Icon(FLucideIcons.chevronRight),
              onPress: () => context.push('/publish/$id'),
            ),
        ],
        const QueueList(home: true),
        if (drafts.length < apps.length) ...[
          const SizedBox(height: 24),
          Text('准备发布', style: heading),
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
