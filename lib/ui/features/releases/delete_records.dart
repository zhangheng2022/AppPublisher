import 'package:flutter/widgets.dart';

import '../../../data/models/publishing.dart';
import '../../../data/models/release_tasks.dart';
import '../../../data/repositories/releases/release_queue.dart';
import '../../shared/feedback.dart';
import 'release_date.dart';

Future<bool> deleteRecords(
  BuildContext context,
  ReleaseQueue queue,
  List<BatchSummary> batches,
) async {
  final details = [
    '将移除以下 ${batches.length} 个批次的全部渠道记录，无法在界面恢复。应用、草稿、安装包和商店状态不受影响。',
    for (final b in batches)
      '#${b.id} · ${b.name}\n${releaseDate(b.created)} · ${b.channels}',
  ];
  if (!await confirmAction(
        context,
        '删除发布记录',
        details.join('\n\n'),
        action: '确认删除',
      ) ||
      !context.mounted) {
    return false;
  }
  try {
    queue.deleteBatches({for (final b in batches) b.id});
  } catch (e) {
    showNotice(
      context,
      e is DraftError ? e.message : '删除失败，请检查本地库后重试',
      warning: true,
    );
    return false;
  }
  showNotice(context, '已删除 ${batches.length} 个发布批次');
  return true;
}
