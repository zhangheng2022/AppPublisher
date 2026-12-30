import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
import '../../../data/services/packages/package_reader.dart';
import '../../publisher_shell.dart';
import '../../shared/action_row.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../../shared/confirm_removal.dart';
import '../publish/clear_draft.dart';
import '../../shared/sections.dart';
import '../accounts/accounts_view_model.dart';
import '../releases/queue_list.dart';
import 'delete_app_dialog.dart';
import 'import_panel.dart';
import 'library_view_model.dart';
import 'signature_status.dart';

class AppForm extends ConsumerStatefulWidget {
  const AppForm({this.appId, super.key});
  final int? appId;
  @override
  ConsumerState<AppForm> createState() => _AppFormState();
}

class _AppFormState extends ConsumerState<AppForm> {
  String? error;
  String? name;
  bool warned = false;
  void changed() {
    setState(() {
      warned = false;
      error = null;
    });
  }

  final identifiers = <String, String>{};
  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider).value?.library;
    final appId = widget.appId;
    final existing = appId == null
        ? <Identity>[]
        : library?.identities(appId).toList() ?? [];
    final additions = [
      for (final entry in identifiers.entries)
        if (entry.value.isNotEmpty)
          (platform: entry.key, identifier: entry.value),
    ];
    final matches = appId == null && library != null
        ? library.similarApps(name ?? '', additions).toList()
        : <int>[];
    final taken = additions.any(
      (id) => library?.owners.containsKey(id) == true,
    );
    void save({int? attach}) {
      if (library == null) return;
      if (appId == null && attach == null && matches.isNotEmpty && !warned) {
        setState(() => warned = true);
        return;
      }
      try {
        final id = ref
            .read(libraryProvider.notifier)
            .saveApp(
              attach == null
                  ? name ?? library.apps[appId] ?? ''
                  : library.apps[attach]!,
              additions
                  .where((id) => attach == null || library.owners[id] != attach)
                  .toList(),
              appId: attach ?? appId,
            );
        showNotice(
          context,
          attach != null
              ? '应用已关联'
              : appId == null
              ? '应用已创建'
              : '应用已保存',
        );
        if (attach != null) {
          context.pushReplacement('/apps/$id');
        } else if (appId == null) {
          context.pushReplacement('/publish/$id');
        } else if (context.canPop()) {
          context.pop();
        } else {
          context.go('/apps/$id');
        }
      } catch (e) {
        setState(
          () => error = e is ImportFailure ? e.message : '保存失败，请检查本地数据后重试',
        );
      }
    }

    return PublisherPage(
      title: appId == null ? '创建应用' : '编辑应用',
      backTo: '/',
      maxWidth: 720,
      children: [
        if (library == null)
          const LocalDataStatus('正在打开应用…')
        else
          TaskPanel(
            children: [
              FTextField(
                label: const Text('应用名称'),
                hint: '仅在本机显示',
                control: .managed(
                  initial: TextEditingValue(text: library.apps[appId] ?? ''),
                  onChange: (v) {
                    if (name == v.text) return;
                    name = v.text;
                    changed();
                  },
                ),
              ),
              const Text('至少填写一个平台的包标识。可稍后补充其他平台。'),
              for (final id in existing)
                Text('${id.platform} · ${id.identifier}'),
              for (final platform in ['Android', 'iOS'])
                if (!existing.any((id) => id.platform == platform))
                  FTextField(
                    label: Text(
                      platform == 'Android' ? 'Android 包名' : 'iOS Bundle ID',
                    ),
                    hint: 'com.example.app',
                    control: .managed(
                      onChange: (v) {
                        if (identifiers[platform] == v.text.trim()) return;
                        identifiers[platform] = v.text.trim();
                        changed();
                      },
                    ),
                  ),
              if (warned && matches.isNotEmpty) ...[
                FAlert(
                  title: const Text('发现同名应用或相同包标识'),
                  subtitle: Text(
                    taken
                        ? '此平台的包标识已登记，请使用已有应用。'
                        : '同一款应用的 Android 和 iOS 可以一起管理。关联后保留已有名称和配置。',
                  ),
                ),
                for (final id in matches)
                  Builder(
                    builder: (context) {
                      final ids = library.identities(id);
                      final extra = additions.where(
                        (a) => library.owners[a] != id,
                      );
                      final link =
                          extra.isNotEmpty &&
                          extra.every(
                            (a) =>
                                !library.owners.containsKey(a) &&
                                !ids.any(
                                  (current) => current.platform == a.platform,
                                ),
                          );
                      return FItem(
                        style: cardItemStyle(context),
                        title: Text('${library.apps[id]} · #$id', maxLines: 4),
                        subtitle: Text(
                          ids
                              .map((i) => '${i.platform} · ${i.identifier}')
                              .join('\n'),
                          maxLines: 10,
                        ),
                        suffix: Text(link ? '关联已有应用' : '查看应用'),
                        onPress: () =>
                            link ? save(attach: id) : context.push('/apps/$id'),
                      );
                    },
                  ),
              ],
              if (error != null) errorAlert(error!),
              Align(
                alignment: Alignment.centerRight,
                child: FButton(
                  mainAxisSize: .min,
                  onPress: warned && taken ? null : () => save(),
                  child: Text(
                    appId != null
                        ? '保存应用'
                        : warned && !taken
                        ? '仍然单独创建'
                        : '创建并选择渠道',
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class AppPage extends ConsumerWidget {
  const AppPage(this.id, {super.key});
  final int id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
    final identities = library?.identities(id).toList() ?? const <Identity>[];
    final packages = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (items.isNotEmpty) ...[
          const SizedBox(height: 10),
          SectionHeading(
            '安装包 · ${items.length} 份',
            action: FButton(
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
            ItemCard(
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
                      if (accounts != null)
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
                for (final item in entry.value)
                  PackageRow(item, key: ValueKey(item.hash)),
              ],
            ),
          ],
          const SizedBox(height: 10),
        ],
      ],
    );
    return PublisherPage(
      title: name ?? '应用详情',
      backTo: '/apps',
      maxWidth: 960,
      actions: name == null
          ? null
          : ActionRow(
              size: .md,
              label: '更多应用操作',
              more: [
                (
                  '编辑应用',
                  FLucideIcons.pencil,
                  () => context.push('/apps/$id/edit'),
                ),
              ],
              children: [
                FButton(
                  mainAxisSize: .min,
                  variant: .outline,
                  prefix: const Icon(FLucideIcons.link),
                  onPress: () => context.push('/apps/$id/channels'),
                  child: const Text('渠道配置'),
                ),
                FButton(
                  mainAxisSize: .min,
                  suffix: const Icon(FLucideIcons.arrowRight),
                  onPress: () => context.push('/publish/$id'),
                  child: Text(
                    ref.read(libraryProvider.notifier).hasDraft(id)
                        ? '继续草稿'
                        : '发布新版本',
                  ),
                ),
              ],
            ),
      children: [
        if (library == null)
          const LocalDataStatus('正在打开应用…')
        else if (name == null)
          const Text('未找到本地应用')
        else ...[
          for (final identity in identities)
            if (!groups.containsKey(identity))
              Text('${identity.platform} · ${identity.identifier}'),
          if (ref.watch(libraryProvider).value?.message
              case final String message)
            FAlert(title: Text(message)),
          QueueList(
            appId: id,
            headerBuilder: (active) => LayoutBuilder(
              builder: (context, size) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (size.maxWidth <
                          MediaQuery.textScalerOf(context).scale(540) &&
                      active != null)
                    FItem(
                      prefix: Icon(
                        active.attention
                            ? FLucideIcons.circleAlert
                            : FLucideIcons.clock,
                        color: active.attention
                            ? theme.colors.foreground
                            : theme.colors.mutedForeground,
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
          const FDivider(),
          SectionHeading(
            '管理应用',
            action: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ClearDraft(id),
                FButton(
                  mainAxisSize: .min,
                  size: .sm,
                  variant: .destructive,
                  prefix: const Icon(FLucideIcons.trash2),
                  onPress: () => showDeleteApp(context, id),
                  child: const Text('删除应用'),
                ),
              ],
            ),
          ),
          if (identities.length > 1)
            for (final identity in identities)
              Wrap(
                key: ValueKey(identity),
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${identity.platform} · ${identity.identifier}'),
                  ConfirmRemoval(
                    '移除平台',
                    '移除 ${identity.platform} · ${identity.identifier} 的标识、绑定、草稿渠道及安装包缓存？保留其他平台、账号、原件和历史记录。不会下架应用。',
                    () {
                      if (ref
                          .read(libraryProvider.notifier)
                          .removeIdentity(id, identity)) {
                        showNotice(context, '已移除${identity.platform}平台');
                      }
                    },
                  ),
                ],
              ),
        ],
      ],
    );
  }
}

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
