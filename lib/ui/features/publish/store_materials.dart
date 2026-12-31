import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/publishing.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
import 'publish_view_model.dart';

String _group(String key) => switch (key) {
  'icon_url' || 'pic_url' => '图标与截图',
  'privacy_source_url' || 'copyright_url' || 'electronic_cert_url' => '隐私与版权',
  'business_username' ||
  'business_email' ||
  'business_mobile' ||
  'customer_contact' => '联系信息',
  'age_level' ||
  'adaptive_equipment' ||
  'adaptive_type' ||
  'test_desc' => '适配与审核',
  localizedNotes => '多语言更新说明',
  _ when isListingImage(key) => '图标与截图',
  _ => '基本信息',
};

class StoreMaterials extends StatelessWidget {
  const StoreMaterials(this.vm, this.row, {super.key});
  final PublishViewModel vm;
  final DraftTarget row;

  @override
  Widget build(BuildContext context) {
    final market = row.market;
    final materials = vm.materials[row];
    String? fallback(String key) =>
        materials?.store[key] ?? materials?.history[key];
    String source(String key) =>
        materials?.store.containsKey(key) == true ? '商店' : '本地历史';
    final tabletOnly =
        (fallback('suitableType') ?? row.extras['suitableType']) == '1';
    final groups = <String, List<MapEntry<String, String>>>{};
    for (final field in market.fieldsForUpdate.entries) {
      (groups[_group(field.key)] ??= []).add(field);
    }
    final muted = context.theme.typography.body.sm.copyWith(
      color: context.theme.colors.mutedForeground,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const FDivider(),
        SectionHeading(
          '商店资料',
          action: FButton(
            variant: .outline,
            size: .sm,
            mainAxisSize: .min,
            prefix: const Icon(FLucideIcons.refreshCw),
            onPress: vm.busy ? null : () => vm.loadMaterials(row),
            child: const Text('刷新商店资料'),
          ),
        ),
        if (materials == null)
          Text('尚未读取商店资料。刷新后可核对已有内容，保留本次填写。', style: muted),
        if (row.action == PublishAction.upload && market != Market.xiaomi)
          Text('仅上传时无需补齐提审资料。', style: muted),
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
                  : (type) => vm.edit(() => row.extras['suitableType'] = type),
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
        FAccordion(
          children: [
            for (final group in groups.entries)
              FAccordionItem(
                initiallyExpanded: true,
                title: Text(
                  group.key,
                  style: context.theme.typography.display.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    if (materials != null &&
                        (group.value.first.key == localizedNotes ||
                            market == Market.honor))
                      for (final e in materials.translations.entries)
                        Text(
                          '${e.key} · 上次更新说明 · ${e.value.isEmpty ? "无" : e.value}',
                          style: muted,
                        ),
                    if (group.value.first.key == 'icon') ...[
                      Text(
                        fallback('icon') == null &&
                                !row.extras.containsKey('icon')
                            ? '预检时将从 APK 提取小米图标，确认预览后才会使用。'
                            : '小米图标 · ${row.extras.containsKey("icon") ? "本次选择" : source("icon")}，请在预检时核对。',
                      ),
                      Text(
                        '图标选用 512×512 PNG。手机截图按顺序选择 3 至 5 张同方向的 1080×1920 或 1920×1080 PNG。平板截图请在小米后台维护。',
                        style: muted,
                      ),
                    ],
                    for (final field in group.value)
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
                        _MaterialText(
                          vm,
                          row,
                          field,
                          fallback(field.key),
                          source(field.key),
                          key: ValueKey((
                            row,
                            field.key,
                            row.extras['languageId'],
                          )),
                        ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _MaterialText extends StatefulWidget {
  const _MaterialText(
    this.vm,
    this.row,
    this.field,
    this.original,
    this.source, {
    super.key,
  });
  final PublishViewModel vm;
  final DraftTarget row;
  final MapEntry<String, String> field;
  final String? original;
  final String source;

  @override
  State<_MaterialText> createState() => _MaterialTextState();
}

class _MaterialTextState extends State<_MaterialText> {
  String? editingText;

  @override
  Widget build(BuildContext context) {
    final _MaterialText(:vm, :row, :field, :original, :source) = widget;
    final id = field.key;
    final manual = row.extras[id];
    final theme = context.theme;
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    final required = row.market.requiresField(id);
    final missing =
        required &&
        manual == null &&
        original == null &&
        vm.materials[row] != null &&
        row.action != PublishAction.upload;
    final label = Text(
      field.value,
      style: theme.typography.body.md.copyWith(fontWeight: .w500),
    );

    Widget action(String name, VoidCallback onPress) => Semantics(
      label: field.value,
      child: FButton(
        variant: .ghost,
        size: .sm,
        mainAxisSize: .min,
        onPress: vm.busy ? null : onPress,
        child: Text(name),
      ),
    );

    if (original != null && manual == null && editingText == null) {
      final controls = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text('沿用$source', style: muted),
          action('修改', () => setState(() => editingText = original)),
        ],
      );
      final value = Text(original, style: theme.typography.body.md);
      return LayoutBuilder(
        builder: (context, size) {
          final scale = MediaQuery.textScalerOf(context);
          if (size.maxWidth < scale.scale(540)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [label, controls],
                ),
                value,
              ],
            );
          }
          return Row(
            spacing: 16,
            children: [
              SizedBox(width: scale.scale(172), child: label),
              Expanded(child: value),
              controls,
            ],
          );
        },
      );
    }

    final initial = editingText ?? manual ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        FTextField(
          readOnly: vm.busy,
          autofocus: editingText != null,
          label: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label,
              if (manual != null)
                Text('本次修改', style: muted)
              else if (required && original == null)
                Text(
                  missing ? '必填 · 待补充' : '提审必填',
                  style: missing
                      ? muted.copyWith(color: theme.colors.error)
                      : muted,
                ),
            ],
          ),
          minLines: id == localizedNotes ? 2 : 1,
          maxLines: id == localizedNotes ? 6 : 3,
          control: .managed(
            initial: TextEditingValue(text: initial),
            onChange: (v) {
              if (v.text == (editingText ?? manual ?? '')) return;
              editingText = v.text;
              final text = v.text.trim();
              vm.edit(() {
                if (text.isEmpty || text == original?.trim()) {
                  row.extras.remove(id);
                } else {
                  row.extras[id] = text;
                }
              }, typing: true);
            },
          ),
        ),
        if (id == 'privacyUrl')
          Text('留空时不提交隐私政策网址。如需修改，请填写完整的 HTTPS 网址。', style: muted),
        if (original != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(child: Text('$source原值  $original', style: muted)),
              action(manual == null ? '取消修改' : '恢复原值', () {
                setState(() => editingText = null);
                if (manual != null) vm.edit(() => row.extras.remove(id));
              }),
            ],
          ),
      ],
    );
  }
}
