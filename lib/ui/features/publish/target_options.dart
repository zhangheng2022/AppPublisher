import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/packages.dart';
import '../../../data/models/publishing.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../../shared/option_button.dart';
import '../../shared/schedule_field.dart';
import '../packages/signature_status.dart';
import 'publish_view_model.dart';

class TargetOptions extends StatefulWidget {
  const TargetOptions(
    this.vm,
    this.row,
    this.notesFocus,
    this.actionFocus, {
    required this.packagesOnly,
    super.key,
  });
  final FocusNode notesFocus, actionFocus;
  final PublishViewModel vm;
  final DraftTarget row;
  final bool packagesOnly;

  @override
  State<TargetOptions> createState() => _TargetOptionsState();
}

class _TargetOptionsState extends State<TargetOptions> {
  bool _materialsOpen = false;

  @override
  Widget build(BuildContext context) {
    final TargetOptions(:vm, :row, :notesFocus, :actionFocus, :packagesOnly) =
        widget;
    final market = row.market;
    final materials = vm.materials[row];
    String? fallback(String key) =>
        materials?.store[key] ?? materials?.history[key];
    final tabletOnly =
        market == Market.xiaomi &&
        (fallback('suitableType') ?? row.extras['suitableType']) == '1';
    String source(String key) =>
        materials?.store.containsKey(key) == true ? '商店' : '本地历史';
    final missing = {
      for (final key in market.fieldsForUpdate.keys)
        if (fallback(key) == null &&
            market.requiresField(key) &&
            !isListingImage(key))
          key,
    };
    Widget textField(String key) => FTextField(
      readOnly: vm.busy,
      key: ValueKey((row.linkId, key)),
      label: Text(
        '${market.fieldsForUpdate[key]}${missing.contains(key)
            ? " · 必填"
            : fallback(key) == null
            ? ""
            : " · ${source(key)}"}',
      ),
      hint: fallback(key),
      maxLines: key == localizedNotes ? 6 : 3,
      control: .managed(
        initial: TextEditingValue(text: row.extras[key] ?? ''),
        onChange: (v) => vm.edit(() {
          if (v.text.trim().isEmpty) {
            row.extras.remove(key);
          } else {
            row.extras[key] = v.text.trim();
          }
        }, typing: true),
      ),
    );
    final options = row.candidates(vm.library, vm.appId);
    final theme = context.theme;
    final manual = market.liveManual;
    final upload = row.action == PublishAction.upload;
    void mode(bool dual) => vm.edit(() {
      row.packageOverride = true;
      if (row.dual == dual) return;
      row.dual = dual;
      row.suggest(vm.library, vm.appId);
    });
    void action(PublishAction a) => vm.edit(() {
      row.action = a;
      row.actionOverride = true;
    });
    final label = theme.typography.body.md.copyWith(fontWeight: .w600);
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final packages = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (market.liveDual)
          RadioOptions<bool>(
            value: row.dual,
            options: const {false: '单包', true: '32 位 + 64 位双包'},
            onChange: vm.busy ? null : mode,
          ),
        if (options.isEmpty) const Text('没有可用的安装包，请重新导入。'),
        for (final (index, hash) in row.hashes.indexed) ...[
          Text(
            row.dual ? (index == 0 ? '选择 32 位包' : '选择 64 位包') : '安装包',
            style: label,
          ),
          if (options.isNotEmpty &&
              hash != null &&
              !options.any((p) => p.hash == hash))
            errorAlert('原副本不可用，请恢复或重新选择'),
          if (row.dual && !options.any((p) => matches(p, index)))
            const Text('没有匹配架构的 APK'),
          for (final p in options.where((p) => matches(p, index)))
            FRadio(
              key: ValueKey((index, p.hash)),
              enabled: !vm.busy,
              value: hash == p.hash,
              label: Text(p.filename, style: label),
              description: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    '${p.info.version} (${p.info.build}) · ${p.info.apkKind?.label ?? "IPA"} · ${fileSize(p.size)}',
                    maxLines: 3,
                  ),
                  SignatureStatus(p.info.signature, dual: row.dual),
                  Text('SHA-256 ${p.hash.substring(0, 12)}…', maxLines: 2),
                ],
              ),
              onChange: (_) => vm.edit(() {
                row.packageOverride = true;
                if (index == 0) {
                  row.first = p.hash;
                } else {
                  row.second = p.hash;
                }
              }),
            ),
        ],
      ],
    );
    final modes = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text('发布方式', style: label),
        Focus(
          focusNode: actionFocus,
          canRequestFocus: false,
          child: RadioOptions<PublishAction>(
            value: upload ? PublishAction.upload : PublishAction.review,
            options: const {
              PublishAction.upload: '仅上传',
              PublishAction.review: '上传并提审',
            },
            onChange: vm.busy
                ? null
                : (next) => action(
                    manual && next == PublishAction.review
                        ? PublishAction.manual
                        : next,
                  ),
          ),
        ),
        if (upload)
          Text(
            market == Market.xiaomi
                ? '小米上传后会自动提审。请选择提审或移出本次发布。'
                : '仅上传安装包，不提交审核。',
            style: muted,
          )
        else ...[
          ReleaseOptions(
            manual: manual,
            value: row.action,
            onChange: vm.busy ? null : action,
          ),
          if (row.action == PublishAction.scheduled)
            ScheduleField(
              row.extras,
              vm.busy ? null : (edit) => vm.edit(edit, typing: true),
              key: ValueKey(row.linkId),
            ),
          if (!manual && row.action == PublishAction.review)
            const Text('请确认上架方式。'),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (packagesOnly) ...[
          packages,
          if (row.packageOverride)
            OptionButton(
              '恢复跟随共用包',
              false,
              () => vm.edit(() {
                final shared = vm.draft.rows
                    .where(
                      (r) =>
                          r.identity == row.identity &&
                          !r.packageOverride &&
                          (!r.dual || market.liveDual),
                    )
                    .firstOrNull;
                row
                  ..packageOverride = false
                  ..dual = shared?.dual ?? false
                  ..first = shared?.first
                  ..second = shared?.second;
              }),
            ),
        ] else ...[
          modes,
          if (row.actionOverride)
            OptionButton(
              '恢复跟随统一方式',
              false,
              () => vm.edit(() {
                row
                  ..actionOverride = false
                  ..action =
                      vm.draft.rows
                          .where((r) => !r.actionOverride && r != row)
                          .firstOrNull
                          ?.action ??
                      PublishAction.upload;
              }),
            ),
          FDivider(
            style: .delta(
              padding: .value(const EdgeInsets.symmetric(vertical: 6)),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(row.notes == null ? '使用通用说明' : '独立更新说明', style: muted),
                  OptionButton(
                    row.notes == null ? '单独编辑' : '改用通用说明',
                    false,
                    () => vm.edit(
                      () =>
                          row.notes = row.notes == null ? vm.draft.notes : null,
                    ),
                  ),
                ],
              ),
              FButton(
                variant: .ghost,
                size: .sm,
                mainAxisSize: .min,
                prefix: const Icon(FLucideIcons.minus),
                onPress: vm.draft.rows.length < 2 ? null : () => vm.remove(row),
                child: const Text('移出本次发布'),
              ),
            ],
          ),
          if (row.notes != null)
            FTextField(
              readOnly: vm.busy,
              focusNode: notesFocus,
              control: .managed(
                initial: TextEditingValue(text: row.notes!),
                onChange: (v) {
                  if (v.text != row.notes) {
                    vm.edit(() => row.notes = v.text, typing: true);
                  }
                },
              ),
              minLines: 2,
              maxLines: 5,
              hint: '填写此目标的更新说明',
            ),
          if (market == Market.xiaomi) ...[
            if (fallback('suitableType') case final String type) ...[
              Text('小米设备范围 · ${xiaomiDevices[type]}（沿用商店）'),
              if (row.extras.containsKey('suitableType'))
                OptionButton(
                  '清除手选范围，沿用商店',
                  false,
                  vm.busy
                      ? null
                      : () => vm.edit(() => row.extras.remove('suitableType')),
                ),
            ] else ...[
              const Text('请核对小米后台的设备范围'),
              RadioOptions<String>(
                value: row.extras['suitableType'],
                options: xiaomiDevices,
                onChange: vm.busy
                    ? null
                    : (type) =>
                          vm.edit(() => row.extras['suitableType'] = type),
              ),
            ],
          ],
          if (market == Market.honor) ...[
            if (materials == null || materials.translations.isEmpty)
              OptionButton(
                '读取荣耀语言',
                false,
                vm.busy ? null : () => vm.loadMaterials(row),
              )
            else ...[
              const Text('荣耀更新语言'),
              RadioOptions<String>(
                value: row.extras['languageId'] ?? fallback('languageId'),
                options: {
                  for (final code in materials.translations.keys) code: code,
                },
                onChange: vm.busy || vm.hasHonorText(row)
                    ? null
                    : (code) => vm.selectHonorLanguage(row, code),
              ),
              if (vm.hasHonorText(row) &&
                  (materials.translations.length > 1 ||
                      row.extras['languageId'] != null &&
                          !materials.translations.containsKey(
                            row.extras['languageId'],
                          )))
                const Text('切换语言前，请先备份并清空手填的应用简介和一句话简介。'),
            ],
          ],
          if (market.fieldsForUpdate.isNotEmpty) ...[
            if (market == Market.xiaomi)
              Text(
                fallback('icon') == null && !row.extras.containsKey('icon')
                    ? '预检时将从 APK 提取小米图标，确认预览后才会使用。'
                    : '小米图标 · ${row.extras.containsKey("icon") ? "本次选择" : source("icon")}，请在预检时核对。',
              ),
            for (final key in missing) textField(key),
            FAccordion(
              control: .lifted(
                expanded: (_) => _materialsOpen,
                onChange: (_, open) => setState(() => _materialsOpen = open),
              ),
              children: [
                FAccordionItem(
                  title: const Text('商店资料与修改'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      if (market == Market.xiaomi)
                        const Text('隐私政策网址留空时不提交该字段。如需修改，请填写完整的 HTTPS 网址。')
                      else
                        const Text('留空优先沿用商店资料，缺失时复用本地确认记录。勿填写密钥或密码。'),
                      OptionButton(
                        '刷新商店资料',
                        false,
                        vm.busy ? null : () => vm.loadMaterials(row),
                      ),
                      if (materials != null)
                        for (final e in materials.translations.entries)
                          Text(
                            '${e.key} · 上次更新说明 · ${e.value.isEmpty ? "无" : e.value}',
                          ),
                      if (market == Market.xiaomi)
                        const Text(
                          '可选用 512×512 PNG 图标。普通截图仅用于手机，平板截图请在小米后台维护。更换普通截图时，按顺序选择 3 至 5 张同方向的 1080×1920 或 1920×1080 PNG。',
                        ),
                      for (final field in market.fieldsForUpdate.entries.where(
                        (e) => !missing.contains(e.key),
                      ))
                        if (isListingImage(field.key))
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OptionButton(
                                row.extras.containsKey(field.key)
                                    ? '更换已选 PNG ${field.key == "icon" ? "图标" : field.value}'
                                    : '选择 PNG ${field.key == "icon" ? "图标" : field.value}',
                                false,
                                vm.busy ||
                                        tabletOnly &&
                                            screenshots.containsKey(field.key)
                                    ? null
                                    : () => vm.image(row, field.key),
                              ),
                              if (row.extras.containsKey(field.key))
                                OptionButton(
                                  field.key == 'icon'
                                      ? '移除图标'
                                      : '移除${field.value}',
                                  false,
                                  vm.busy
                                      ? null
                                      : () => vm.edit(
                                          () => row.extras.remove(field.key),
                                        ),
                                ),
                            ],
                          )
                        else
                          textField(field.key),
                    ],
                  ),
                ),
              ],
            ),
          ],
          if (!upload)
            Text(
              '真实提审 · ${(row.notes ?? vm.draft.notes).runes.length} / ${market.noteLimit} 字符',
            ),
        ],
      ],
    );
  }

  bool matches(LocalPackage p, int index) =>
      !widget.row.dual ||
      p.info.apkKind == (index == 0 ? ApkKind.arm32 : ApkKind.arm64);
}
