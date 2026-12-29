import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
import '../../publisher_shell.dart';
import '../../shared/file_size.dart';
import '../../shared/sections.dart';
import '../accounts/accounts_view_model.dart';
import '../releases/queue_list.dart';
import 'import_panel.dart';
import 'library_view_model.dart';

class AppsPage extends ConsumerWidget {
  const AppsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider).value?.library;
    return PublisherPage(
      title: '应用列表',
      children: [
        const ImportPanel(),
        const SizedBox(height: 24),
        if (library != null) ...[
          SectionHeading('本地应用 · ${library.apps.length}'),
          const SizedBox(height: 8),
          if (library.apps.isEmpty) const Text('导入安装包后，在这里管理各个版本。'),
          for (final entry in library.apps.entries)
            Builder(
              builder: (context) {
                final files = library.forApp(entry.key);
                final identities = files.map((p) => p.info.identity).toSet();
                final icon = files.map((p) => p.info.icon).nonNulls.firstOrNull;
                const fallback = Icon(FLucideIcons.package);
                return FItem(
                  prefix: icon == null
                      ? fallback
                      : Image.memory(
                          icon,
                          width: 32,
                          height: 32,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                  title: Text(
                    entry.value,
                    maxLines: 4,
                    style: context.theme.typography.body.md.copyWith(
                      fontWeight: .w600,
                    ),
                  ),
                  subtitle: Text(
                    '${identities.map((id) => id.platform).toSet().join(' / ')} · ${files.length} 个安装包\n${identities.map((id) => id.identifier).join(' · ')}',
                    maxLines: 6,
                  ),
                  suffix: const Icon(FLucideIcons.chevronRight),
                  onPress: () => context.push('/apps/${entry.key}'),
                );
              },
            ),
        ],
      ],
    );
  }
}

