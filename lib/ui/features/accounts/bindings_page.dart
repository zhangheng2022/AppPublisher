import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/packages.dart';
import '../packages/library_view_model.dart';
import 'accounts_page.dart';
import 'accounts_view_model.dart';

class BindingsPage extends ConsumerStatefulWidget {
  const BindingsPage(this.appId, {this.packageHash, super.key});
  final String? packageHash;
  final int appId;
  @override
  ConsumerState<BindingsPage> createState() => _BindingsState();
}

class _BindingsState extends ConsumerState<BindingsPage> {
  Identity? identity;
  int? account;
  int? removing;
  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider).value?.library;
    final appId = widget.appId;
    final ids =
        library?.forApp(appId).map((p) => p.info.identity).toSet() ??
        <Identity>{};
    return AccountPage('渠道绑定', (state, vm) {
      final data = state.data;
      final initial = widget.packageHash == null
          ? null
          : library?.find(widget.packageHash!)?.info.identity;
      final selected =
          identity ?? (ids.contains(initial) ? initial : ids.firstOrNull);
      if (selected == null || !ids.contains(selected)) {
        return [const Text('请先确认安装包归属')];
      }
      final target = (appId: appId, identity: selected);
      final options = data.accounts.where(
        (a) => a.market.platform == selected.platform && a.usable,
      );
      final active = options.where((a) => a.id == account).firstOrNull;
      final links = data.links.where((link) => link.target == target);
      final pending = data.waiting.where((p) => p.identity == selected);
      return [
        Text(library!.apps[appId]!, style: context.theme.typography.display.xl),
        const SizedBox(height: 12),
        for (final id in ids)
          FItem(
            title: Text(id.identifier, maxLines: 6),
            subtitle: Text(id.platform),
            prefix: Icon(
              id == selected ? FLucideIcons.circleCheck : FLucideIcons.circle,
            ),
            onPress: () => setState(() {
              identity = id;
              account = null;
              removing = null;
            }),
          ),
        const SizedBox(height: 18),
        if (pending.isNotEmpty) ...[
          Text(
            '待恢复绑定 · ${pending.length}',
            style: context.theme.typography.display.lg,
          ),
          for (final p in pending)
            Builder(
              builder: (context) {
                final a = data.find(p.accountId)!;
                final current = data.current(target, a.market);
                final conflict =
                    current != null &&
                    (current.accountId != a.id ||
                        current.remote.remoteId != p.remote.remoteId);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${a.market.label} · ${a.display}\n${p.remote.name} · ${p.remote.remoteId}',
                      ),
                      if (!a.usable)
                        Text(a.status)
                      else if (conflict)
                        const Text('已有其他绑定，已保留本机配置。')
                      else ...[
                        if (p.changed) const Text('凭证已更换，请核对账号与商店应用后再恢复。'),
                        FButton(
                          variant: .outline,
                          mainAxisSize: .min,
                          size: .sm,
                          onPress: state.busy
                              ? null
                              : () => vm.restore(p, target, a),
                          child: Text(p.changed ? '已核对，恢复绑定' : '恢复绑定'),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
        ],
        Text(
          '当前绑定 · ${links.length}',
          style: context.theme.typography.display.lg,
        ),
        if (links.isEmpty) const Text('尚未绑定，请在下方选择账号。'),
        for (final link in links)
          Builder(
            builder: (context) {
              final a = data.find(link.accountId)!;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FItem(
                    title: Text(
                      '${a.market.label} · ${a.display}',
                      maxLines: 4,
                    ),
                    subtitle: Text(
                      '${link.statusFor(a)}\n${link.remote.name} · ${link.remote.remoteId}',
                      maxLines: 8,
                    ),
                    suffix: FButton(
                      variant: .outline,
                      size: .sm,
                      mainAxisSize: .min,
                      onPress: () => setState(() => removing = link.id),
                      child: const Text('解绑'),
                    ),
                  ),
                  if (removing == link.id)
                    Wrap(
                      spacing: 8,
                      children: [
                        FButton(
                          mainAxisSize: .min,
                          onPress: state.busy
                              ? null
                              : () async {
                                  if (await vm.unlink(link) && mounted) {
                                    setState(() => removing = null);
                                  }
                                },
                          child: const Text('确认解除绑定'),
                        ),
                        FButton(
                          mainAxisSize: .min,
                          variant: .ghost,
                          onPress: () => setState(() => removing = null),
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 20),
        Text('选择渠道账号', style: context.theme.typography.display.lg),
        const SizedBox(height: 10),
        for (final a in options)
          FItem(
            prefix: Icon(
              a.id == account ? FLucideIcons.circleCheck : FLucideIcons.circle,
            ),
            title: Text(
              '${a.market.label} · ${a.display}（${a.environment}）',
              maxLines: 6,
            ),
            onPress: () => setState(() {
              account = a.id;
              removing = null;
            }),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            mainAxisSize: .min,
            variant: .ghost,
            size: .sm,
            onPress: () => context.push('/accounts'),
            child: const Text('管理渠道账号'),
          ),
        ),
        if (options.isEmpty) const Text('暂无可用账号，请先添加或启用账号。'),
        if (active != null)
          _MatchForm(
            key: ValueKey((target, active.id, active.revision)),
            target: target,
            account: active,
            current: data.current(target, active.market),
            vm: vm,
            busy: state.busy,
            done: () => setState(() => account = null),
          ),
      ];
    });
  }
}

class _MatchForm extends StatefulWidget {
  const _MatchForm({
    super.key,
    required this.target,
    required this.account,
    required this.current,
    required this.vm,
    required this.busy,
    required this.done,
  });
  final AppTarget target;
  final Account account;
  final AppLink? current;
  final AccountsViewModel vm;
  final bool busy;
  final VoidCallback done;
  @override
  State<_MatchForm> createState() => _MatchState();
}

class _MatchState extends State<_MatchForm> {
  Lookup? result;
  StoreApp? candidate;
  String? error;
  bool looking = false;
  final name = TextEditingController();
  late final remoteId = TextEditingController(text: widget.account.scope);

  @override
  void dispose() {
    name.dispose();
    remoteId.dispose();
    super.dispose();
  }

  Future<void> query() async {
    setState(() {
      looking = true;
      result = null;
      candidate = null;
      error = null;
    });
    try {
      final response = await widget.vm.query(
        widget.account,
        widget.target,
        remote: widget.account.online && remoteId.text.trim().isNotEmpty
            ? remoteId.text.trim()
            : null,
      );
      if (!mounted) return;
      setState(() {
        result = response;
        candidate = response.candidates.length == 1
            ? response.candidates.first
            : null;
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is AccountError ? e.message : '账号或标识已变化，请重新选择',
        );
      }
    } finally {
      if (mounted) setState(() => looking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final manual = !a.online;
    final selected = candidate;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (a.online) ...[
            Text('将用 ${a.display} 查询商店应用和当前版本。请核对后再绑定。'),
            FTextField(
              control: .managed(
                controller: remoteId,
                onChange: (_) => setState(() {
                  candidate = null;
                  result = null;
                }),
              ),
              label: const Text('商店应用 ID（选填）'),
              enabled: !looking,
            ),
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: looking ? null : query,
              child: Text(
                looking
                    ? '查询中'
                    : result == null
                    ? '查询真实商店'
                    : '重新查询',
              ),
            ),
            if (error != null)
              Text(error!, style: TextStyle(color: context.theme.colors.error)),
          ],
          if (manual) ...[
            const Text('手动填写后仍需验证。要查询商店，请先开启真实连接。'),
            FTextField(
              control: .managed(controller: name),
              label: const Text('商店应用名称'),
            ),
            FTextField(
              control: .managed(controller: remoteId),
              readOnly: a.scope != null,
              label: Text(a.market.needsId ? '商店应用 ID' : '商店应用 ID（选填）'),
            ),
          ],
          if (manual || selected != null) ...[
            if (widget.current case final AppLink previous)
              Text(
                '将替换账号 #${previous.accountId} 的绑定 · ${previous.remote.name} · ${previous.remote.remoteId}',
              ),
            Text(
              '${a.market.label} · ${a.display}（${a.environment}）\n${widget.target.identity.identifier}',
            ),
            if (selected != null)
              Text('${selected.name} · ${selected.remoteId}'),
            FButton(
              mainAxisSize: .min,
              onPress: widget.busy
                  ? null
                  : () async {
                      final remote =
                          selected ??
                          (
                            identifier: widget.target.identity.identifier,
                            remoteId: remoteId.text.trim(),
                            name: name.text.trim(),
                          );
                      if (await widget.vm.confirm(
                            a,
                            widget.target,
                            remote,
                            result: result,
                            replace: widget.current?.id,
                          ) &&
                          mounted) {
                        widget.done();
                      }
                    },
              child: Text(
                manual
                    ? (widget.current == null ? '保存待验证的绑定' : '替换并等待验证')
                    : widget.current == null
                    ? '确认绑定'
                    : '确认替换绑定',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
