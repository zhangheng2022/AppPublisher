import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../app/local_repositories.dart';
import '../../publisher_shell.dart';
import '../../shared/action_row.dart';
import '../../shared/feedback.dart';
import '../../shared/sections.dart';
import '../../shared/confirm_removal.dart';
import '../packages/library_view_model.dart';
import 'accounts_view_model.dart';

class AccountPage extends ConsumerWidget {
  const AccountPage(
    this.title,
    this.content, {
    this.back = true,
    this.maxWidth = 784,
    this.onBack,
    super.key,
  });
  final String title;
  final bool back;
  final double maxWidth;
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
      maxWidth: maxWidth,
      children: [
        if (async.hasError) ...[
          errorAlert('无法读取账号。请关闭其他窗口或检查文件夹权限。'),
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
              child: errorAlert(error),
            ),
        ] else
          const LoadingStatus('正在读取本地账号…'),
      ],
    );
  }
}

void _addAccount(BuildContext context, Market market) {
  context.push('/accounts/new/${market.name}');
}

Widget marketButtons(
  BuildContext context,
  Iterable<Market> markets,
  bool busy,
) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final market in markets)
      FButton(
        variant: .outline,
        mainAxisSize: .min,
        onPress: busy ? null : () => _addAccount(context, market),
        child: Text(market.label),
      ),
  ],
);

class AddAccountMenu extends StatefulWidget {
  const AddAccountMenu(
    this.markets, {
    required this.busy,
    this.variant = .primary,
    super.key,
  });

  final Iterable<Market> markets;
  final bool busy;
  final FButtonVariant variant;

  @override
  State<AddAccountMenu> createState() => _AddAccountMenuState();
}

class _AddAccountMenuState extends State<AddAccountMenu> {
  final trigger = FocusNode();

