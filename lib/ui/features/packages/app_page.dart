import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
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
