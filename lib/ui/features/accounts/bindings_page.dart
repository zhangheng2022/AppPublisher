import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/packages.dart';
import '../../shared/sections.dart';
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
      final theme = context.theme;
      final heading = theme.typography.display.lg.copyWith(fontWeight: .w600);
      final icon = library!
          .forApp(appId)
          .where((p) => p.info.identity == selected)
          .map((p) => p.info.icon)
          .nonNulls
          .firstOrNull;
      const fallback = Icon(FLucideIcons.package, size: 22);
      final manage = FButton(
        mainAxisSize: .min,
        variant: options.isEmpty ? .primary : .outline,
        prefix: const Icon(FLucideIcons.userRoundCog),
        onPress: () => context.push('/accounts'),
        child: const Text('管理渠道账号'),
      );
      return [
        FCard(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DetailRow(
                  icon: icon == null
                      ? fallback
                      : Image.memory(
                          icon,
                          width: 40,
                          height: 40,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                  title: library.apps[appId]!,
                  description: ids.length == 1
                      ? '${selected.platform}  ·  ${selected.identifier}'
                      : '选择要绑定的包标识',
                  action: FBadge(
                    variant: .secondary,
                    child: Text(
                      links.isEmpty ? '未绑定渠道' : '已绑定 ${links.length} 个渠道',
                    ),
                  ),
                ),
                if (ids.length > 1) ...[
                  const FDivider(),
                  for (final id in ids)
                    FItem(
                      selected: id == selected,
                      title: Text(id.identifier, maxLines: 6),
                      subtitle: Text(id.platform),
                      prefix: Icon(
                        id == selected
                            ? FLucideIcons.circleCheck
                            : FLucideIcons.circle,
                      ),
                      onPress: () => setState(() {
                        identity = id;
                        account = null;
                        removing = null;
                      }),
                    ),
                ],
              ],
            ),
          ),
        ),
        if (pending.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('待恢复绑定 · ${pending.length}', style: heading),
          const SizedBox(height: 10),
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
                    spacing: 8,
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
        if (links.isNotEmpty) ...[
          const SizedBox(height: 24),
          SectionHeading('当前绑定 · ${links.length}'),
          const SizedBox(height: 8),
        ],
        for (final link in links)
          Builder(
            builder: (context) {
              final a = data.find(link.accountId)!;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FItem(
                    prefix: Icon(
                      link.matched
                          ? FLucideIcons.circleCheck
                          : FLucideIcons.circleAlert,
                    ),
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
                      runSpacing: 8,
                      children: [
                        FButton(
                          mainAxisSize: .min,
                          variant: .destructive,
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
                          variant: .outline,
                          onPress: () => setState(() => removing = null),
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        if (options.isEmpty)
          BindingEmptyState(
            icon: FLucideIcons.keyRound,
            title: '暂无可用的 ${selected.platform} 账号',
            description: '请先添加或启用对应平台的渠道账号，再返回这里绑定。',
            action: manage,
          )
        else ...[
          const SizedBox(height: 24),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              Text('选择渠道账号', style: heading),
              manage,
            ],
          ),
          const SizedBox(height: 10),
          for (final a in options)
            FItem(
              selected: a.id == account,
              prefix: Icon(
                a.id == account
                    ? FLucideIcons.circleCheck
                    : FLucideIcons.circle,
              ),
              title: Text(
                '${a.market.label} · ${a.display}（${a.environment}）',
                maxLines: 6,
              ),
              subtitle: Text(a.online ? '查询商店并核验应用' : '手动填写，保存后仍需核验'),
              onPress: () => setState(() {
                account = a.id;
                removing = null;
              }),
            ),
        ],
        if (active != null)
          TaskPanel(
            children: [
              _MatchForm(
                key: ValueKey((target, active.id, active.revision)),
                target: target,
                account: active,
                current: data.current(target, active.market),
                vm: vm,
                busy: state.busy,
                done: () => setState(() => account = null),
              ),
            ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        SectionHeading(manual ? '填写商店资料' : '核验商店应用'),
        if (a.online) ...[
          Text(
            a.market.needsId
                ? '将用 ${a.display} 查询商店应用和当前版本。请核对后再绑定。'
                : '将用 ${a.display} 按包名查询应用和当前版本，无需填写应用 ID。',
          ),
          if (a.market.needsId)
            FTextField(
              control: .managed(
                controller: remoteId,
                onChange: (_) => setState(() {
                  candidate = null;
                  result = null;
                  error = null;
                }),
              ),
              label: Text(
                a.market == Market.apple
                    ? '数字 Apple ID（选填，留空按 Bundle ID 查询）'
                    : '商店应用 ID（选填）',
              ),
              enabled: !looking,
            ),
          FButton(
            mainAxisSize: .min,
            variant: result == null ? .primary : .outline,
            prefix: const Icon(FLucideIcons.search),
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
          if (selected != null) Text('${selected.name} · ${selected.remoteId}'),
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
    );
  }
}