  @override
  void dispose() {
    trigger.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FPopoverMenu(
    menuAnchor: .topRight,
    childAnchor: .bottomRight,
    maxHeight: MediaQuery.sizeOf(context).height / 2,
    childFocusNode: trigger,
    autofocus: true,
    semanticsLabel: '选择渠道添加账号',
    menuBuilder: (_, controller, _) => [
      FItemGroup(
        intrinsicWidth: true,
        children: [
          for (final market in widget.markets)
            FItem(
              title: Text(market.label),
              enabled: !widget.busy,
              onPress: () {
                controller.hide(animated: false);
                trigger.requestFocus();
                _addAccount(context, market);
              },
            ),
        ],
      ),
    ],
    builder: (_, controller, _) => FButton(
      focusNode: trigger,
      variant: widget.variant,
      size: .sm,
      mainAxisSize: .min,
      prefix: const Icon(FLucideIcons.plus),
      suffix: const Icon(FLucideIcons.chevronDown),
      onPress: widget.busy ? null : controller.toggle,
      child: const Text('添加账号'),
    ),
  );
}

class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AccountPage('渠道账号', back: false, maxWidth: 1056, (state, vm) {
      final theme = context.theme;
      final data = state.data;
      final empty = data.accounts.isEmpty;
      final importBackup = state.busy
          ? null
          : () => context.push('/accounts/import');
      final muted = theme.typography.body.sm.copyWith(
        color: theme.colors.mutedForeground,
      );
      return [
        SectionHeading(
          empty ? '选择渠道添加账号' : '本机账号（${data.accounts.length}）',
          action: empty
              ? FButton(
                  variant: .outline,
                  size: .sm,
                  mainAxisSize: .min,
                  prefix: const Icon(FLucideIcons.folderOpen),
                  onPress: importBackup,
                  child: const Text('导入备份'),
                )
              : ActionRow(
                  label: '更多账号操作',
                  more: [
                    ('导入备份', FLucideIcons.folderOpen, importBackup),
                    (
                      '导出备份',
                      FLucideIcons.download,
                      state.busy || !data.accounts.any((a) => !a.deleting)
                          ? null
                          : () => context.push('/accounts/export'),
                    ),
                    (
                      '检查本地凭证',
                      FLucideIcons.shieldCheck,
                      state.busy ? null : vm.refresh,
                    ),
                  ],
                  children: [AddAccountMenu(Market.values, busy: state.busy)],
                ),
        ),
        if (empty) ...[
          const SizedBox(height: 12),
          marketButtons(context, Market.values, state.busy),
          const SizedBox(height: 10),
          Text('保存后，在应用的渠道配置中选择账号并核验。', style: muted),
        ],
        if (data.waiting.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('待恢复绑定 · ${data.waiting.length} 条，确认归属后可在「渠道配置」中处理。'),
          ),
        if (!empty) ...[
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >=
                  MediaQuery.textScalerOf(context).scale(600);
              Widget columns(
                Widget market,
                Widget label,
                Widget status,
                Widget bindings,
              ) => Row(
                spacing: 12,
                children: [
                  Expanded(flex: 2, child: market),
                  Expanded(flex: 5, child: label),
                  Expanded(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: status,
                    ),
                  ),
                  Expanded(flex: 2, child: bindings),
                ],
              );
              Widget accountRow(Account account) {
                final label = Text(account.display, maxLines: 6);
                final market = Text(
                  account.market.label,
                  style: theme.typography.body.md.copyWith(fontWeight: .w600),
                );
                final status = FBadge(
                  variant: !account.usable && account.enabled
                      ? .destructive
                      : .secondary,
                  child: Text(account.status),
                );
                final bindings = Text(
                  '${data.forAccount(account.id).length} 个绑定',
                  style: muted,
                );
                return FItem(
                  key: ValueKey(account.id),
                  style: cardItemStyle(context),
                  title: wide
                      ? columns(market, label, status, bindings)
                      : Wrap(spacing: 12, children: [market, label]),
                  subtitle: wide
                      ? null
                      : Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [status, bindings],
                        ),
                  suffix: const Icon(FLucideIcons.chevronRight, size: 16),
                  onPress: () => context.push('/accounts/${account.id}'),
                );
              }

              return ItemCard(
                children: [
                  if (wide)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 12, 50, 10),
                      child: columns(
                        Text('渠道', style: muted),
                        Text('账号名称', style: muted),
                        Text('账号状态', style: muted),
                        Text('应用绑定', style: muted),
                      ),
                    ),
                  for (final account in data.accounts) accountRow(account),
                ],
              );
            },
          ),
        ],
      ];
    });
  }
}

