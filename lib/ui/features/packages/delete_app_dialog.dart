import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/services/packages/package_reader.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../accounts/accounts_view_model.dart';
import 'library_view_model.dart';

Future<void> showDeleteApp(BuildContext context, int id) async {
  final deleted = await showPublisherDialog<bool>(
    context,
    '删除应用',
    (_) => _DeleteApp(id),
  );
  if (deleted == true && context.mounted) {
    showNotice(context, '应用已从本机删除');
    context.go('/');
  }
}

class _DeleteApp extends ConsumerStatefulWidget {
  const _DeleteApp(this.id);
  final int id;

  @override
  ConsumerState<_DeleteApp> createState() => _DeleteAppState();
}

class _DeleteAppState extends ConsumerState<_DeleteApp> {
  String? error;

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final library = ref.watch(libraryProvider).value?.library;
    final accounts = ref.watch(accountsProvider).value;
    if (library == null || !library.apps.containsKey(id)) {
      return const Text('未找到应用');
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
    return dialogContent(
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
        const Text('将删除此应用的包标识、渠道绑定、草稿和安装包缓存。保留渠道账号、原始文件及历史发布记录。不会下架商店应用。'),
        const Text('此操作无法撤销。有未结束的发布、审核或上架任务时无法操作。'),
        if (accounts == null) const Text('暂时无法读取渠道配置，请稍后重试。'),
      ],
      actions: [
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error!,
              style: TextStyle(color: context.theme.colors.error),
            ),
          ),
        FButton(
          mainAxisSize: .min,
          variant: .outline,
          onPress: () => Navigator.pop(context),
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
                    Navigator.pop(context, true);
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
    );
  }
}