class AppPage extends ConsumerWidget {
  const AppPage(this.id, {super.key});
  final int id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picking = GoRouterState.of(context).extra == id;
    final library = ref.watch(libraryProvider).value?.library;
    final accounts = ref.watch(accountsProvider).value?.data;
    final items = library?.forApp(id) ?? const <LocalPackage>[];
    final groups = <Identity, List<LocalPackage>>{};
    for (final item in items) {
      (groups[item.info.identity] ??= []).add(item);
    }
    final size = items
        .where((item) => item.cached)
        .fold(0, (sum, item) => sum + item.size);
    final theme = context.theme;
    final name = library?.apps[id];
    final packages = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (items.isNotEmpty) ...[
          const SizedBox(height: 10),
          SectionHeading(
            picking ? '选择已有安装包' : '安装包 · ${items.length} 份',
            action: picking
                ? null
                : FButton(
                    mainAxisSize: .min,
                    variant: .ghost,
                    size: .sm,
                    prefix: items.length < 2
                        ? null
                        : Text(
                            '缓存 ${fileSize(size)}  ',
                            style: theme.typography.body.sm.copyWith(
                              color: theme.colors.mutedForeground,
                            ),
                          ),
                    onPress: () => context.push('/apps/$id/cache'),
                    suffix: const Icon(FLucideIcons.chevronRight),
                    child: const Text('管理缓存'),
                  ),
          ),
          for (final entry in groups.entries) ...[
            const SizedBox(height: 12),
            FCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    child: Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${entry.key.platform}  ·  ${entry.key.identifier}',
                          style: theme.typography.body.md.copyWith(
                            fontWeight: .w600,
                          ),
                        ),
                        if (!picking && accounts != null)
                          for (final link in accounts.links.where(
                            (e) =>
                                e.target.appId == id &&
                                e.target.identity == entry.key,
                          ))
                            if (accounts.find(link.accountId) case final a?)
                              DefaultTextStyle(
                                style: theme.typography.body.sm.copyWith(
                                  color: theme.colors.mutedForeground,
                                ),
                                child: Wrap(
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: [
                                    Text('${a.market.label} · ${a.display}'),
                                    Text(link.statusFor(a)),
                                  ],
                                ),
                              ),
                      ],
                    ),
                  ),
                  for (final item in entry.value) ...[
                    FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
                    PackageRow(item),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
        ],
        ImportPanel(preferred: id, secondary: items.isNotEmpty && !picking),
      ],
    );
    return PublisherPage(
      title: name ?? '应用详情',
      backTo: '/apps',
      maxWidth: 960,
      backLabel: picking ? '返回发布配置' : '返回',
      actions: name == null || picking
          ? null
          : Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FButton(
                  mainAxisSize: .min,
                  variant: .outline,
                  prefix: const Icon(FLucideIcons.link),
                  onPress: () => context.push('/apps/$id/channels'),
                  child: const Text('渠道绑定'),
                ),
                if (items.isNotEmpty)
                  FButton(
                    mainAxisSize: .min,
                    suffix: const Icon(FLucideIcons.arrowRight),
                    onPress: () => context.push('/publish/$id'),
                    child: Text(
                      ref.read(libraryProvider.notifier).hasDraft(id)
                          ? '继续草稿'
                          : '准备发布',
                    ),
                  ),
              ],
            ),
      children: [
        if (name == null)
          const Text('未找到本地应用')
        else if (picking)
          packages
        else
          QueueList(
            appId: id,
            headerBuilder: (active, _) => LayoutBuilder(
              builder: (context, size) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (size.maxWidth < 540 && active != null)
                    FItem(
                      prefix: Icon(
                        active.attention
                            ? FLucideIcons.circleAlert
                            : FLucideIcons.clock,
                        color: active.attention ? theme.colors.error : null,
                      ),
                      title: Text(
                        '#${active.id}  ${active.group.label} · ${active.summary}',
                        maxLines: 6,
                      ),
                      suffix: const Icon(FLucideIcons.chevronRight),
                      onPress: () =>
                          context.push('/releases/batch/${active.id}'),
                    ),
                  packages,
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class PackagePage extends ConsumerStatefulWidget {
  const PackagePage(this.hash, {this.assign = false, super.key});
  final bool assign;
  final String hash;
  @override
  ConsumerState<PackagePage> createState() => _PackagePageState();
}

class _PackagePageState extends ConsumerState<PackagePage> {
  final name = TextEditingController();
  void Function()? release;
  int? selected;
  bool prompt = false;
  bool technical = false;

  @override
  void initState() {
    super.initState();
    final state = ref.read(libraryProvider).value;
    final item = state?.library.find(widget.hash);
    if (item != null) {
      final vm = ref.read(libraryProvider.notifier);
      release = vm.retain(item.hash);
      name.text = item.info.label ?? '';
      selected = vm.owner(item.info.identity) ?? vm.suggested(item.hash);
    }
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
      return const PublisherPage(
        title: '安装包详情',
        backTo: '/apps',
        children: [Text('未找到安装包')],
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
                status == Signature.verified
                    ? FLucideIcons.shieldCheck
                    : FLucideIcons.triangleAlert,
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
            Align(
              alignment: Alignment.centerLeft,
              child: FButton(
                size: .sm,
                variant: .outline,
                mainAxisSize: .min,
                suffix: Icon(
                  technical ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
                ),
                onPress: () => setState(() => technical = !technical),
                child: const Text('SHA-256 与签名身份'),
              ),
            ),
            if (technical) ...[
              Text(item.hash),
              if (info.signature.signer case final String signer) Text(signer),
            ],
          ],
        ),
        if (state.message case final String message) Text(message),
        const SizedBox(height: 16),
        if (appId != null) ...[
          if (prompt) ...[
            const Text('备份中有此应用的待恢复绑定，请核对后恢复。'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  mainAxisSize: .min,
                  onPress: () => context.pushReplacement(
                    '/apps/$appId/channels',
                    extra: item.hash,
                  ),
                  child: const Text('查看待恢复绑定'),
                ),
                FButton(
                  mainAxisSize: .min,
                  variant: .outline,
                  onPress: () {
                    if (widget.assign && context.canPop()) {
                      context.pop();
                    } else {
                      setState(() => prompt = false);
                    }
                  },
                  child: const Text('稍后处理'),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              PackageAction(item, enabled: !state.busy, primary: !prompt),
              FButton(
                mainAxisSize: .min,
                variant: .outline,
                onPress: () => context.go('/apps/$appId'),
                child: const Text('查看应用'),
              ),
            ],
          ),
        ] else if (!status.blocked && item.cached) ...[
          Text('确认应用归属', style: theme.typography.display.lg),
          Text(item.conflict ?? '确认后，同平台、同包标识且签名一致的待确认包也会归入这个应用。'),
          if (state.library.apps.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in state.library.apps.entries)
                  if (owner == null || entry.key == owner)
                    FButton(
                      mainAxisSize: .min,
                      variant: (selected ?? owner) == entry.key
                          ? .primary
                          : .outline,
                      onPress: () => setState(() => selected = entry.key),
                      child: Text(entry.value),
                    ),
                if (owner == null)
                  FButton(
                    mainAxisSize: .min,
                    variant: selected == null ? .primary : .outline,
                    onPress: () => setState(() => selected = null),
                    child: const Text('新建应用'),
                  ),
              ],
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
                      if (hasPending) {
                        setState(() => prompt = true);
                      } else if (widget.assign && context.canPop()) {
                        context.pop();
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
