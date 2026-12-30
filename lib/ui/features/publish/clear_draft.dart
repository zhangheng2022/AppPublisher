import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/feedback.dart';
import '../../shared/confirm_removal.dart';
import 'publish_view_model.dart';

class ClearDraft extends ConsumerWidget {
  const ClearDraft(this.appId, {this.leave = false, super.key});
  final int appId;
  final bool leave;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.watch(publishProvider(appId));
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        if (vm.draft.rows.isEmpty && vm.draft.notes.isEmpty && !vm.unsaved) {
          return const SizedBox.shrink();
        }
        if (vm.unsaved && vm.error != null) return errorAlert(vm.error!);
        return ConfirmRemoval(
          '删除草稿',
          '删除本次渠道选择、选包和更新说明？保留渠道配置、安装包和已提交的任务。',
          vm.busy || vm.unsaved
              ? null
              : () {
                  vm.clear();
                  if (vm.unsaved) return;
                  showNotice(context, '草稿已删除');
                  if (leave) context.go('/');
                },
        );
      },
    );
  }
}
