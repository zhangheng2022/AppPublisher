import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../shared/feedback.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import '../packages/library_view_model.dart';
import 'accounts_page.dart';

class RemoveAccountPage extends ConsumerStatefulWidget {
  const RemoveAccountPage(this.id, {super.key});
  final int id;
  @override
  ConsumerState<RemoveAccountPage> createState() => _RemoveState();
}

class _RemoveState extends ConsumerState<RemoveAccountPage> {
  final destinations = <int, Account?>{};
  String? error;
  bool checking = false;

  @override
  Widget build(BuildContext context) {
    final apps = ref.watch(libraryProvider).value?.library.apps;
    return AccountPage('删除本机账号', (state, vm) {
      final a = state.data.find(widget.id);
      if (a == null || a.deleting) return [const Text('关联已处理')];
      final links = state.data.forAccount(a.id);
      final waiting = state.data.waiting
          .where((p) => p.accountId == a.id)
          .length;
      final targets = state.data.accounts.where(a.accepts);
      final busy = checking || state.busy;
      Widget choose(List<AppLink> rows, {bool all = false}) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final dest in <Account?>[...targets, null])
            OptionButton(
              dest == null
                  ? (all ? '全部解绑' : '解除绑定')
                  : '${all ? '全部迁移至' : '迁移至'} ${dest.display}',
              rows.every(
                (row) =>
                    destinations.containsKey(row.id) &&
                    destinations[row.id]?.id == dest?.id,
              ),
              busy
                  ? null
                  : () => setState(() {
                      for (final row in rows) {
                        destinations[row.id] = dest;
                      }
                      error = null;
                    }),
            ),
        ],
      );
      String label(AppLink link) =>
          '${apps?[link.target.appId] ?? link.remote.name} · ${link.target.identity.identifier}';
      Future<void> preview() async {
        setState(() {
          checking = true;
          error = null;
        });
        try {
          final plans = await vm.preview(a, [
            for (final link in links) Migration(link, destinations[link.id]),
          ]);
          if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
          final confirmed = await confirmAction(
            context,
            '删除本机账号',
            [
              '${a.market.label} · ${a.display} · ${a.environment}',
              '仅删除本机账号和凭证。安装包和历史记录会保留，商店应用归属不变。',
              if (waiting > 0) '同时删除 $waiting 条待恢复绑定，这些记录不会迁移。',
              if (plans.isEmpty) '没有关联的应用。' else '核对绑定变更 · ${plans.length} 个绑定',
              for (final plan in plans)
                '${label(plan.link)}\n${a.display} → ${plan.destination?.display ?? '解除绑定'}${plan.destination == null ? '' : ' · 待核验'}',
            ].join('\n\n'),
            cancel: '返回修改',
          );
          if (!confirmed || !context.mounted) return;
          if (await vm.remove(a, plans) && context.mounted) {
            showNotice(context, '已移除本机账号');
            context.go('/accounts');
          }
        } catch (e) {
          if (mounted) error = e is AccountError ? e.message : '无法核对绑定，请重试';
        } finally {
          if (mounted) setState(() => checking = false);
        }
      }

      return [
        TaskPanel(
          children: [
            DetailRow(
              icon: Icon(
                FLucideIcons.triangleAlert,
                color: context.theme.colors.error,
              ),
              title: '${a.market.label} · ${a.display} · ${a.environment}',
              description: '仅删除本机账号和凭证。安装包和历史记录会保留，商店应用归属不变。',
            ),
            if (waiting > 0) Text('同时删除 $waiting 条待恢复绑定，这些记录不会迁移。'),
          ],
        ),
        const SizedBox(height: 20),
        SectionHeading('处理关联应用 · ${links.length} 个绑定'),
        const SizedBox(height: 8),
        if (links.isNotEmpty) const Text('请先将绑定转给其他账号，或解除绑定。'),
        if (links.length > 1) ...[
          const SizedBox(height: 8),
          choose(links, all: true),
        ],
        for (final link in links) ...[
          const SizedBox(height: 16),
          Text(label(link)),
          const SizedBox(height: 6),
          choose([link]),
        ],
        const SizedBox(height: 16),
        if (links.isNotEmpty)
          Text(
            '已设置 ${links.where((l) => destinations.containsKey(l.id)).length} / ${links.length} 个绑定',
          ),
        if (error != null) errorAlert(error!),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            mainAxisSize: .min,
            onPress: busy || !links.every((l) => destinations.containsKey(l.id))
                ? null
                : preview,
            child: const Text('预览变更'),
          ),
        ),
      ];
    });
  }
}
