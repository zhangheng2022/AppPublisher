part of 'publish_page.dart';

class _BatchPanel extends StatefulWidget {
  const _BatchPanel(this.vm, this.incoming, this.bind, {super.key});
  final PublishViewModel vm;
  final String? incoming;
  final ValueChanged<String?> bind;

  @override
  State<_BatchPanel> createState() => _BatchPanelState();
}

class _BatchPanelState extends State<_BatchPanel> {
  PublishViewModel get vm => widget.vm;
  late bool open = widget.incoming != null;
  late String? first = widget.incoming;
  String? second;
  bool dual = false;
  late Identity? group = first == null
      ? null
      : vm.library.find(first!)?.info.identity;
  bool warn = false;

  bool get pending => selected.isNotEmpty;
  bool applied = false;
  bool get unapplied =>
      pending || (!applied && widget.incoming != null && first != null);
  void showPending() {
    setState(() {
      warn = true;
      open = true;
    });
    Scrollable.ensureVisible(context, alignment: 0);
  }

  PublishAction? action;
  final selected = <int>{}, packages = <int>{}, actions = <int>{};
  List<String> result = [];

  void reset(Identity? identity) {
    group = identity;
    selected.clear();
    warn = false;
    packages.clear();
    actions.clear();
    first = second = null;
    dual = false;
    action = null;
    result = [];
  }

  void toggle(Set<int> ids, int id) {
    if (!ids.add(id)) ids.remove(id);
    result = [];
  }

