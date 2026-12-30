import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../data/models/packages.dart';
import '../../publisher_shell.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import 'library_view_model.dart';

String _policyLabel(Policy policy) => switch (policy.mode) {
  CleanupMode.manual => '仅手动清理',
  CleanupMode.versions => '每个包标识保留最近 ${policy.limit} 个版本',
  CleanupMode.days => '清理超过 ${policy.limit} 天未使用的副本',
};

class CachePage extends ConsumerStatefulWidget {
  const CachePage(this.appId, {super.key});
  final int appId;
  @override
  ConsumerState<CachePage> createState() => _CachePageState();
}

class _CachePageState extends ConsumerState<CachePage> {
  CleanupMode? mode;
  final threshold = TextEditingController();
  final selected = <String>{};

  @override
  void initState() {
    super.initState();
    ref.listenManual(libraryProvider, (_, next) {
      final policy = next.value?.library.policy;
      if (policy == null || mode != null) return;
      mode = policy.mode;
      threshold.text = policy.limit.toString();
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    threshold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryProvider).value;
    final id = widget.appId;
    if (state == null || !state.library.apps.containsKey(id)) {
      return PublisherPage(
        title: '缓存管理',
        backTo: '/apps',
        maxWidth: 760,
        children: [
          if (state == null)
            const LocalDataStatus('正在打开应用…')
          else
            const Text('未找到应用'),
        ],
      );
    }
    final library = state.library;
    final rule = mode ?? library.policy.mode;
    final vm = ref.read(libraryProvider.notifier);
    final protected = vm.protected;
    final items = library.forApp(id).where((p) => p.cached);
    final limit = int.tryParse(threshold.text.trim()) ?? 0;
    final valid = rule == CleanupMode.manual || limit > 0 && limit <= 36500;
    Future<void> preview(Policy? policy) async {
      final hashes = policy == null
          ? selected
          : vm.preview(policy).map((item) => item.hash).toSet();
      final inUse = vm.protected;
      final files = library.packages
          .where(
            (item) =>
                hashes.contains(item.hash) &&
                item.cached &&
                !inUse.contains(item.hash),
          )
          .toList();
      final approved = files.map((item) => item.hash).toSet();
      if (policy == null && files.isEmpty) {
        showNotice(context, '所选副本已清理或正在使用', warning: true);
        return;
      }
      final total = files.fold(0, (sum, item) => sum + item.size);
      final confirmed = await confirmAction(
        context,
        policy == null ? '清理缓存' : '变更清理规则',
        [
          if (policy != null)
            policy.mode == CleanupMode.manual
                ? '将关闭所有应用的自动清理。'
                : '所有应用将按此规则清理。${_policyLabel(policy)}，启动或导入后自动执行。',
          '清理预览 · ${files.length} 份 · 预计释放 ${fileSize(total)}',
          '只删除缓存副本，保留原文件和历史记录。跳过使用中或待确认的文件。',
          for (final item in files)
            '${library.apps[item.appId]} · ${item.filename}\n${item.info.identity.identifier} · ${item.info.version} · ${fileSize(item.size)}',
        ].join('\n\n'),
        action: policy == null
            ? '确认清理'
            : files.isEmpty
            ? '确认保存'
            : '保存并清理',
        destructive: files.isNotEmpty,
      );
      if (!confirmed || !context.mounted) return;
      final freed = vm.clean(approved, policy: policy);
      if (freed == null) return;
      setState(selected.clear);
      final current = ref.read(libraryProvider).requireValue.library;
      final skipped = current.packages
          .where((item) => item.cached && approved.contains(item.hash))
          .length;
      showNotice(
        context,
        [
          if (policy != null) '清理规则已保存',
          if (approved.isNotEmpty) '已释放 ${fileSize(freed)}',
          if (skipped > 0) '跳过 $skipped 份副本',
        ].join('，'),
        warning: skipped > 0,
      );
    }

    return PublisherPage(
      title: '缓存管理',
      backTo: '/apps',
      maxWidth: 760,
      children: [
        if (state.message case final String message)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: FAlert(title: Text(message)),
          ),
        TaskPanel(
          children: [
            const SectionHeading('所有应用的清理规则'),
            Text('当前规则 · ${_policyLabel(library.policy)}'),
            RadioOptions<CleanupMode>(
              value: rule,
              options: {
                for (final option in CleanupMode.values) option: option.label,
              },
              onChange: state.busy
                  ? null
                  : (option) => setState(() => mode = option),
            ),
            if (rule != CleanupMode.manual) ...[
              Text(
                rule == CleanupMode.versions
                    ? '各平台、包标识分别计算。同版本的渠道包一起保留。'
                    : '清理超过指定天数未使用的副本。',
              ),
              FTextField(
                control: .managed(
                  controller: threshold,
                  onChange: (_) => setState(() {}),
                ),
                enabled: !state.busy,
                label: Text(rule == CleanupMode.versions ? '保留版本数' : '未使用天数'),
                hint: '1–36500',
                error: valid ? null : const Text('请输入 1 至 36500 的整数'),
              ),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: FButton(
                mainAxisSize: .min,
                variant: .outline,
                onPress: state.busy || !valid
                    ? null
                    : () {
                        final policy = (
                          mode: rule,
                          limit: rule == CleanupMode.manual
                              ? library.policy.limit
                              : limit,
                        );
                        preview(policy);
                      },
                child: const Text('预览规则变更'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        TaskPanel(
          children: [
            SectionHeading(
              '手动清理 · ${library.apps[id]}',
              action: items.isEmpty
                  ? null
                  : FButton(
                      mainAxisSize: .min,
                      onPress: state.busy || selected.isEmpty
                          ? null
                          : () => preview(null),
                      child: Text('预览清理（${selected.length}）'),
                    ),
            ),
            if (items.isEmpty) const Text('此应用暂无缓存。'),
            for (final item in items)
              FCheckbox(
                key: ValueKey(item.hash),
                enabled: !state.busy && !protected.contains(item.hash),
                value: selected.contains(item.hash),
                label: Text(item.filename),
                description: Text(
                  '${item.info.identity.identifier} · ${item.info.version} · ${fileSize(item.size)}${protected.contains(item.hash) ? " · 使用中，无法清理" : ""}',
                  maxLines: 6,
                ),
                onChange: (checked) => setState(() {
                  if (checked) {
                    selected.add(item.hash);
                  } else {
                    selected.remove(item.hash);
                  }
                }),
              ),
          ],
        ),
      ],
    );
  }
}
