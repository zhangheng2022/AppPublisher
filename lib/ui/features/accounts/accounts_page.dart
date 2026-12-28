import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/accounts.dart';
import '../../local_repositories.dart';
import '../../publisher_shell.dart';
import '../packages/library_view_model.dart';
import 'accounts_view_model.dart';

class AccountPage extends ConsumerWidget {
  const AccountPage(this.title, this.content, {this.back = true, super.key});
  final String title;
  final bool back;
  final List<Widget> Function(AccountState state, AccountsViewModel vm) content;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(accountsProvider);
    final vm = ref.read(accountsProvider.notifier);
    return PublisherPage(
      title: title,
      backTo: back ? '/accounts' : null,
      maxWidth: back ? 720 : 880,
      children: [
        if (async.hasError) ...[
          const Text('无法读取账号。请关闭其他窗口或检查文件夹权限。'),
          FButton(
            onPress: () => ref.invalidate(localRepositories),
            child: const Text('重试'),
          ),
        ] else if (async.value case final AccountState state) ...[
          if (state.data.pending > 0)
            FItem(
              title: const Text('重试清理凭证'),
              subtitle: const Text('只清理不再使用的凭证。'),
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
      Text(
        '添加账号后，到应用详情绑定渠道。真实连接需在账号详情中开启。',
        style: theme.typography.body.sm.copyWith(
          color: theme.colors.mutedForeground,
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FButton(
            variant: .outline,
            size: .sm,
            mainAxisSize: .min,
            prefix: const Icon(FLucideIcons.folderOpen),
            onPress: state.busy ? null : () => context.push('/accounts/import'),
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
      if (data.waiting.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('待恢复绑定 · ${data.waiting.length} 条，确认归属后可在「渠道绑定」中处理。'),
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
                FButton(
                  variant: .outline,
                  mainAxisSize: .min,
                  size: .sm,
                  prefix: const Icon(FLucideIcons.plus),
                  onPress: () => context.push('/accounts/new/${market.name}'),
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
    final apps = ref.watch(libraryProvider).value?.library.apps;
    return AccountPage('账号详情', (state, vm) {
      final a = state.data.find(widget.id);
      if (a == null) return [const Text('账号已移除')];
      final links = state.data.forAccount(a.id);
      return [
        Text(
          '${a.market.label} · ${a.display}',
          style: context.theme.typography.display.xl,
        ),
        Text(a.usable ? a.status : '${a.environment} · ${a.status}'),
        if (a.market == Market.apple) Text(a.personal ? '个人密钥' : '团队密钥'),
        if (a.scope != null) Text('授权应用 ID · ${a.scope}'),
        if (a.usable) ...[
          const SizedBox(height: 12),
          Text(
            a.online
                ? '关闭后停止后续请求。再次开启时需重新验证应用。'
                : '开启后可查询商店信息。请到“渠道绑定”验证应用，确认发布后才会上传。',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: state.busy ? null : () => vm.connect(a),
              child: Text(a.online ? '关闭真实连接' : '允许真实连接'),
            ),
          ),
        ],
        if (!a.deleting) ...[
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FButton(
                mainAxisSize: .min,
                onPress: () => context.push('/accounts/${a.id}/edit'),
                child: const Text('编辑账号'),
              ),
              FButton(
                mainAxisSize: .min,
                variant: .outline,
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
            ],
          ),
          if (confirmStop) ...[
            const SizedBox(height: 12),
            Text('停用后保留 ${links.length} 个绑定，重新启用时需再次验证。'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FButton(
                  mainAxisSize: .min,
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
          ],
          const SizedBox(height: 24),
          Text(
            '应用绑定 · ${links.length}',
            style: context.theme.typography.display.lg,
          ),
          if (links.isEmpty) const Text('尚未绑定应用，请在应用详情中选择“渠道绑定”。'),
          for (final link in links)
            FItem(
              title: Text(
                apps?[link.target.appId] ?? link.remote.name,
                maxLines: 4,
              ),
              subtitle: Text(
                '${link.target.identity.identifier} · ${link.status}',
                maxLines: 6,
              ),
              onPress: () =>
                  context.push('/apps/${link.target.appId}/channels'),
            ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FButton(
                mainAxisSize: .min,
                variant: .outline,
                onPress: () => context.go('/apps'),
                child: const Text('前往应用列表'),
              ),
              FButton(
                mainAxisSize: .min,
                variant: .ghost,
                onPress: () => context.push('/accounts/${a.id}/remove'),
                child: Text(
                  '删除本机账号',
                  style: TextStyle(color: context.theme.colors.error),
                ),
              ),
            ],
          ),
        ],
      ];
    });
  }
}

class OptionButton extends StatelessWidget {
  const OptionButton(this.label, this.selected, this.choose, {super.key});
  final String label;
  final bool selected;
  final VoidCallback? choose;
  @override
  Widget build(BuildContext context) => FButton(
    selected: selected,
    mainAxisSize: .min,
    size: .sm,
    variant: selected ? .primary : .outline,
    onPress: choose,
    child: Text(label),
  );
}
