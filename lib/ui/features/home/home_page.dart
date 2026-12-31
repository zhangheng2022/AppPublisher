import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../publisher_shell.dart';
import '../../shared/action_row.dart';
import '../../shared/sections.dart';
import '../packages/import_panel.dart';
import '../packages/library_view_model.dart';
import '../accounts/accounts_view_model.dart';
import '../../../app/local_repositories.dart';
import '../releases/batch_badge.dart';
import '../releases/release_date.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(libraryProvider);
    final library = async.value?.library;
    final accounts = ref.watch(accountsProvider).value?.data;
    final queue = ref.watch(queueProvider);
    final vm = ref.read(libraryProvider.notifier);
    final pending =
        library?.packages.where((p) => p.appId == null).toList() ?? [];
    return StreamBuilder<void>(
      stream: queue?.updates,
      builder: (context, _) {
        final active = queue?.activeByApp();
        final drafts = library == null || library.apps.isEmpty
            ? const <int>{}
            : vm.draftIds;
        return PublisherPage(
          title: '应用管理',
          actions: library == null
              ? null
              : FButton(
                  mainAxisSize: .min,
                  variant: library.apps.isEmpty ? .primary : .outline,
                  prefix: const Icon(FLucideIcons.plus),
                  onPress: () => context.push('/apps/new'),
                  child: const Text('创建应用'),
                ),
          children: [
            if (library == null)
              const LocalDataStatus('正在打开应用…')
            else ...[
              if (queue?.error case final String error)
                retryItem(error, queue!.restart),
              if (library.apps.isEmpty && pending.isEmpty)
                const TaskPanel(
                  children: [
                    DetailRow(
                      icon: Icon(FLucideIcons.layoutGrid),
                      title: '创建第一个应用',
                      description: '填写应用名称和包标识，选择渠道账号后再导入 APK 或 IPA。',
                    ),
                  ],
                ),
              if (pending.isNotEmpty) ...[
                SectionHeading('待确认归属 · ${pending.length}'),
                const SizedBox(height: 12),
                ItemCard(
                  children: [
                    for (final item in pending)
                      PackageRow(item, key: ValueKey(item.hash)),
                  ],
                ),
                const SizedBox(height: 24),
              ],
              for (final entry in library.apps.entries)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final id = entry.key;
                    final platforms = <String, List<String>>{};
                    for (final identity in library.identities(id)) {
                      (platforms[identity.identifier] ??= []).add(
                        identity.platform,
                      );
                    }
                    final links =
                        accounts?.links
                            .where((link) => link.target.appId == id)
                            .toList() ??
                        [];
                    final batch = active?[id];
                    final draft = drafts.contains(id);
                    final icon = library
                        .forApp(id)
                        .map((p) => p.info.icon)
                        .nonNulls
                        .firstOrNull;
                    final label = draft
                        ? '继续草稿'
                        : links.isEmpty
                        ? '配置渠道'
                        : links.any(
                            (l) =>
                                !l.matched ||
                                accounts?.find(l.accountId)?.usable != true,
                          )
                        ? '重新核验'
                        : '发布新版本';
                    const fallback = Icon(FLucideIcons.package);
                    void details() => context.push('/apps/$id');
                    void publish() => context.push('/publish/$id');
                    final actions = ActionRow(
                      size: .md,
                      key: ValueKey(id),
                      label: '更多应用操作 · ${entry.value}',
                      alignment: .end,
                      more: [
                        if (batch != null)
                          if (draft)
                            ('应用详情', FLucideIcons.appWindow, details)
                          else
                            (label, FLucideIcons.arrowRight, publish),
                      ],
                      children: [
                        if (batch == null || !draft)
                          FButton(
                            mainAxisSize: .min,
                            variant: .outline,
                            onPress: details,
                            child: const Text('应用详情'),
                          ),
                        if (batch != null)
                          FButton(
                            mainAxisSize: .min,
                            variant: batch.attention || !draft
                                ? .primary
                                : .outline,
                            onPress: () =>
                                context.push('/releases/batch/${batch.id}'),
                            child: Text(batch.attention ? '查看待办' : '查看进度'),
                          ),
                        if (batch == null || draft)
                          FButton(
                            mainAxisSize: .min,
                            variant: batch == null || !batch.attention
                                ? .primary
                                : .outline,
                            onPress: publish,
                            child: Text(label),
                          ),
                      ],
                    );
                    final wide =
                        constraints.maxWidth - 32 >=
                        MediaQuery.textScalerOf(context)
                            .scale(batch == null ? 600 : 700);
                    final channels = '已配置 ${links.length} 个渠道';
                    final info = DetailRow(
                      icon: icon == null
                          ? fallback
                          : Image.memory(
                              icon,
                              width: 32,
                              height: 32,
                              errorBuilder: (_, _, _) => fallback,
                            ),
                      title: entry.value,
                      badge: batch == null ? null : BatchBadge(batch.group),
                      description: [
                        for (final item in platforms.entries)
                          '${item.value.join(" / ")} · ${item.key}',
                        if (!wide) channels,
                        if (batch != null)
                          '${batch.summary} · #${batch.id} · ${releaseDate(batch.created)}',
                      ].join('\n'),
                    );
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: FCard(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 16,
                          ),
                          child: wide
                              ? Row(
                                  spacing: 24,
                                  children: [
                                    Expanded(child: info),
                                    Text(
                                      channels,
                                      style: context.theme.typography.body.sm,
                                    ),
                                    actions,
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: 8,
                                  children: [info, actions],
                                ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}