  @override
  Widget build(BuildContext context) {
    final files = vm.library
        .forApp(vm.appId)
        .where((p) => p.cached && !p.info.signature.status.blocked)
        .toList();
    final links = vm.accounts.links.where(
      (l) => l.target.appId == vm.appId && l.live == vm.draft.live,
    );
    final ids = {
      ...files.map((p) => p.info.identity),
      ...links.map((l) => l.target.identity),
    };
    if (ids.isEmpty && first == null) return const SizedBox.shrink();
    final picked = files.where((p) => p.hash == first).firstOrNull;
    final id = group ?? picked?.info.identity ?? ids.firstOrNull;
    final choices = files.where((p) => p.info.identity == id);
    final targets = links.where((l) => l.target.identity == id);
    final eligible = {
      for (final l in targets)
        if (vm.accounts.find(l.accountId) case final a?
            when a.usable && l.matched && (a.demo || a.online))
          l.id,
    };
    final checked = selected.intersection(eligible);
    final all = checked.length == eligible.length && checked.isNotEmpty;
    final valid =
        (!dual || first != null && second != null) &&
        (first == null || choices.any((p) => p.hash == first)) &&
        (second == null || choices.any((p) => p.hash == second));
    final theme = context.theme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          FItem(
            prefix: const Icon(FLucideIcons.layers),
            title: const Text('批量配置'),
            subtitle: Text(open ? '勾选渠道，应用后写入草稿' : '批量选包、渠道和发布方式'),
            suffix: Icon(
              open ? FLucideIcons.chevronUp : FLucideIcons.chevronDown,
            ),
            onPress: () => setState(() => open = !open),
          ),
          if (open) ...[
            if (warn && unapplied)
              Align(
                alignment: Alignment.centerLeft,
                child: OptionButton(
                  '放弃本次批量修改',
                  false,
                  () => setState(() {
                    reset(group);
                    applied = true;
                  }),
                ),
              ),
            if (warn && unapplied)
              Text(
                '请先应用或放弃本次修改，再预检。',
                style: TextStyle(color: theme.colors.error),
              ),
            if (ids.length > 1)
              for (final key in ids)
                FItem(
                  prefix: Icon(
                    id == key ? FLucideIcons.circleCheck : FLucideIcons.circle,
                  ),
                  title: Text(
                    '${key.platform} · ${key.identifier}',
                    maxLines: 8,
                  ),
                  onPress: () => setState(() {
                    if (id != key) reset(key);
                  }),
                ),
            if (ids.length == 1)
              Text(
                '${ids.single.platform} · ${ids.single.identifier}',
                style: theme.typography.body.md,
              ),
            if (!valid && (!dual || first != null && second != null))
              const Text('所选安装包不可用，请重新导入或选包。'),
            if (id != null)
              LayoutBuilder(
                builder: (context, size) {
                  final settings = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Text(
                        '安装包',
                        style: theme.typography.body.md.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),

                      if (picked != null && picked.info.identity == id)
                        Text(
                          '已选 · ${picked.filename} · ${picked.info.version} (${picked.info.build})',
                          style: theme.typography.body.sm,
                        ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          OptionButton(
                            '不换包',
                            first == null && !dual,
                            () => setState(() {
                              first = second = null;
                              dual = false;
                              packages.clear();
                              result = [];
                            }),
                          ),
                          if (id.platform == 'Android')
                            OptionButton(
                              dual ? '改用单包' : '组合双包',
                              dual,
                              () => setState(() {
                                dual = !dual;
                                second = null;
                                if (dual &&
                                    picked?.info.apkKind == ApkKind.arm64) {
                                  second = first;
                                  first = null;
                                }
                                if (dual &&
                                    picked?.info.apkKind != ApkKind.arm32) {
                                  first = null;
                                }
                                packages.clear();
                                result = [];
                              }),
                            ),
                        ],
                      ),
                      if (dual && (first == null || second == null))
                        const Text('请选择同版本的 32 位和 64 位包。'),
                      for (final p in choices)
                        if (!dual ||
                            p.info.apkKind == ApkKind.arm32 ||
                            p.info.apkKind == ApkKind.arm64)
                          FItem(
                            prefix: Icon(
                              first == p.hash || second == p.hash
                                  ? FLucideIcons.circleCheck
                                  : FLucideIcons.circle,
                            ),
                            title: Text(p.filename, maxLines: 12),
                            subtitle: Text(
                              '${p.info.version} (${p.info.build}) · ${p.info.apkKind?.label ?? "IPA"} · ${p.hash.substring(0, 12)}',
                            ),
                            onPress: () => setState(() {
                              if (dual && p.info.apkKind == ApkKind.arm64) {
                                second = p.hash;
                              } else {
                                first = p.hash;
                              }
                              packages.clear();
                              result = [];
                            }),
                          ),
                      Text(
                        '发布方式',
                        style: theme.typography.body.md.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final entry in <PublishAction?, String>{
                            null: '保持原方式',
                            PublishAction.upload: '仅上传',
                            PublishAction.manual: '提审 · 手动上架',
                            PublishAction.automatic: '提审 · 自动上架',
                          }.entries)
                            OptionButton(
                              entry.value,
                              entry.key == action,
                              () => setState(() {
                                action = entry.key;
                                actions.clear();
                                result = [];
                              }),
                            ),
                        ],
                      ),
                      if (action == null || first == null)
                        Text(
                          [
                            if (action == null) '新选渠道默认仅上传',
                            if (first == null) '新选渠道自动匹配安装包',
                          ].join(' · '),
                          style: theme.typography.body.sm,
                        ),
                    ],
                  );
                  final channels = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        runSpacing: 6,
                        children: [
                          Text(
                            '渠道 · 已勾选 ${checked.length} / ${eligible.length}',
                            style: theme.typography.body.md.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (eligible.isNotEmpty)
                            OptionButton(
                              all ? '取消全选' : '全选渠道',
                              false,
                              () => setState(() {
                                selected.clear();
                                if (!all) selected.addAll(eligible);
                                actions.clear();
                                packages.clear();
                                result = [];
                              }),
                            ),
                          if (eligible.isEmpty)
                            OptionButton(
                              '绑定渠道',
                              false,
                              () => widget.bind(
                                first ?? choices.firstOrNull?.hash,
                              ),
                            ),
                        ],
                      ),
                      if (eligible.isEmpty) const Text('绑定渠道后即可继续。'),
                      for (final link in targets)
                        if (vm.accounts.find(link.accountId) case final a?)
                          ...target(link, a, eligible.contains(link.id)),
                      if (eligible.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FButton(
                            mainAxisSize: .min,
                            onPress: !valid || checked.isEmpty
                                ? null
                                : () {
                                    final messages = vm.applyGroup(
                                      identity: id,
                                      selected: checked,
                                      hashes: [?first, ?second],
                                      action: action,
                                      followPackage: packages,
                                      followAction: actions,
                                    );
                                    setState(() {
                                      actions.clear();
                                      packages.clear();
                                      selected.clear();
                                      warn = false;
                                      applied = true;
                                      result = messages;
                                    });
                                  },
                            child: const Text('应用到所选渠道'),
                          ),
                        ),
                      for (final message in result)
                        Text(message, style: theme.typography.body.sm),
                    ],
                  );
                  return size.maxWidth >= 700
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 32,
                          children: [
                            Expanded(child: settings),
                            Expanded(child: channels),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 18,
                          children: [settings, channels],
                        );
                },
              ),
            const SizedBox(height: 4),
            DecoratedBox(
              decoration: BoxDecoration(color: theme.colors.border),
              child: const SizedBox(height: 1),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> target(AppLink link, Account a, bool enabled) {
    final id = link.id;
    final row = vm.draft.rows.where((r) => r.linkId == id).firstOrNull;
    final checked = selected.contains(id) && enabled;
    return [
      FItem(
        prefix: Icon(
          !enabled
              ? FLucideIcons.lock
              : checked
              ? FLucideIcons.squareCheck
              : FLucideIcons.square,
        ),
        title: Text('${a.market.label} · ${a.display}', maxLines: 4),
        subtitle: Text(
          !enabled
              ? (!a.usable ? a.status : link.status)
              : row == null
              ? '未加入草稿'
              : '草稿 · ${row.action.label}',
          maxLines: 4,
        ),
        onPress: !enabled
            ? null
            : () => setState(() {
                toggle(selected, id);
                packages.remove(id);
                actions.remove(id);
              }),
      ),
      if (checked && row != null) ...[
        if (row.packageOverride && first != null)
          follow(
            '安装包',
            packages,
            id,
            [
              ?first,
              ?second,
            ].map((h) => vm.library.find(h)?.filename ?? '不可用').join(' + '),
          ),
        if (row.actionOverride && action != null)
          follow('发布方式', actions, id, action!.label),
      ],
    ];
  }

  Widget follow(String label, Set<int> ids, int id, String value) => FItem(
    prefix: Icon(
      ids.contains(id) ? FLucideIcons.squareCheck : FLucideIcons.square,
    ),
    title: Text('$label · 改用批量设置'),
    subtitle: Text(
      ids.contains(id) ? '应用后改为 $value' : '未勾选时保留单独设置。勾选后改为 $value',
      maxLines: 12,
    ),
    onPress: () => setState(() => toggle(ids, id)),
  );
}
