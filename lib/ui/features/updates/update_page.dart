import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show LinearProgressIndicator;

import '../../publisher_shell.dart';
import '../../shared/file_size.dart';
import 'update_controller.dart';

class UpdatePage extends ConsumerWidget {
  const UpdatePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(updatesProvider);
    final theme = context.theme;
    final heading = theme.typography.display.lg.copyWith(
      fontWeight: FontWeight.w600,
    );
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final api = updates.service;
        final offer = updates.offer;
        final date = api?.checked?.toString().substring(0, 16);
        return PublisherPage(
          title: '应用更新',
          maxWidth: 720,
          children: [
            Text('AppPublisher', style: heading),
            const SizedBox(height: 6),
            if (api != null) ...[
              Text(
                '${api.current}  ·  ${api.current.contains('-beta.') ? 'Beta' : '正式版'}  ·  Windows x64',
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 14,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FButton(
                    mainAxisSize: .min,
                    onPress: updates.busy ? null : updates.check,
                    child: Text(
                      updates.phase == UpdatePhase.checking
                          ? '正在检查…'
                          : updates.phase == UpdatePhase.failed
                          ? '重新检查'
                          : '检查更新',
                    ),
                  ),
                  Text(
                    date == null ? '尚未检查' : '上次检查  $date',
                    style: TextStyle(color: theme.colors.mutedForeground),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            if (offer != null) ...[
              Text('新版本 ${offer.version}', style: heading),
              const SizedBox(height: 8),
              Text(offer.notes),
              const SizedBox(height: 12),
            ],
            Semantics(
              liveRegion: true,
              child: Text(
                updates.message,
                style: updates.phase == UpdatePhase.failed
                    ? TextStyle(color: theme.colors.error)
                    : null,
              ),
            ),
            if (offer != null && updates.canDownload)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FButton(
                    mainAxisSize: .min,
                    onPress: updates.download,
                    child: Text(
                      '${updates.networkFailure ? "重新下载" : "确认下载"} · ${fileSize(offer.size)}',
                    ),
                  ),
                ),
              ),
            if (updates.networkFailure)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FButton(
                    variant: .outline,
                    mainAxisSize: .min,
                    onPress: updates.openReleases,
                    prefix: const Icon(FLucideIcons.externalLink),
                    child: const Text('打开 GitHub 发布页'),
                  ),
                ),
              ),
            if (updates.phase == UpdatePhase.downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: updates.progress),
              Text('${(updates.progress * 100).floor()}%'),
            ],
            if (api != null) ...[
              const SizedBox(height: 26),
              const FDivider(),
              const SizedBox(height: 16),
              FSwitch(
                leadingLabel: true,
                label: Text('自动检查更新', style: heading),
                value: api.enabled,
                onChange: (_) => updates.toggle(),
              ),
              const SizedBox(height: 4),
              const Text('启动时每天最多向 GitHub 检查一次。只检查本软件的版本，不连接商店账号。关闭后仍可手动检查。'),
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
