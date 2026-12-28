import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/accounts.dart';
import '../../../data/packages.dart';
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
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final a in options)
              OptionButton(
                '${a.market.label} · ${a.display}（${a.environment}）',
                a.id == account,
                () => setState(() {
                  account = a.id;
                  removing = null;
                }),
              ),
            FButton(
              mainAxisSize: .min,
              variant: .ghost,
              size: .sm,
              onPress: () => context.push('/accounts'),
              child: const Text('管理渠道账号'),
            ),
          ],
        ),
        if (options.isEmpty) const Text('暂无可用账号，请先添加或启用账号。'),
        if (active != null)
          _MatchForm(
            key: ValueKey((target, active.id, active.revision)),
            target: target,
            account: active,
            current: data.current(target, active.market, active.demo),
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
  Scenario scenario = Scenario.unique;
  Lookup? result;
  StoreApp? candidate;
  String? error;
  bool looking = false;
  final name = TextEditingController();
  late final remoteId = TextEditingController(text: widget.account.scope);
  @override
  void initState() {
    super.initState();
    if (widget.account.demo) query();
  }

  @override
  void dispose() {
    name.dispose();
    remoteId.dispose();
    super.dispose();
  }

  Future<void> query() async {
    final chosen = scenario;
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
        chosen,
        remote: widget.account.online && remoteId.text.trim().isNotEmpty
            ? remoteId.text.trim()
            : null,
      );
      if (!mounted || scenario != chosen) return;
      setState(() {
        result = response;
        candidate = response.candidates.length == 1 && !response.blocked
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
    final manual = !a.demo && !a.online || result?.scenario == Scenario.empty;
    final selected = candidate;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (a.demo || a.online) ...[
            if (a.demo) ...[
              Text('模拟查询结果', style: context.theme.typography.display.lg),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in Scenario.values)
                    OptionButton(
                      s.label,
                      scenario == s,
                      looking
                          ? null
                          : () => setState(() {
                              scenario = s;
                              result = null;
                              candidate = null;
                              error = null;
                            }),
                    ),
                ],
              ),
            ] else ...[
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
            ],
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: looking ? null : query,
              child: Text(
                looking
                    ? '查询中'
                    : result == null
                    ? a.demo
                          ? '运行模拟验证'
                          : '查询真实商店'
                    : '重新查询',
              ),
            ),
            if (error != null)
              Text(error!, style: TextStyle(color: context.theme.colors.error)),
            if (result case final Lookup lookup) ...[
              if (lookup.blocked)
                Text(switch (lookup.scenario) {
                  Scenario.conflict =>
                    '商店返回 ${lookup.candidates.first.identifier}，与本地标识冲突，无法绑定。',
                  Scenario.denied => '模拟账号权限不足，请更换账号或重试。',
                  _ => '模拟查询超时，原有绑定未更改。请重试。',
                }, style: TextStyle(color: context.theme.colors.error))
              else if (lookup.candidates.length > 1)
                for (final app in lookup.candidates)
                  FItem(
                    title: Text(app.name),
                    subtitle: Text(app.remoteId),
                    prefix: Icon(
                      app == candidate
                          ? FLucideIcons.circleCheck
                          : FLucideIcons.circle,
                    ),
                    onPress: () => setState(() => candidate = app),
                  ),
            ],
          ],
          if (manual) ...[
            Text(a.demo ? '未找到应用，可手动填写。保存后仍需验证。' : '手动填写后仍需验证。要查询商店，请先开启真实连接。'),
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