class AccountDetailsPage extends ConsumerWidget {
  const AccountDetailsPage(this.id, {super.key});
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider).value?.library;
    return AccountPage('账号详情', (state, vm) {
      final a = state.data.find(id);
      if (a == null) return [const Text('账号已移除')];
      final links = state.data.forAccount(a.id);
      final theme = context.theme;
      final metadata = [
        a.market.label,
        if (a.market == Market.apple) a.personal ? '个人密钥' : '团队密钥',
        '#${a.id}',
      ];
      final appsButton = FButton(
        mainAxisSize: .min,
        variant: links.isEmpty && a.usable && a.online ? .primary : .outline,
        suffix: const Icon(FLucideIcons.arrowRight),
        onPress: () => context.go('/apps'),
        child: const Text('前往应用管理'),
      );
      Widget binding(AppLink link) {
        final item = FItem(
          style: cardItemStyle(context),
          prefix: const Icon(FLucideIcons.appWindow),
          title: Text(
            library?.apps[link.target.appId] ?? link.remote.name,
            style: theme.typography.body.md.copyWith(fontWeight: .w600),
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
        );
        if (!a.online || !a.usable) return item;
        final diagnose = FButton(
          mainAxisSize: .min,
          size: .sm,
          variant: .outline,
          onPress: state.busy
              ? null
              : () async {
                  final result = await vm.diagnose(a, link);
                  if (result == null ||
                      !context.mounted ||
                      ModalRoute.of(context)?.isCurrent != true) {
                    return;
                  }
                  await showDetails(context, '只读诊断', [
                    '${a.market.label} · ${a.display}',
                    '${link.remote.name} · ${link.target.identity.identifier}',
                    result.diagnosis,
                  ]);
                },
          child: const Text('只读诊断'),
        );
        return LayoutBuilder(
          key: ValueKey(link.id),
          builder: (context, size) {
            if (size.maxWidth < MediaQuery.textScalerOf(context).scale(440)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  item,
                  Padding(
                    padding: const EdgeInsets.only(left: 16, bottom: 12),
                    child: diagnose,
                  ),
                ],
              );
            }
            return Row(
              spacing: 12,
              children: [
                Expanded(child: item),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: diagnose,
                ),
              ],
            );
          },
        );
      }

      return [
        TaskPanel(
          spacing: 0,
          children: [
            DetailRow(
              icon: const Icon(FLucideIcons.userRoundKey, size: 22),
              title: a.alias,
              description: metadata.join('  ·  '),
              action: a.deleting
                  ? null
                  : FButton(
                      mainAxisSize: .min,
                      variant: a.enabled && !a.available ? .primary : .outline,
                      prefix: const Icon(FLucideIcons.pencil),
                      onPress: state.busy
                          ? null
                          : () => context.push('/accounts/${a.id}/edit'),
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
                      : theme.colors.foreground,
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
                        onPress: state.busy
                            ? null
                            : () async {
                                if (await confirmAction(
                                      context,
                                      '撤销授权',
                                      '撤销「${a.market.label} · ${a.display}」的商店查询授权？后续请求将停止，再次使用前需在渠道配置中重新核验。',
                                    ) &&
                                    await vm.revoke(a) &&
                                    context.mounted) {
                                  showNotice(context, '已撤销商店查询授权');
                                }
                              },
                        child: const Text('撤销授权'),
                      ),
              ),
          ],
        ),
        if (!a.deleting) ...[
          for (final p in state.data.waiting.where(
            (p) => p.accountId == a.id,
          )) ...[
            const SizedBox(height: 12),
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
          ],
          const SizedBox(height: 24),
          if (links.isEmpty)
            TaskPanel(
              children: [
                DetailRow(
                  icon: const Icon(FLucideIcons.link2Off),
                  title: '尚未绑定应用',
                  description: a.usable
                      ? '在应用管理中打开应用，选择“渠道配置”并选中此账号。'
                      : '账号恢复可用后，可在应用详情中绑定渠道。',
                  action: appsButton,
                ),
              ],
            )
          else ...[
            SectionHeading('应用绑定 · ${links.length}', action: appsButton),
            const SizedBox(height: 8),
            ItemCard(children: [for (final link in links) binding(link)]),
          ],
          const FDivider(),
          SectionHeading(
            '账号管理',
            action: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  mainAxisSize: .min,
                  size: .sm,
                  variant: a.enabled ? .outline : .primary,
                  prefix: Icon(
                    a.enabled
                        ? FLucideIcons.circlePause
                        : FLucideIcons.circlePlay,
                  ),
                  onPress: state.busy
                      ? null
                      : () async {
                          if (a.enabled &&
                              !await confirmAction(
                                context,
                                '停用账号',
                                '停用「${a.display}」后保留 ${links.length} 个绑定，重新启用时需再次验证。',
                                action: '确认停用',
                              )) {
                            return;
                          }
                          if (context.mounted &&
                              await vm.toggle(a) &&
                              context.mounted) {
                            showNotice(
                              context,
                              a.enabled ? '账号已停用' : '账号已重新启用，请重新核验应用',
                            );
                          }
                        },
                  child: Text(a.enabled ? '停用账号' : '重新启用'),
                ),
                FButton(
                  mainAxisSize: .min,
                  size: .sm,
                  variant: .destructive,
                  prefix: const Icon(FLucideIcons.trash2),
                  onPress: state.busy
                      ? null
                      : () => context.push('/accounts/${a.id}/remove'),
                  child: const Text('删除本机账号'),
                ),
              ],
            ),
          ),
        ],
      ];
    });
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
