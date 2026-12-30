import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../data/services/updates/update_service.dart';
import '../../publisher_shell.dart';
import '../../shared/feedback.dart';
import '../../shared/file_size.dart';
import '../../shared/sections.dart';
import 'update_controller.dart';

class UpdatePage extends ConsumerWidget {
  const UpdatePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(updatesProvider);
    final theme = context.theme;
    final heading = theme.typography.display.lg;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final api = updates.service;
        final offer = updates.offer;
        final date = api?.checked?.toString().substring(0, 16);
        return PublisherPage(
          title: '应用更新',
          maxWidth: 784,
          children: [
            TaskPanel(
              spacing: 0,
              children: [
                DetailRow(
                  icon: Image.asset('assets/logo.png', width: 30, height: 30),
                  title: 'AppPublisher',
                  description: api == null
                      ? '正在读取版本…'
                      : '${api.current}  ·  ${api.current.contains('-beta.') ? 'Beta' : '正式版'}  ·  Windows x64',
                  action: api == null
                      ? null
                      : FButton(
                          mainAxisSize: .min,
                          variant: updates.canDownload ? .outline : .primary,
                          prefix: updates.phase == UpdatePhase.checking
                              ? const FCircularProgress.loader(size: .sm)
                              : const Icon(FLucideIcons.refreshCw),
                          onPress: updates.busy ? null : updates.check,
                          child: Text(
                            updates.phase == UpdatePhase.checking
                                ? '正在检查…'
                                : updates.phase == UpdatePhase.failed
                                ? '重新检查'
                                : '检查更新',
                          ),
                        ),
                ),
                const FDivider(),
                if (api != null)
                  Text(
                    date == null ? '尚未检查' : '上次检查  $date',
                    style: theme.typography.body.sm.copyWith(
                      color: theme.colors.mutedForeground,
                    ),
                  ),
                const SizedBox(height: 8),
                if (offer != null) ...[
                  Text('新版本 ${offer.version}', style: heading),
                  const SizedBox(height: 8),
                  Text(offer.notes),
                  const SizedBox(height: 12),
                ],
                if (updates.phase == UpdatePhase.failed)
                  errorAlert(updates.message)
                else
                  Semantics(liveRegion: true, child: Text(updates.message)),
                if (updates.canInstallNow ||
                    updates.canDownload ||
                    updates.networkFailure)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (updates.canInstallNow)
                          FButton(
                            mainAxisSize: .min,
                            onPress: updates.installNow,
                            child: const Text('立即安装并重启'),
                          ),
                        if (offer != null && updates.canDownload)
                          FButton(
                            mainAxisSize: .min,
                            onPress: updates.download,
                            child: Text(
                              '${updates.networkFailure ? "重新下载" : "确认下载"} · ${fileSize(offer.size)}',
                            ),
                          ),
                        if (updates.networkFailure)
                          FButton(
                            variant: .outline,
                            mainAxisSize: .min,
                            onPress: updates.openReleases,
                            prefix: const Icon(FLucideIcons.externalLink),
                            child: const Text('打开 GitHub 发布页'),
                          ),
                      ],
                    ),
                  ),
                if (updates.phase == UpdatePhase.downloading) ...[
                  const SizedBox(height: 12),
                  FDeterminateProgress(
                    value: updates.progress,
                    semanticsLabel: '更新下载进度',
                  ),
                  Text('${(updates.progress * 100).floor()}%'),
                ],
              ],
            ),
            if (api != null) ...[
              const SizedBox(height: 24),
              FSwitch(
                leadingLabel: true,
                label: Text('自动检查更新', style: heading),
                value: api.enabled,
                onChange: (_) => updates.toggle(),
              ),
              const SizedBox(height: 4),
              Text(
                '每 ${UpdateService.checkInterval.inHours} 小时向 GitHub 检查一次，重启后延续上次检查时间。确认后才下载，不连接商店账号。关闭后仍可手动检查。',
                style: theme.typography.body.sm.copyWith(
                  color: theme.colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                api.current.contains('-beta.')
                    ? 'Beta 可更新至新版 Beta 或正式版。升级到正式版后只接收正式版。'
                    : '当前只接收正式版更新。',
              ),
            ],
          ],
        );
      },
    );
  }
}
