import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/repositories/publishing/publish_repository.dart';
import '../../../data/models/accounts.dart';
import '../../../data/models/publishing.dart';
import '../../shared/feedback.dart';
import '../../shared/sections.dart';
import '../packages/signature_status.dart';
import 'publish_view_model.dart';

class PreflightPanel extends StatelessWidget {
  const PreflightPanel(this.vm, this.fix, this.confirm, {super.key});
  final void Function(TargetCheck) fix;
  final VoidCallback confirm;
  final PublishViewModel vm;

  @override
  Widget build(BuildContext context) {
    final report = vm.report!;
    final yes = report.included.toList();
    final no = report.results.where((r) => !r.eligible);
    final reviews = yes
        .where((r) => r.target.action != PublishAction.upload)
        .length;
    final automatic = yes
        .where((r) => r.target.action == PublishAction.automatic)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (no.isNotEmpty) ...[
          SectionHeading('未通过 · ${no.length}'),
          const Text('请修复或移出异常渠道并重新预检。全部通过后才能发布。'),
          PlatformPanels(
            children: [
              for (final result in no)
                _Result(
                  result,
                  repair: FButton(
                    size: .sm,
                    variant: .outline,
                    mainAxisSize: .min,
                    onPress: vm.busy ? null : () => fix(result),
                    prefix: const Icon(FLucideIcons.wrench),
                    child: const Text('去修复'),
                  ),
                ),
            ],
          ),
        ],
        if (yes.isEmpty)
          const Text('没有可发布的目标，请修复后重新预检。')
        else ...[
          SectionHeading(
            '预检通过 · ${yes.length}',
            action: Text(
              [
                if (yes.length > reviews) '仅上传 ${yes.length - reviews} 个',
                if (reviews > 0)
                  '提交审核 $reviews 个${automatic > 0 ? "（其中 $automatic 个自动上架）" : ""}',
              ].join(' · '),
              style: context.theme.typography.body.md.copyWith(
                fontWeight: .w600,
              ),
            ),
          ),
          PlatformPanels(
            children: [
              for (final result in yes) _Result(result, accepted: vm.signature),
            ],
          ),
          if (no.isEmpty && report.signatureRisk) ...[
            const Text('部分安装包的签名或签名身份未验证。请核对文件来源和 SHA-256 校验码。'),
            FCheckbox(
              label: const Text('我已了解签名未验证的风险'),
              value: vm.signature,
              enabled: !vm.busy,
              onChange: (value) => vm.acknowledge(signatureRisk: value),
            ),
          ],
          if (no.isEmpty && report.usesApkIcon)
            FCheckbox(
              label: const Text('确认用预览中的 APK 图标替换小米商店图标'),
              value: vm.apkIcon,
              enabled: !vm.busy,
              onChange: (value) => vm.acknowledge(iconRisk: value),
            ),
          if (no.isEmpty && report.resumesDraft)
            FCheckbox(
              label: Text(
                yes.any((r) => r.reuseBuild != null)
                    ? '确认接管草稿并复用所列 Apple 后台构建'
                    : '确认接管所列 Apple 草稿并绑定本次构建',
              ),
              value: vm.resumeDraft,
              enabled: !vm.busy,
              onChange: (value) => vm.acknowledge(draftRisk: value),
            ),
          if (no.isEmpty && report.versionRisk)
            FCheckbox(
              label: const Text('确认渠道版本或构建号差异'),
              value: vm.versions,
              enabled: !vm.busy,
              onChange: (value) => vm.acknowledge(versionRisk: value),
            ),
        ],
        FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: vm.busy ? null : vm.back,
              child: Text(no.isEmpty ? '取消确认' : '返回修复'),
            ),
            if (yes.isNotEmpty && no.isEmpty)
              FButton(
                mainAxisSize: .min,
                prefix: vm.busy
                    ? const FCircularProgress.loader(size: .sm)
                    : null,
                onPress: vm.canConfirm ? confirm : null,
                child: Text(
                  vm.busy
                      ? '正在复核…'
                      : yes.every((r) => r.reuseBuild != null)
                      ? '确认使用已有构建提审'
                      : reviews > 0
                      ? '确认真实上传并提审'
                      : '确认真实上传',
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Result extends StatelessWidget {
  const _Result(this.check, {this.accepted = false, this.repair});
  final Widget? repair;
  final bool accepted;
  final TargetCheck check;

  String get _repeatNotice {
    final prior = check.repeat!;
    if (check.reuseBuild != null) return '本次复用 Apple 后台构建。';
    final unchanged = check.files.indexed.every(
      (entry) => entry.$2.hash == prior.files[entry.$1].hash,
    );
    return unchanged ? '将重新上传原安装包，商店可能拒绝重复提交。' : '安装包已更换，商店可能拒绝相同构建号。';
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final r = check;
    final row = r.target;
    final muted = theme.typography.body.sm.copyWith(
      color: theme.colors.mutedForeground,
    );
    return TaskPanel(
      spacing: 7,
      children: [
        SectionHeading(
          row.market.label,
          action: FBadge(
            variant: .secondary,
            child: Text(
              r.reuseBuild == null
                  ? row.action.label
                  : row.action.label.replaceFirst('上传并', '复用构建并'),
            ),
          ),
        ),
        Text('${r.account?.display ?? "原账号已删除"} · ${row.identifier}'),
        Text(
          '${r.link?.remote.name ?? "原绑定已变化"} · ID ${row.remoteId}',
          style: muted,
        ),
        if (r.listing case final info?) ...[
          Text(
            '${row.market == Market.xiaomi ? "商店回显（在架待核实）" : "线上版本"} · ${info.onlineVersion}${info.onlineBuild.isEmpty ? (info.onlineVersion.isEmpty ? "待核实" : "") : " (${info.onlineBuild})"}${info.app.name == r.link?.remote.name ? "" : " · ${info.app.name}"}',
            style: muted,
          ),
          if (r.reuseBuild != null)
            const Text('复用已绑定的有效构建，不再上传 IPA。请核对后台构建来源，无法比对远端文件摘要。'),
          if (info.data['draftId'] != null)
            Text(
              '接管 Apple 草稿 ${info.data["draftId"]} · ${info.data["draftVersion"]} · 原构建 ID ${info.data["draftBuild"] == "" ? "未绑定" : info.data["draftBuild"]}',
            ),
          if (info.data.containsKey('online') && info.onlineBuild != info.build)
            Text('最新包 · ${info.version} (${info.build})', style: muted),
          if (row.market == Market.honor) ...[
            if (info.data['auditResult'] == '1')
              Text(
                '最近审核通过 · ${info.data["currentVersion"]} (${info.data["currentBuild"]})',
                style: muted,
              ),
            if (accepted &&
                info.data['auditResult'] == '4' &&
                row.action != PublishAction.upload)
              Text(
                info.data['draftHash'] == null
                    ? '荣耀有未提交的草稿，无法核对文件摘要。确认后将上传本地 APK 并更新草稿。'
                    : '荣耀草稿与本地 APK 摘要一致。确认后将重新上传并更新草稿。',
              ),
            Text('荣耀更新语言 · ${r.extras["languageId"] ?? "待选择"}'),
          ],
          if (row.market == Market.xiaomi)
            Text(
              '小米设备范围 · ${xiaomiDevices[r.extras["suitableType"]] ?? "待核实"}',
            ),
          if (row.action != PublishAction.upload) ...[
            if (row.market != Market.honor && info.translations.isNotEmpty)
              Text(
                '主语言 · ${info.data["language"]} · 已开通 ${info.translations.keys.join("、")}',
              ),
            const Text('将更新商店资料并提交审核。'),
            if (row.market == Market.xiaomi &&
                screenshots.keys.any(r.extras.containsKey))
              const Text('普通截图仅用于手机，不更新平板截图。'),
            if (row.market == Market.xiaomi &&
                (r.extras['privacyUrl'] ?? '').trim().isEmpty)
              const Text('隐私政策网址 · 本次不提交。小米文档将此项列为必填，更新可能被拒。'),
            if (row.action == PublishAction.scheduled)
              Text(
                '预约上架 · ${r.extras[releaseTimeKey] ?? "未填写"} 北京时间 UTC+08:00 · 审核和分发可能延迟',
              ),
            if (r.extras['icon'] case final String icon when r.eligible)
              Align(
                alignment: Alignment.centerLeft,
                child: Image.memory(
                  base64Decode(icon),
                  width: 80,
                  height: 80,
                  semanticLabel: '小米图标预览',
                  errorBuilder: (_, _, _) => const Text('图标预览失败，请更换图片'),
                ),
              ),
            for (final field in r.extras.entries)
              if (row.market.fieldsForUpdate.containsKey(field.key) &&
                  field.value.trim().isNotEmpty)
                Text(
                  '${row.market.fieldsForUpdate[field.key]} · ${row.extras.containsKey(field.key)
                      ? "本次填写"
                      : field.key == "icon" && r.apkIcon
                      ? "APK 提取"
                      : info.defaults[field.key] == field.value
                      ? "商店"
                      : "本地历史"} · ${isListingImage(field.key)
                      ? "PNG SHA-256 ${r.imageDigest(field.key)}"
                      : info.defaults[field.key] == field.value
                      ? "沿用 ${field.value}"
                      : "${info.defaults[field.key] ?? "未提供"} → ${field.value}"}',
                ),
          ],
        ],
        FDivider(style: .delta(padding: .value(EdgeInsets.zero))),
        if (r.files.map((p) => p.info.build).toSet().length > 1)
          const Text('双包构建号不同，单个版本码无法核实整组，请在后台逐包核对。'),
        for (final file in r.files) ...[
          Text(
            '${file.filename} · ${file.info.apkKind?.label ?? "IPA"} · ${file.info.version} (${file.info.build})',
            style: theme.typography.body.md.copyWith(fontWeight: .w600),
          ),
          SignatureStatus(
            file.info.signature,
            dual: row.dual,
            accepted: r.unverified && accepted,
          ),
          Text('SHA-256 ${file.hash}', style: muted),
        ],
        if (row.action != PublishAction.upload || r.notes.isNotEmpty)
          Text('更新说明 · ${r.notes.isEmpty ? "未填写" : r.notes}'),
        if (r.repeat case final prior? when r.eligible)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Icon(
                FLucideIcons.triangleAlert,
                size: 16,
                color: theme.colors.background.computeLuminance() < 0.5
                    ? const Color(0xffffce55)
                    : const Color(0xff896000),
              ),
              Expanded(
                child: Text('任务 #${prior.id} 曾被驳回，请确认已修复。$_repeatNotice'),
              ),
            ],
          ),
        if (r.skip) const Text('小米上传后会自动提审。要发布，请改选“上传并提审”。'),
        for (final issue in r.errors) errorAlert(issue),
        if (repair != null)
          Align(alignment: Alignment.centerLeft, child: repair),
      ],
    );
  }
}
