import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/packages.dart';
import '../../shared/feedback.dart';
import '../../shared/sections.dart';
import '../../../data/models/publishing.dart';
import '../packages/library_view_model.dart';
import '../publish/clear_draft.dart';
import 'accounts_page.dart';
import 'accounts_view_model.dart';

class BindingsPage extends ConsumerStatefulWidget {
  const BindingsPage(
    this.appId, {
    this.draft,
    this.onVerified,
    this.automatic = false,
    this.onBack,
    super.key,
  });
  final int appId;
  final PublishDraft? draft;
  final bool automatic;
  final VoidCallback? onBack;
  final void Function(List<AppLink>, Map<Channel, Lookup>)? onVerified;
  @override
  ConsumerState<BindingsPage> createState() => _BindingsState();
}

class _BindingsState extends ConsumerState<BindingsPage> {
  final choices = <Channel, int>{};
  final results = <Channel, Lookup>{};
  final errors = <Channel, String>{};
  bool initialized = false, saved = false, adding = false;
  bool get publishing => widget.onVerified != null;

  void init(Accounts data) {
    initialized = true;
    final rows = widget.draft?.rows;
    if (rows != null && rows.isNotEmpty) {
      for (final row in rows) {
        choices[(identity: row.identity, market: row.market)] = row.accountId;
      }
    } else {
      for (final link in data.links.where(
        (l) => l.target.appId == widget.appId,
      )) {
        final account = data.find(link.accountId)!;
        choices[(identity: link.target.identity, market: account.market)] =
            account.id;
      }
    }
    if (widget.automatic && choices.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true) verify(false);
      });
    }
  }

  Future<void> verify(bool authorize) async {
    final current = ref.read(accountsProvider).requireValue;
    if (current.busy || choices.isEmpty) return;
    final selection = <Channel, Account>{};
    setState(() {
      saved = false;
      errors.clear();
      results.clear();
      for (final e in choices.entries) {
        final a = current.data.find(e.value);
        if (a == null || !a.usable) {
          errors[e.key] = a?.status ?? '原账号已删除，请更换或移出';
          continue;
        }
        final old = current.data.current((
          appId: widget.appId,
          identity: e.key.identity,
        ), a.market);
        final row = widget.draft?.rows
            .where(
              (r) => r.identity == e.key.identity && r.market == e.key.market,
            )
            .firstOrNull;
        if (!authorize &&
            (!a.online ||
                old == null ||
                !old.matched ||
                old.accountId != a.id ||
                row != null &&
                    (row.accountRevision != a.revision ||
                        row.linkId != old.id ||
                        row.remoteId != old.remote.remoteId))) {
          errors[e.key] = '请确认账号并重新核验';
        }
        selection[e.key] = a;
      }
    });
    if (errors.isNotEmpty) return;
    final ok = await ref
        .read(accountsProvider.notifier)
        .verify(
          widget.appId,
          selection,
          authorize: authorize,
          results: results,
          errors: errors,
        );
    if (!mounted || !ok) return;
    final data = ref.read(accountsProvider).requireValue.data;
    final links = [
      for (final key in choices.keys)
        data.current((
          appId: widget.appId,
          identity: key.identity,
        ), key.market)!,
    ];
    if (publishing) {
      widget.onVerified!(links, results);
    } else {
      setState(() => saved = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider).value?.library;
    final appId = widget.appId;
    return AccountPage(
      publishing ? '选择渠道账号' : '渠道配置',
      (state, vm) {
        final data = state.data;
        if (library == null) return [const LocalDataStatus('正在读取应用…')];
        final ids = library.identities(appId);
        if (ids.isEmpty) return [const Text('请先在应用详情中登记包标识')];
        if (!initialized) init(data);
        final theme = context.theme;
        final muted = theme.typography.body.sm.copyWith(
          color: theme.colors.mutedForeground,
        );
        final markets = Market.values.where(
          (m) => ids.any((id) => id.platform == m.platform),
        );
        final empty = !data.accounts.any(
          (a) => a.usable && markets.contains(a.market),
        );
        final clear = publishing && !state.busy
            ? ClearDraft(appId, leave: true)
            : null;
        return [
          SectionHeading(
            library.apps[appId]!,
            action: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  mainAxisSize: .min,
                  size: .sm,
                  variant: .ghost,
                  onPress: state.busy ? null : () => context.push('/accounts'),
                  child: const Text('管理渠道账号'),
                ),
                if (!empty)
                  FButton(
                    mainAxisSize: .min,
                    size: .sm,
                    variant: .outline,
                    prefix: Icon(adding ? FLucideIcons.x : FLucideIcons.plus),
                    onPress: state.busy
                        ? null
                        : () => setState(() => adding = !adding),
                    child: Text(adding ? '取消添加' : '添加账号'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            empty
                ? '暂无可用账号，请先选择渠道添加账号。'
                : publishing
                ? '每个渠道选一个账号。更换账号并核验成功后会更新长期配置，取消勾选只影响本次发布。'
                : '选择账号并核验后保存。取消勾选不会解绑已有账号。',
            style: muted,
          ),
          if (empty || adding) ...[
            const SizedBox(height: 12),
            marketButtons(
              context,
              markets,
              state.busy,
              () => setState(() => adding = false),
            ),
          ],
          if (!empty ||
              choices.isNotEmpty ||
              data.waiting.any((p) => ids.contains(p.identity))) ...[
            const SizedBox(height: 18),
            PlatformPanels(
              children: [for (final id in ids) _platform(id, state, vm)],
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 10,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      saved ? '已保存渠道配置' : '已选 ${choices.length} 个渠道',
                      style: theme.typography.body.md.copyWith(
                        fontWeight: .w600,
                      ),
                    ),
                    Text('确认后授权所选账号按包标识查询商店应用，不会上传或提审。', style: muted),
                  ],
                ),
                SizedBox(
                  width: publishing ? double.infinity : null,
                  child: Wrap(
                    alignment: clear == null ? .end : .spaceBetween,
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ?clear,
                      FTooltip(
                        tipBuilder: (_, _) =>
                            const Text('按包标识查询商店，核验通过后保存渠道配置。'),
                        child: FButton(
                          mainAxisSize: .min,
                          prefix: state.busy
                              ? const Icon(FLucideIcons.hourglass)
                              : null,
                          variant: saved
                              ? .outline
                              : choices.isEmpty
                              ? .secondary
                              : .primary,
                          onPress: choices.isEmpty || state.busy
                              ? null
                              : () => verify(true),
                          child: Text(
                            state.busy
                                ? '正在核验…'
                                : errors.isNotEmpty
                                ? '重新核验'
                                : '确认并核验',
                          ),
                        ),
                      ),
                      if (saved)
                        FButton(
                          mainAxisSize: .min,
                          onPress: state.busy
                              ? null
                              : () =>
                                    context.pushReplacement('/publish/$appId'),
                          child: const Text('发布新版本'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ] else if (clear != null)
            Align(alignment: Alignment.centerLeft, child: clear),
        ];
      },
      onBack: widget.onBack,
      maxWidth: 1056,
    );
  }

  Widget _platform(
    Identity selected,
    AccountState state,
    AccountsViewModel vm,
  ) {
    final data = state.data;
    final target = (appId: widget.appId, identity: selected);
    final pending = data.waiting.where((p) => p.identity == selected);
    final theme = context.theme;
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final channels = <Widget>[];
    for (final m in Market.values.where(
      (m) => m.platform == selected.platform,
    )) {
      final key = (identity: selected, market: m);
      final picked = choices[key];
      final old = data.current(target, m);
      final options = data.accounts.where(
        (a) =>
            a.market == m &&
            (a.usable || a.id == picked || a.id == old?.accountId),
      );
      final info = results[key];
      channels.addAll([
        for (final a in options)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            child: FCheckbox(
              key: ValueKey((key, a.id)),
              value: picked == a.id,
              enabled: !state.busy && (a.usable || picked == a.id),
              label: Text(
                '${m.label} · ${a.display}',
                maxLines: 5,
                style: theme.typography.body.md.copyWith(fontWeight: .w600),
              ),
              description: !a.usable
                  ? Text(a.status)
                  : old?.accountId == a.id
                  ? Text('${old!.remote.name} · ${old.status}', maxLines: 5)
                  : picked == a.id && old != null
                  ? Text('将替换原绑定 · ${old.remote.name}', maxLines: 5)
                  : null,
              onChange: (checked) => setState(() {
                saved = false;
                results.remove(key);
                errors.remove(key);
                if (!checked) {
                  choices.remove(key);
                } else {
                  choices[key] = a.id;
                }
              }),
            ),
          ),
        if (picked != null && data.find(picked) == null)
          FButton(
            variant: .outline,
            onPress: state.busy
                ? null
                : () => setState(() {
                    choices.remove(key);
                    errors.remove(key);
                  }),
            child: Text('移出已删除的${m.label}账号'),
          ),
        if (info != null) ...[
          Text('核验通过 · ${info.candidates.single.name} · ${info.online}'),
          Text(
            info.diagnosis,
            style: theme.typography.body.sm.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
        ],
        if (errors[key] case final String message) errorAlert(message),
        if (!publishing && old != null)
          Align(
            alignment: Alignment.centerLeft,
            child: FButton(
              mainAxisSize: .min,
              size: .sm,
              variant: .ghost,
              onPress: state.busy
                  ? null
                  : () async {
                      if (!await confirmAction(
                            context,
                            '解除绑定',
                            '解除 ${m.label}「${old.remote.name}」与当前账号的绑定？',
                          ) ||
                          !mounted) {
                        return;
                      }
                      if (await vm.unlink(old) && mounted) {
                        showNotice(context, '已解除${m.label}绑定');
                        setState(() {
                          choices.remove(key);
                          results.remove(key);
                          errors.remove(key);
                          saved = false;
                        });
                      }
                    },
              child: const Text('解绑'),
            ),
          ),
      ]);
    }
    return TaskPanel(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            SectionHeading(selected.platform),
            Text(selected.identifier, style: muted),
          ],
        ),
        if (pending.isNotEmpty) ...[
          Text('待恢复绑定 · ${pending.length}'),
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
                              : () async {
                                  if (await vm.restore(p, target, a) &&
                                      mounted) {
                                    showNotice(this.context, '已恢复绑定，请重新核验');
                                    setState(
                                      () =>
                                          choices[(
                                                identity: selected,
                                                market: a.market,
                                              )] =
                                              a.id,
                                    );
                                  }
                                },
                          child: Text(p.changed ? '已核对，恢复绑定' : '恢复绑定'),
                        ),
                      ],
                      ForgetBinding(p, key: ValueKey(p)),
                    ],
                  ),
                );
              },
            ),
        ],
        if (channels.isEmpty && pending.isEmpty) Text('暂无可用账号', style: muted),
        ...channels,
      ],
    );
  }
}
