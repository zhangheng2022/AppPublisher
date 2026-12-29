import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../app/local_repositories.dart';
import '../../publisher_shell.dart';
import '../../shared/sections.dart';
import '../../shared/confirm_removal.dart';
import '../packages/library_view_model.dart';
import 'accounts_view_model.dart';

class AccountPage extends ConsumerWidget {
  const AccountPage(
    this.title,
    this.content, {
    this.back = true,
    this.onBack,
    super.key,
  });
  final String title;
  final bool back;
  final VoidCallback? onBack;
  final List<Widget> Function(AccountState state, AccountsViewModel vm) content;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(accountsProvider);
    final vm = ref.read(accountsProvider.notifier);
    return PublisherPage(
      title: title,
      onBack: onBack,
      backTo: back || context.canPop() ? '/accounts' : null,
      maxWidth: back ? 784 : 1056,
      children: [
        if (async.hasError) ...[
          const Text('无法读取账号。请关闭其他窗口或检查文件夹权限。'),
          FButton(
            onPress: () {
              if (ref.read(localRepositories).hasError) {
                ref.invalidate(localRepositories);
              } else {
                ref.invalidate(accountsProvider);
              }
            },
            child: const Text('重试'),
          ),
        ] else if (async.value case final AccountState state) ...[
          if (state.data.pending > 0)
            FItem(
              title: const Text('重试清理凭证'),
              subtitle: const Text('只清理不再使用的凭证。'),
              suffix: const Icon(FLucideIcons.refreshCw),
              onPress: state.busy ? null : vm.refresh,
            ),
          ...content(state, vm),
          if (state.error case final String error)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                error,
                style: TextStyle(color: context.theme.colors.error),
              ),
            ),
        ] else
          const Text('正在读取本地账号…'),
      ],
    );
  }
}

class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});
  @override
  Widget build(BuildContext context) => AccountPage('渠道账号', back: false, (
    state,
    vm,
  ) {
    final theme = context.theme;
    final data = state.data;
    return [
      SectionHeading(
        '本机账号 · ${data.accounts.length} 个',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FButton(
              variant: .outline,
              size: .sm,
              mainAxisSize: .min,
              prefix: const Icon(FLucideIcons.folderOpen),
              onPress: state.busy
                  ? null
                  : () => context.push('/accounts/import'),
              child: const Text('导入备份'),
            ),
            FButton(
              variant: .outline,
              size: .sm,
              mainAxisSize: .min,
              prefix: const Icon(FLucideIcons.download),
              onPress: state.busy || !data.accounts.any((a) => !a.deleting)
                  ? null
                  : () => context.push('/accounts/export'),
              child: const Text('导出备份'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Text(
        '保存账号后，在应用的渠道配置中选择账号并核验。',
        style: theme.typography.body.sm.copyWith(
          color: theme.colors.mutedForeground,
        ),
      ),
      if (data.waiting.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('待恢复绑定 · ${data.waiting.length} 条，确认归属后可在「渠道配置」中处理。'),
        ),
      const SizedBox(height: 16),
      for (final market in Market.values) ...[
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: theme.colors.border)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    market.label,
                    style: theme.typography.display.lg.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${data.accounts.where((a) => a.market == market).length} 个账号',
                  style: theme.typography.body.sm.copyWith(
                    color: theme.colors.mutedForeground,
                  ),
                ),
                const SizedBox(width: 12),
                FButton(
                  variant: .outline,
                  mainAxisSize: .min,
                  size: .sm,
                  prefix: const Icon(FLucideIcons.plus),
                  onPress: state.busy
                      ? null
                      : () => context.push('/accounts/new/${market.name}'),
                  child: const Text('添加账号'),
                ),
              ],
            ),
          ),
        ),
        for (final a in data.accounts.where((a) => a.market == market))
          FItem(
            title: Text(a.display, maxLines: 4),
            subtitle: Text(
              '${a.status} · ${data.forAccount(a.id).length} 个绑定',
              maxLines: 3,
            ),
            prefix: Icon(
              a.usable ? FLucideIcons.user : FLucideIcons.circleAlert,
            ),
            suffix: const Icon(FLucideIcons.chevronRight),
            onPress: () => context.push('/accounts/${a.id}'),
          ),
      ],
      if (data.accounts.isNotEmpty) ...[
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            variant: .outline,
            mainAxisSize: .min,
            onPress: state.busy ? null : vm.refresh,
            child: const Text('检查本地凭证'),
          ),
        ),
      ],
    ];
  });
}

