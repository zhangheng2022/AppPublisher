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
  const ManageAppPage(this.id, {super.key});
  final int id;

  @override
  ConsumerState<ManageAppPage> createState() => _ManageAppPageState();
}

class _ManageAppPageState extends ConsumerState<ManageAppPage> {
  String? error;

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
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
    final files = library.forApp(id);
    final size = files
        .where((p) => p.cached)
        .fold<int>(0, (n, p) => n + p.size);
    final count = accounts?.data.links
        .where((l) => l.target.appId == id)
        .length;
    final summary = [
      if (count != null) '$count 个渠道',
      '${files.length} 份安装包',
      '缓存 ${fileSize(size)}',
      if (vm.hasDraft(id)) '有草稿',
    ].join(' · ');
    return PublisherPage(
      title: '删除应用',
      backTo: '/apps/$id',
      maxWidth: 760,
      children: [
        const SectionHeading('将从本机删除'),
        const SizedBox(height: 10),
        TaskPanel(
          children: [
            Text(
              '${library.apps[id]} · #$id',
              style: context.theme.typography.display.lg,
            ),
            Text(
              [
                for (final i in library.identities(id))
                  '${i.platform} · ${i.identifier}',
                summary,
              ].join('\n'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text('将删除此应用的包标识、渠道绑定、草稿和安装包缓存。保留渠道账号、原始文件及历史发布记录。不会下架商店应用。'),
        const SizedBox(height: 14),
        const Text('此操作无法撤销。有未结束的发布、审核或上架任务时无法操作。'),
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
            FButton(
              mainAxisSize: .min,
              variant: .destructive,
              onPress: accounts?.busy != false
                  ? null
                  : () {
                      try {
                        vm.retireApp(id);
                        context.go('/');
                      } catch (e) {
                        setState(
                          () => error = e is ImportFailure
                              ? e.message
                              : '操作未完成，请检查本地库后重试',
                        );
                      }
                    },
              child: const Text('确认删除'),
            ),
          ],
        ),
      ],
    );
  }
}
