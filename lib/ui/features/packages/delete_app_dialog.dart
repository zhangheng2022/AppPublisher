import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../app/local_repositories.dart';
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
    showNotice(context, '已删除应用及关联发布记录');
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
    final queue = ref.watch(queueProvider);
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
    return StreamBuilder<void>(
      stream: queue?.updates,
      builder: (context, _) {
        final batches = queue?.appHistory(id);
        final blocked = batches?.any((b) => !b.canDelete) ?? true;
        return dialogContent(
          children: [
            if (error != null) errorAlert(error!),
            Text(
              '${library.apps[id]} · #$id',
              style: context.theme.typography.display.lg,
            ),
            Text(
              [
                for (final i in library.identities(id))
                  '${i.platform} · ${i.identifier}',
                [
                  if (count != null) '$count 个渠道',
                  if (batches != null) '${batches.length} 个发布批次',
                  if (vm.hasDraft(id)) '有草稿',
                ].join(' · '),
                '${files.length} 份安装包 · 缓存 ${fileSize(size)}',
              ].join('\n'),
            ),
            const Text('应用和关联发布记录将从界面移除，无法恢复。删除会释放包标识、解除渠道绑定、永久删除草稿并清理安装包缓存。'),
            const Text('保留渠道账号和原始文件，不会下架商店应用。'),
            if (accounts == null || batches == null)
              errorAlert('暂时无法读取渠道配置或发布记录，请稍后重试。')
            else if (blocked)
              errorAlert('有未结束的发布、审核或上架任务，请先到发布记录处理。'),
          ],
          actions: [
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FButton(
              mainAxisSize: .min,
              variant: .destructive,
              onPress: accounts?.busy != false || blocked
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
      },
    );
  }
}
