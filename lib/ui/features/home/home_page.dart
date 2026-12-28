import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../publisher_shell.dart';
import '../packages/import_panel.dart';
import '../packages/library_view_model.dart';
import '../releases/demo_releases.dart';
import '../releases/releases_page.dart';
import '../releases/queue_pages.dart';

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
    final real = {
      for (final id in apps.keys)
        if (vm.hasDraft(id, live: true)) id,
    };
    final heading = theme.typography.display.lg.copyWith(
      fontWeight: FontWeight.w600,
    );
    return PublisherPage(
      title: '发布工作台',
      children: [
        const ImportPanel(home: true),
        if (drafts.isNotEmpty || real.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('继续发布', style: heading),
          for (final id in {...drafts, ...real})
            for (final live in [false, true])
              if ((live ? real : drafts).contains(id))
                FItem(
                  prefix: Icon(
                    live ? FLucideIcons.cloud : FLucideIcons.package,
                  ),
                  title: Text(apps[id]!, maxLines: 4),
                  subtitle: Text(live ? '继续真实草稿' : '继续模拟草稿'),
                  suffix: const Icon(FLucideIcons.chevronRight),
                  onPress: () =>
                      context.push('/publish/$id', extra: live ? 'live' : null),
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
              subtitle: Text(real.contains(id) ? '新建模拟草稿' : '选择渠道与安装包'),
              suffix: const Icon(FLucideIcons.chevronRight),
              onPress: () => context.push('/publish/$id'),
            ),
        ],
        const SizedBox(height: 24),
        const ReleaseExamples(home: true),
      ],
    );
  }
}

class SamplesPage extends StatelessWidget {
  const SamplesPage({super.key});

  @override
  Widget build(BuildContext context) => PublisherPage(
    title: '选择示例包',
    example: true,
    backTo: '/',
    backLabel: '返回工作台',
    children: [
      for (final task in DemoRelease.values)
        for (final file in task.channels.map((c) => c.file).toSet())
          FItem(
            prefix: const Icon(FLucideIcons.package),
            title: Text(file),
            subtitle: Text(task.app),
            suffix: const Icon(FLucideIcons.chevronRight),
            onPress: () => context.push('/releases/${task.name}'),
          ),
    ],
  );
}
