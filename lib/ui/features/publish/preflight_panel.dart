import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/repositories/publishing/publish_repository.dart';
import '../../../data/models/publishing.dart';
import 'publish_view_model.dart';

class PreflightPanel extends StatelessWidget {
  const PreflightPanel(this.vm, this.fix, {super.key});
  final void Function(TargetCheck) fix;
  final PublishViewModel vm;

  @override
  Widget build(BuildContext context) {
    final report = vm.report!;
    final yes = report.included.toList();
    final no = report.results.where((r) => !r.eligible);
    final reviews = yes
        .where((r) => r.target.action != PublishAction.upload)
        .length;
    final heading = context.theme.typography.display.lg;
    final automatic = yes
        .where((r) => r.target.action == PublishAction.automatic)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (no.isNotEmpty) ...[
          Text('本次跳过 · ${no.length}', style: heading),
          for (final result in no) ...[
            _Result(result),
            Align(
              alignment: Alignment.centerLeft,
              child: FButton(
                size: .sm,
                variant: .outline,
                mainAxisSize: .min,
                onPress: vm.busy ? null : () => fix(result),
                prefix: const Icon(FLucideIcons.wrench),
                child: const Text('去修复'),
              ),
            ),
          ],
          const Text('跳过的目标会保留在草稿中。'),
        ],
        if (yes.isEmpty)
          const Text('没有可发布的目标，请修复后重新预检。')
        else ...[
          Text('本次发布 · ${yes.length}', style: heading),
          Text(
            [
              if (yes.length > reviews) '仅上传 ${yes.length - reviews} 个',
              if (reviews > 0)
                '提交审核 $reviews 个${automatic > 0 ? "（其中 $automatic 个自动上架）" : ""}',
            ].join(' · '),
            style: context.theme.typography.body.md.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final result in yes) _Result(result, accepted: vm.signature),

          if (no.isNotEmpty || report.signatureRisk || report.versionRisk)
            Text('发布前确认', style: heading),
          if (no.isNotEmpty)
            _Risk(
              '我同意只发布通过预检的 ${yes.length} 个目标，跳过 ${no.length} 个',
              vm.partial,
              () => vm.acknowledge(partialRisk: !vm.partial),
            ),
          if (report.signatureRisk)
            const Text('部分安装包的签名或签名身份未验证。请核对文件来源和 SHA-256 校验码。'),
          if (report.signatureRisk)
            _Risk(
              '我已了解签名未验证的风险',
              vm.signature,
              () => vm.acknowledge(signatureRisk: !vm.signature),
            ),
          if (report.versionRisk)
            _Risk(
              '确认跨平台版本差异 · ${yes.map((r) => r.files.first.info.version).toSet().join(" / ")}',
              vm.versions,
              () => vm.acknowledge(versionRisk: !vm.versions),
            ),
        ],
        const FDivider(),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            if (yes.isNotEmpty)
              FButton(
                mainAxisSize: .min,
                onPress: vm.canConfirm ? vm.confirm : null,
                child: Text(
                  vm.busy
                      ? '正在复核…'
                      : reviews > 0
                      ? '确认真实上传并提审'
                      : '确认真实上传',
                ),
              ),
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: vm.busy ? null : vm.back,
              child: Text(no.isEmpty ? '取消确认' : '返回修复'),
            ),
          ],
        ),
      ],
    );
  }
}

class _Risk extends StatelessWidget {
  const _Risk(this.label, this.accepted, this.toggle);
  final String label;
  final bool accepted;
  final VoidCallback toggle;
  @override
  Widget build(BuildContext context) => FItem(
    prefix: Icon(accepted ? FLucideIcons.squareCheck : FLucideIcons.square),
    title: Text(label, maxLines: 8),
    onPress: toggle,
  );
}

class _Result extends StatelessWidget {
  const _Result(this.check, {this.accepted = false});
  final bool accepted;
  final TargetCheck check;
  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final r = check;
    final row = r.target;
    final blocked = r.errors.isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colors.card,
        border: Border.all(
          color: blocked ? theme.colors.error : theme.colors.border,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Text(
              '${blocked
                  ? "需修复"
                  : r.skip
                  ? "跳过"
                  : r.unverified
                  ? accepted
                        ? "风险已确认"
                        : "需确认风险"
                  : "通过"} · ${row.label}',
              style: context.theme.typography.body.md.copyWith(
                fontWeight: FontWeight.w600,
                color: blocked ? theme.colors.error : null,
              ),
            ),
            Text(
              '${r.account?.display ?? "原账号已删除"} · ${r.link?.remote.name ?? "原绑定已变化"} · ${row.remoteId}',
            ),
            Text(
              row.action.label,
              style: context.theme.typography.body.md.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (r.listing case final info?) ...[
              Text('线上版本 · ${info.version} ${info.build} · ${info.app.name}'),
              if (row.action != PublishAction.upload) ...[
                const Text('将更新商店资料并提交审核。'),
                for (final field in r.extras.entries)
                  Text(
                    '${row.market.fieldsForUpdate[field.key]} · ${field.key == "icon"
                        ? "PNG SHA-256 ${r.iconDigest}"
                        : info.defaults[field.key] == field.value
                        ? "沿用 ${field.value}"
                        : "${info.defaults[field.key] ?? "未提供"} → ${field.value}"}',
                  ),
              ],
            ],
            for (final file in r.files)
              Text(
                '${file.filename} · ${file.info.apkKind?.label ?? "IPA"} · ${file.info.version} (${file.info.build})\n${file.info.signature.status.label} · SHA-256 ${file.hash}',
                style: theme.typography.body.sm,
              ),
            if (row.action != PublishAction.upload || r.notes.isNotEmpty)
              Text('更新说明 · ${r.notes.isEmpty ? "未填写" : r.notes}'),
            if (r.skip) const Text('小米上传后会自动提审。要发布，请改选“上传并提审”。'),
            for (final issue in r.errors)
              Text(issue, style: TextStyle(color: theme.colors.error)),
          ],
        ),
      ),
    );
  }
}
