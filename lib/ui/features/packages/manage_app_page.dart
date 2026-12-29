import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/services/packages/package_reader.dart';
import '../../publisher_shell.dart';
import '../../shared/file_size.dart';
import '../../shared/sections.dart';
import '../accounts/accounts_view_model.dart';
import 'library_view_model.dart';

class ManageAppPage extends ConsumerStatefulWidget {
  const ManageAppPage(this.id, {required this.merging, super.key});
  final int id;
  final bool merging;

  @override
  ConsumerState<ManageAppPage> createState() => _ManageAppPageState();
}

class _ManageAppPageState extends ConsumerState<ManageAppPage> {
  int? selected;
  String? error;

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final merging = widget.merging;
    final library = ref.watch(libraryProvider).value?.library;
    final accounts = ref.watch(accountsProvider).value;
    if (library == null || !library.apps.containsKey(id)) {
      return const PublisherPage(
        title: '应用详情',
        backTo: '/',
        children: [Text('未找到应用')],
      );
    }
    final vm = ref.read(libraryProvider.notifier);
    String label(int app) => '${library.apps[app]} · #$app';
    String details(int app) {
      final files = library.forApp(app);
      final size = files
          .where((p) => p.cached)
          .fold<int>(0, (n, p) => n + p.size);
      final count = accounts?.data.links
          .where((l) => l.target.appId == app)
          .length;
      return [
        for (final i in library.identities(app))
          '${i.platform} · ${i.identifier}',
        [
          if (count != null) '$count 个渠道',
          '${files.length} 份安装包',
          '缓存 ${fileSize(size)}',
          if (vm.hasDraft(app)) '有草稿',
        ].join(' · '),
      ].join('\n');
    }

    final similar = library
        .similarApps(library.apps[id]!, library.identities(id))
        .toSet();
    final others = [
      ...similar,
      ...library.apps.keys.where((key) => !similar.contains(key)),
    ]..remove(id);
    final source = merging ? selected : id;
    final ready = source != null && library.apps.containsKey(source);
    return PublisherPage(
      title: merging ? '合并应用' : '删除应用',
      backTo: '/apps/$id',
      maxWidth: 760,
      children: [
        SectionHeading(merging ? '保留此应用' : '将从本机删除'),
        const SizedBox(height: 10),
        TaskPanel(
          children: [
            Text(label(id), style: context.theme.typography.display.lg),
            Text(details(id)),
          ],
        ),
        const SizedBox(height: 20),
        if (merging) ...[
          if (others.isEmpty)
            const Text('暂无其他可合并的应用。可在「编辑应用」中补充另一个平台。')
          else ...[
            const SectionHeading('选择要并入的应用'),
            const SizedBox(height: 8),
            for (final other in others)
              FItem(
                selected: other == selected,
                prefix: Icon(
                  other == selected
                      ? FLucideIcons.circleCheck
                      : FLucideIcons.circle,
                ),
                title: Text(label(other), maxLines: 5),
                subtitle: Text(details(other), maxLines: 12),
                onPress: () => setState(() {
                  selected = other;
                  error = null;
                }),
              ),
          ],
        ] else ...[
          const Text('将删除此应用的包标识、渠道绑定、草稿和安装包缓存。保留渠道账号、原始文件及历史发布记录。不会下架商店应用。'),
        ],
        const SizedBox(height: 14),
        if (merging && ready)
          Text(
            '将「${label(source)}」并入「${label(id)}」，保留安装包、渠道配置、草稿和发布记录。下次发布时会重新核验渠道。',
          ),
        if (ready) const Text('此操作无法撤销。有未结束的发布、审核或上架任务时无法操作。'),
        if (error != null)
          Text(error!, style: TextStyle(color: context.theme.colors.error)),
        if (accounts == null) const Text('暂时无法读取渠道配置，请稍后重试。'),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: () =>
                  context.canPop() ? context.pop() : context.go('/apps/$id'),
              child: const Text('取消'),
            ),
            if (!merging || others.isNotEmpty)
              FButton(
                mainAxisSize: .min,
                variant: merging ? .primary : .destructive,
                onPress: !ready || accounts?.busy != false
                    ? null
                    : () {
                        try {
                          vm.retireApp(
                            source,
                            destination: merging ? id : null,
                          );
                          context.go(merging ? '/apps/$id' : '/');
                        } catch (e) {
                          setState(
                            () => error = e is ImportFailure
                                ? e.message
                                : '操作未完成，请检查本地库后重试',
                          );
                        }
                      },
                child: Text(merging ? '确认合并' : '确认删除'),
              ),
          ],
        ),
      ],
    );
  }
}
