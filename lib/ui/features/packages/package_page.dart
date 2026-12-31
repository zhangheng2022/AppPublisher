import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
import '../../publisher_shell.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../../shared/confirm_removal.dart';
import '../../shared/sections.dart';
import '../accounts/accounts_view_model.dart';
import 'library_view_model.dart';
import 'signature_status.dart';

class PackagePage extends ConsumerStatefulWidget {
  const PackagePage(this.hash, {super.key});
  final String hash;
  @override
  ConsumerState<PackagePage> createState() => _PackagePageState();
}

class _PackagePageState extends ConsumerState<PackagePage> {
  final name = TextEditingController();
  void Function()? release;
  int? selected;

  @override
  void initState() {
    super.initState();
    ref.listenManual(libraryProvider, (_, next) {
      if (release != null) return;
      final item = next.value?.library.find(widget.hash);
      if (item == null) return;
      final vm = ref.read(libraryProvider.notifier);
      release = vm.retain(item.hash);
      name.text = item.info.label ?? '';
      selected = vm.suggested(item.hash);
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    release?.call();
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryProvider).value;
    final item = state?.library.find(widget.hash);
    if (state == null || item == null) {
      return PublisherPage(
        title: '安装包详情',
        backTo: '/apps',
        children: [
          if (state == null)
            const LocalDataStatus('正在读取安装包…')
          else
            const Text('未找到安装包'),
        ],
      );
    }
    final info = item.info;
    final vm = ref.read(libraryProvider.notifier);
    final owner = vm.owner(info.identity);
    final theme = context.theme;
    final status = info.signature.status;
    final appId = item.appId;
    final data = {
      '文件名': item.filename,
      '所属应用': ?state.library.apps[appId],
      '应用标识': '${info.identity.platform}  ·  ${info.identity.identifier}',
      '版本':
          '${info.version}  ·  ${info.identity.platform == 'Android' ? '版本码' : '构建号'} ${info.build}',
      'ARM 架构': ?info.apkKind?.armAbis,
      '副本':
          '${fileSize(item.size)}  ·  ${item.cached ? '已缓存' : '副本已清理，可重新导入原文件'}',
    };
    return PublisherPage(
      title: '安装包详情',
      maxWidth: 820,
      backTo: '/apps',
      children: [
        TaskPanel(
          children: [
            DetailRow(
              icon: Icon(
                signatureIcon(status),
                color: status.blocked ? theme.colors.error : null,
              ),
              title: status.label,
              description: status == Signature.detected
                  ? '请核对文件来源。发布前需确认签名未验证的风险。'
                  : status.blocked
                  ? '请重新导入有效的签名包。'
                  : '已完成本地签名核验。',
            ),
            FDivider(
              style: .delta(
                padding: .value(const EdgeInsets.symmetric(vertical: 6)),
              ),
            ),
            for (final entry in data.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 82,
                      child: Text(
                        entry.key,
                        style: theme.typography.body.sm.copyWith(
                          color: theme.colors.mutedForeground,
                        ),
                      ),
                    ),
                    Expanded(child: Text(entry.value)),
                  ],
                ),
              ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FButton(
                  size: .sm,
                  variant: .outline,
                  mainAxisSize: .min,
                  onPress: () => showDetails(context, 'SHA-256 与签名身份', [
                    item.hash,
                    if (info.signature.signer case final String signer) signer,
                  ]),
                  child: const Text('SHA-256 与签名身份'),
                ),
                ConfirmRemoval(
                  '删除安装包',
                  '删除「${item.filename}」的本地记录和缓存副本？保留原始文件、应用、渠道和发布历史。',
                  state.busy
                      ? null
                      : () {
                          release?.call();
                          if (vm.deletePackage(item.hash)) {
                            release = null;
                            showNotice(context, '已删除安装包记录，原始文件已保留');
                            if (context.canPop()) {
                              context.pop();
                            } else {
                              context.go(appId == null ? '/' : '/apps/$appId');
                            }
                          } else {
                            release = vm.retain(item.hash);
                          }
                        },
                ),
              ],
            ),
          ],
        ),
        if (state.message case final String message)
          FAlert(title: Text(message)),
        const SizedBox(height: 16),
        if (appId != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: () => context.go('/apps/$appId'),
              child: const Text('查看应用'),
            ),
          ),
        ] else if (!status.blocked && item.cached) ...[
          const SectionHeading('确认应用归属'),
          const SizedBox(height: 8),
          Text(item.conflict ?? '确认后，同平台、同包标识且签名一致的待确认包也会归入这个应用。'),
          if (owner != null) ...[
            const SizedBox(height: 12),
            Text('已绑定应用 · ${state.library.apps[owner]} · #$owner'),
          ] else if (state.library.apps.isNotEmpty) ...[
            for (final entry in state.library.apps.entries) ...[
              const SizedBox(height: 12),
              FRadio(
                key: ValueKey(entry.key),
                value: selected == entry.key,
                enabled: !state.busy,
                label: Text(entry.value),
                description: Text(
                  [
                    '#${entry.key}',
                    for (final id in state.library.identities(entry.key))
                      '${id.platform} · ${id.identifier}',
                  ].join(' · '),
                ),
                onChange: (value) {
                  if (value) setState(() => selected = entry.key);
                },
              ),
            ],
            const SizedBox(height: 12),
            FRadio(
              value: selected == null,
              enabled: !state.busy,
              label: const Text('新建应用'),
              onChange: (value) {
                if (value) setState(() => selected = null);
              },
            ),
          ],
          if (selected == null && owner == null) ...[
            const SizedBox(height: 12),
            FTextField(
              control: .managed(controller: name),
              label: const Text('应用名称'),
              hint: '仅在本机显示',
              maxLength: 80,
            ),
            ValueListenableBuilder(
              valueListenable: name,
              builder: (context, value, _) {
                final matches = state.library.similarApps(value.text, [
                  info.identity,
                ]);
                if (matches.isEmpty) return const SizedBox.shrink();
                return Text(
                  '已有同名应用或相同包标识（${matches.map((id) => state.library.apps[id]).join("、")}），可在上方选择已有应用。',
                );
              },
            ),
          ],
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              mainAxisSize: .min,
              onPress: state.busy
                  ? null
                  : () async {
                      final saved = vm.confirm(
                        item.hash,
                        appId: owner ?? selected,
                        name: name.text,
                      );
                      if (!saved) return;
                      final hasPending = await ref
                          .read(accountsProvider.future)
                          .then<bool>(
                            (s) => s.data.waiting.any(
                              (p) => p.identity == info.identity,
                            ),
                            onError: (Object _) => false,
                          );
                      if (!context.mounted) return;
                      if (ModalRoute.of(context)?.isCurrent != true) return;
                      if (!hasPending) {
                        showNotice(context, '已确认安装包归属');
                        return;
                      }
                      final open = await confirmAction(
                        context,
                        '已确认安装包归属',
                        '备份中有此应用的待恢复绑定，请核对后恢复。',
                        action: '查看待恢复绑定',
                        cancel: '稍后处理',
                        destructive: false,
                      );
                      if (!open || !context.mounted) return;
                      final id = ref
                          .read(libraryProvider)
                          .value
                          ?.library
                          .find(item.hash)
                          ?.appId;
                      if (id != null) {
                        context.pushReplacement('/apps/$id/channels');
                      }
                    },
              child: const Text('确认归属'),
            ),
          ),
        ],
      ],
    );
  }
}