class AccountDetailsPage extends ConsumerStatefulWidget {
  const AccountDetailsPage(this.id, {super.key});
  final int id;
  @override
  ConsumerState<AccountDetailsPage> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<AccountDetailsPage> {
  bool confirmStop = false;
  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider).value?.library;
    return AccountPage('账号详情', (state, vm) {
      final a = state.data.find(widget.id);
      if (a == null) return [const Text('账号已移除')];
      final links = state.data.forAccount(a.id);
      final theme = context.theme;
      final metadata = [
        a.market.label,
        if (a.market == Market.apple) a.personal ? '个人密钥' : '团队密钥',
        '#${a.id}',
        a.status,
      ];
      final appsButton = FButton(
        mainAxisSize: .min,
        variant: links.isEmpty && a.usable && a.online ? .primary : .outline,
        suffix: const Icon(FLucideIcons.arrowRight),
        onPress: () => context.go('/apps'),
        child: const Text('前往应用管理'),
      );
      return [
        FCard(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DetailRow(
                  icon: const Icon(FLucideIcons.userRoundKey, size: 22),
                  title: a.alias,
                  description: metadata.join('  ·  '),
                  action: a.deleting
                      ? null
                      : FButton(
                          mainAxisSize: .min,
                          variant: a.enabled && !a.available
                              ? .primary
                              : .outline,
                          prefix: const Icon(FLucideIcons.pencil),
                          onPress: () => context.push('/accounts/${a.id}/edit'),
                          child: const Text('编辑账号'),
                        ),
                ),
                if (a.scope != null) ...[
                  const SizedBox(height: 12),
                  Text('授权应用 ID · ${a.scope}'),
                ],
                const FDivider(),
                if (!a.usable)
                  DetailRow(
                    icon: Icon(
                      FLucideIcons.circleAlert,
                      size: 22,
                      color: theme.colors.error,
                    ),
                    title: '${a.environment} · ${a.status}',
                    description: a.deleting
                        ? '请重试清理凭证。'
                        : !a.enabled
                        ? '重新启用后需再次验证应用。'
                        : '请编辑账号并检查本机凭证。',
                  )
                else
                  DetailRow(
                    icon: Icon(
                      a.online ? FLucideIcons.plug : FLucideIcons.unplug,
                      size: 22,
                      color: !a.online
                          ? theme.colors.mutedForeground
                          : theme.colors.brightness == .dark
                          ? const Color(0xFF65D6A0)
                          : const Color(0xFF047857),
                    ),
                    title: a.online ? '已授权查询商店' : '等待核验应用',
                    description: a.online
                        ? '撤销后停止后续请求，需在渠道配置中重新核验。'
                        : '在应用的渠道配置中选择账号，点击「确认并核验」。',
                    action: !a.online
                        ? null
                        : FButton(
                            mainAxisSize: .min,
                            variant: .outline,
                            onPress: state.busy ? null : () => vm.revoke(a),
                            child: const Text('撤销授权'),
                          ),
                  ),
              ],
            ),
          ),
        ),
        if (!a.deleting) ...[
          for (final p in state.data.waiting.where((p) => p.accountId == a.id))
            TaskPanel(
              children: [
                Text('待恢复绑定 · ${p.remote.name}'),
                Text('${p.identity.platform} · ${p.identity.identifier}'),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ForgetBinding(p, key: ValueKey(p)),
                ),
              ],
            ),
          if (links.isEmpty)
            BindingEmptyState(
              icon: FLucideIcons.link2Off,
              title: '尚未绑定应用',
              description: a.usable
                  ? '在应用管理中打开应用，选择“渠道配置”并选中此账号。'
                  : '账号恢复可用后，可在应用详情中绑定渠道。',
              action: appsButton,
            )
          else ...[
            const SizedBox(height: 24),
            SectionHeading('应用绑定 · ${links.length}', action: appsButton),
            const SizedBox(height: 8),
            for (final link in links)
              FItem(
                prefix: const Icon(FLucideIcons.appWindow),
                title: Text(
                  library?.apps[link.target.appId] ?? link.remote.name,
                  maxLines: 4,
                ),
                subtitle: Text(
                  '${link.target.identity.identifier} · ${link.status}',
                  maxLines: 6,
                ),
                suffix: const Icon(FLucideIcons.chevronRight),
                onPress: () => context.push(
                  '/apps/${link.target.appId}/channels',
                  extra: library
                      ?.forApp(link.target.appId)
                      .where((p) => p.info.identity == link.target.identity)
                      .firstOrNull
                      ?.hash,
                ),
              ),
          ],
          const FDivider(),
          if (confirmStop && a.enabled) ...[
            Text('停用后保留 ${links.length} 个绑定，重新启用时需再次验证。'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  mainAxisSize: .min,
                  variant: .destructive,
                  onPress: state.busy
                      ? null
                      : () {
                          setState(() => confirmStop = false);
                          vm.toggle(a);
                        },
                  child: const Text('确认停用'),
                ),
                FButton(
                  mainAxisSize: .min,
                  variant: .outline,
                  onPress: () => setState(() => confirmStop = false),
                  child: const Text('取消'),
                ),
              ],
            ),
          ] else
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 10,
              children: [
                Text(
                  '账号管理',
                  style: theme.typography.display.md.copyWith(
                    fontWeight: .w600,
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FButton(
                      mainAxisSize: .min,
                      variant: a.enabled ? .outline : .primary,
                      prefix: Icon(
                        a.enabled
                            ? FLucideIcons.circlePause
                            : FLucideIcons.circlePlay,
                      ),
                      onPress: state.busy
                          ? null
                          : () {
                              if (a.enabled) {
                                setState(() => confirmStop = true);
                              } else {
                                vm.toggle(a);
                              }
                            },
                      child: Text(a.enabled ? '停用账号' : '重新启用'),
                    ),
                    FButton(
                      mainAxisSize: .min,
                      variant: .destructive,
                      prefix: const Icon(FLucideIcons.trash2),
                      onPress: () => context.push('/accounts/${a.id}/remove'),
                      child: const Text('删除本机账号'),
                    ),
                  ],
                ),
              ],
            ),
        ],
      ];
    });
  }
}

class BindingEmptyState extends StatelessWidget {
  const BindingEmptyState({
    required this.icon,
    required this.title,
    required this.description,
    required this.action,
    super.key,
  });
  final IconData icon;
  final String title, description;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final compact = MediaQuery.sizeOf(context).height < 640;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, compact ? 20 : 40, 12, compact ? 4 : 24),
      child: Column(
        children: [
          if (!compact) ...[
            Icon(icon, size: 32, color: theme.colors.mutedForeground),
            const SizedBox(height: 12),
          ],
          Text(
            title,
            textAlign: .center,
            style: theme.typography.display.lg.copyWith(fontWeight: .w600),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            textAlign: .center,
            style: theme.typography.body.sm.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 18),
          action,
        ],
      ),
    );
  }
}

class ForgetBinding extends ConsumerWidget {
  const ForgetBinding(this.pending, {super.key});
  final PendingBinding pending;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(accountsProvider).value?.busy != false;
    return ConfirmRemoval(
      '移除待恢复绑定',
      '放弃恢复「${pending.remote.name}」的这条备份记录？保留账号和现有绑定。',
      busy ? null : () => ref.read(accountsProvider.notifier).forget(pending),
    );
  }
}
