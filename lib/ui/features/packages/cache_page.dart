import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../data/models/packages.dart';
import '../../publisher_shell.dart';

import '../../shared/sections.dart';
import 'library_view_model.dart';
import '../../shared/file_size.dart';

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
  late CleanupMode mode;
  late TextEditingController threshold;
  final selected = <String>{};
  Set<String>? review;
  Policy? proposed;

  @override
  void initState() {
    super.initState();
    final policy = ref.read(libraryProvider).value?.library.policy;
    mode = policy?.mode ?? CleanupMode.manual;
    threshold = TextEditingController(text: (policy?.limit ?? 3).toString());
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
      return const PublisherPage(
        title: '缓存管理',
        backTo: '/apps',
        maxWidth: 760,
        children: [Text('未找到应用')],
      );
    }
    final library = state.library;
    final vm = ref.read(libraryProvider.notifier);
    final protected = vm.protected;
    final items = library.forApp(id).where((p) => p.cached);
    final limit = int.tryParse(threshold.text.trim()) ?? 0;
    final valid = mode == CleanupMode.manual || limit > 0 && limit <= 36500;
    final theme = context.theme;
    final preview = library.packages.where(
      (p) =>
          review?.contains(p.hash) == true &&
          p.cached &&
          !protected.contains(p.hash),
    );
    final total = preview.fold(0, (sum, item) => sum + item.size);
    return PublisherPage(
      title: '缓存管理',
      backTo: '/apps',
      maxWidth: 760,
      children: [
        if (state.message case final String message)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(message),
          ),
        if (review != null) ...[
          TaskPanel(
            children: [
              Text(
                '清理预览 · ${preview.length} 份 · 预计释放 ${fileSize(total)}',
                style: theme.typography.display.lg,
              ),
              if (proposed case final Policy policy)
                Text(
                  policy.mode == CleanupMode.manual
                      ? '将关闭所有应用的自动清理。'
                      : '所有应用将按此规则清理。${_policyLabel(policy)}，启动或导入后自动执行。',
                ),
              const Text('只删除缓存副本，保留原文件和历史记录。跳过使用中或待确认的文件。'),
            ],
          ),
          for (final item in preview)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                '${library.apps[item.appId]} · ${item.filename}\n${item.info.identity.identifier} · ${item.info.version} · ${fileSize(item.size)}',
              ),
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FButton(
                mainAxisSize: .min,
                variant: preview.isEmpty ? .primary : .destructive,
                onPress: state.busy
                    ? null
                    : () {
                        final ok = proposed == null
                            ? vm.clean(review!)
                            : vm.save(proposed!, review!);
                        if (ok) {
                          setState(() {
                            review = null;
                            selected.clear();
                          });
                        }
                      },
                child: Text(
                  proposed == null
                      ? '确认清理'
                      : preview.isEmpty
                      ? '确认保存'
                      : '保存并清理',
                ),
              ),
              FButton(
                variant: .outline,
                mainAxisSize: .min,
                onPress: () => setState(() => review = null),
                child: const Text('取消'),
              ),
            ],
          ),
        ] else ...[
          TaskPanel(
            children: [
              const SectionHeading('所有应用的清理规则'),
              Text('当前规则 · ${_policyLabel(library.policy)}'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in CleanupMode.values)
                    FButton(
                      mainAxisSize: .min,
                      variant: option == mode ? .secondary : .outline,
                      selected: option == mode,
                      prefix: option == mode
                          ? const Icon(FLucideIcons.check)
                          : null,
                      onPress: () => setState(() => mode = option),
                      child: Text(option.label),
                    ),
                ],
              ),
              if (mode != CleanupMode.manual) ...[
                const SizedBox(height: 12),
                Text(
                  mode == CleanupMode.versions
                      ? '各平台、包标识分别计算。同版本的渠道包一起保留。'
                      : '清理超过指定天数未使用的副本。',
                ),
                FTextField(
                  control: .managed(
                    controller: threshold,
                    onChange: (_) => setState(() {}),
                  ),
                  label: Text(mode == CleanupMode.versions ? '保留版本数' : '未使用天数'),
                  hint: '1–36500',
                ),
                if (!valid)
                  Text(
                    '请输入 1 至 36500 的整数',
                    style: TextStyle(color: theme.colors.error),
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
                            mode: mode,
                            limit: mode == CleanupMode.manual
                                ? library.policy.limit
                                : limit,
                          );
                          setState(() {
                            proposed = policy;
                            review = vm
                                .preview(policy)
                                .map((item) => item.hash)
                                .toSet();
                          });
                        },
                  child: const Text('预览规则变更'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            '手动清理 · ${library.apps[id]}',
            style: theme.typography.display.lg,
          ),
          if (items.isEmpty) const Text('此应用暂无缓存。'),
          for (final item in items)
            FItem(
              selected: selected.contains(item.hash),
              prefix: Icon(
                selected.contains(item.hash)
                    ? FLucideIcons.squareCheck
                    : FLucideIcons.square,
              ),
              title: Text(item.filename, maxLines: 8),
              subtitle: Text(
                '${item.info.identity.identifier} · ${item.info.version} · ${fileSize(item.size)}${protected.contains(item.hash) ? " · 使用中，无法清理" : ""}',
                maxLines: 6,
              ),
              onPress: protected.contains(item.hash)
                  ? null
                  : () => setState(() {
                      if (!selected.add(item.hash)) selected.remove(item.hash);
                    }),
            ),
          const SizedBox(height: 12),
          if (items.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: FButton(
                mainAxisSize: .min,
                onPress: state.busy || selected.isEmpty
                    ? null
                    : () => setState(() {
                        proposed = null;
                        review = Set.of(selected);
                      }),
                child: Text('预览清理（${selected.length}）'),
              ),
            ),
        ],
      ],
    );
  }
}
