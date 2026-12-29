import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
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
  bool initialized = false, saved = false;
  int? removing;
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
    return AccountPage(publishing ? '选择渠道账号' : '渠道配置', (state, vm) {
      final data = state.data;
      if (library == null) return [const Text('正在读取应用…')];
      final ids = library.identities(appId);
      if (ids.isEmpty) return [const Text('请先在应用详情中登记包标识')];
      if (!initialized) init(data);
      final heading = context.theme.typography.display.lg;
      return [
        SectionHeading(
          library.apps[appId]!,
          action: FButton(
            mainAxisSize: .min,
            variant: .outline,
            onPress: state.busy ? null : () => context.push('/accounts'),
            child: const Text('管理渠道账号'),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          publishing
              ? '本次可临时取消渠道。更换账号并核验成功后，会更新应用的长期配置。'
              : '选择账号并核验后保存。取消勾选不会解绑已有账号。',
        ),
        if (publishing && !state.busy)
          Align(
            alignment: Alignment.centerLeft,
            child: ClearDraft(appId, leave: true),
          ),
        for (final selected in ids)
          Builder(
            builder: (context) {
              final target = (appId: appId, identity: selected);
              final pending = data.waiting.where((p) => p.identity == selected);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 20),
                  Text(
                    '${selected.platform} · ${selected.identifier}',
                    style: heading,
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
                                  if (p.changed)
                                    const Text('凭证已更换，请核对账号与商店应用后再恢复。'),
                                  FButton(
                                    variant: .outline,
                                    mainAxisSize: .min,
                                    size: .sm,
                                    onPress: state.busy
                                        ? null
                                        : () async {
                                            if (await vm.restore(
                                                  p,
                                                  target,
                                                  a,
                                                ) &&
                                                mounted) {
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
                                    child: Text(
                                      p.changed ? '已核对，恢复绑定' : '恢复绑定',
                                    ),
                                  ),
                                ],
                                ForgetBinding(p, key: ValueKey(p)),
                              ],
                            ),
                          );
                        },
                      ),
                  ],

                  const SizedBox(height: 8),
                  for (final m in Market.values.where(
                    (m) => m.platform == selected.platform,
                  ))
                    Builder(
                      builder: (context) {
                        final key = (identity: selected, market: m);
                        final picked = choices[key];
                        final options = data.accounts.where(
                          (a) => a.market == m && (a.usable || a.id == picked),
                        );
                        final old = data.current(target, m);
                        final info = results[key];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (options.isEmpty && picked == null)
                                FItem(
                                  title: Text(m.label),
                                  subtitle: const Text('添加渠道账号'),
                                  suffix: const Icon(FLucideIcons.plus),
                                  onPress: state.busy
                                      ? null
                                      : () => context.push(
                                          '/accounts/new/${m.name}',
                                        ),
                                )
                              else ...[
                                for (final a in options)
                                  FItem(
                                    selected: picked == a.id,
                                    prefix: Icon(
                                      picked == a.id
                                          ? FLucideIcons.squareCheck
                                          : FLucideIcons.square,
                                    ),
                                    title: Text(
                                      '${m.label} · ${a.display}',
                                      maxLines: 5,
                                    ),
                                    subtitle: Text(
                                      !a.usable
                                          ? a.status
                                          : old?.accountId == a.id
                                          ? '${old!.remote.name} · ${old.status}'
                                          : picked == a.id && old != null
                                          ? '将替换原绑定 · ${old.remote.name}'
                                          : '按包标识查询商店应用',
                                      maxLines: 5,
                                    ),
                                    onPress: state.busy
                                        ? null
                                        : () => setState(() {
                                            saved = false;
                                            results.remove(key);
                                            errors.remove(key);
                                            if (picked == a.id) {
                                              choices.remove(key);
                                            } else {
                                              choices[key] = a.id;
                                            }
                                          }),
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
                                if (info != null)
                                  Text(
                                    '核验通过 · ${info.candidates.single.name} · ${info.version}',
                                  ),
                                if (errors[key] case final String message)
                                  Text(
                                    message,
                                    style: TextStyle(
                                      color: context.theme.colors.error,
                                    ),
                                  ),
                                if (!publishing && old != null)
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      FButton(
                                        mainAxisSize: .min,
                                        size: .sm,
                                        variant: .ghost,
                                        onPress: state.busy
                                            ? null
                                            : () async {
                                                if (removing != old.id) {
                                                  setState(
                                                    () => removing = old.id,
                                                  );
                                                  return;
                                                }
                                                if (await vm.unlink(old) &&
                                                    mounted) {
                                                  setState(() {
                                                    removing = null;
                                                    choices.remove(key);
                                                    results.remove(key);
                                                    errors.remove(key);
                                                    saved = false;
                                                  });
                                                }
                                              },
                                        child: Text(
                                          removing == old.id ? '确认解除绑定' : '解绑',
                                        ),
                                      ),
                                      if (removing == old.id)
                                        FButton(
                                          mainAxisSize: .min,
                                          variant: .outline,
                                          onPress: () =>
                                              setState(() => removing = null),
                                          child: const Text('取消'),
                                        ),
                                    ],
                                  ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                ],
              );
            },
          ),
        const FDivider(),
        Text('已选 ${choices.length} 个渠道。确认后授权使用所选账号查询商店，不会上传或提审。'),
        if (saved) const Text('已保存渠道配置'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FButton(
              mainAxisSize: .min,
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
            if (saved)
              FButton(
                mainAxisSize: .min,
                variant: .outline,
                onPress: () => context.pushReplacement('/publish/$appId'),
                child: const Text('发布新版本'),
              ),
          ],
        ),
      ];
    }, onBack: widget.onBack);
  }
}
