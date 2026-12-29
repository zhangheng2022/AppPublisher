import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/services/updates/update_service.dart';
import '../../../data/services/updates/windows_update.dart';
import '../../../app/local_repositories.dart';
import '../accounts/accounts_view_model.dart';
import '../packages/library_view_model.dart';
import '../publish/publish_view_model.dart';

final updatesProvider = Provider((ref) {
  final updates = UpdateController(ref);
  ref.onDispose(updates.dispose);
  return updates;
});

enum UpdatePhase {
  idle,
  checking,
  available,
  downloading,
  waiting,
  installing,
  failed,
}

class UpdateController extends ChangeNotifier {
  UpdateController(this.ref);
  final Ref ref;
  UpdateService? service;
  bool Function()? navigationReady;
  UpdatePhase phase = UpdatePhase.idle;
  String message = '请使用 Windows 安装版获取自动更新。';
  UpdateOffer? offer;
  bool networkFailure = false;
  bool get canDownload =>
      offer != null && (phase == UpdatePhase.available || networkFailure);
  double progress = 0;
  Timer? _timer;
  bool _disposed = false;
  final _idle = Stopwatch()..start();
  void activity() => _idle.reset();
  bool get busy => switch (phase) {
    UpdatePhase.checking ||
    UpdatePhase.downloading ||
    UpdatePhase.waiting ||
    UpdatePhase.installing => true,
    _ => false,
  };

  void start([UpdateService? source]) {
    try {
      final api = source ?? UpdateService.installed();
      if (api == null) return;
      api.load();
      service = api;
      if (api.failure.existsSync()) {
        api.failure.deleteSync();
        _show(UpdatePhase.failed, '上次升级未完成。请核对版本，必要时重新运行安装包修复。');
        return;
      }
      _show(UpdatePhase.idle, '可手动检查新版本。');
      if (api.due(DateTime.now())) unawaited(check());
    } catch (_) {
      _show(UpdatePhase.failed, '无法读取更新设置，请检查目录权限。');
    }
  }

  void _show(UpdatePhase next, String text, {bool networkFailure = false}) {
    if (_disposed) return;
    phase = next;
    message = text;
    this.networkFailure = networkFailure;
    notifyListeners();
  }

  Future<void> openReleases() async {
    final url = UpdateService.releases;
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } on Exception {
      // Show the URL if Windows has no usable browser.
    }
    if (networkFailure) {
      _show(UpdatePhase.failed, '请在浏览器中打开 $url', networkFailure: true);
    }
  }

  void toggle() {
    final api = service!;
    try {
      api.save(!api.enabled, api.checked);
      notifyListeners();
    } catch (_) {
      _show(phase, '无法保存设置，请检查存储权限。');
    }
  }

  Future<void> check() async {
    if (service == null || busy) return;
    final api = service!;
    offer = null;
    _show(UpdatePhase.checking, '正在检查更新…');
    try {
      api.save(api.enabled, DateTime.now());
      offer = await api.check();
      if (offer == null) {
        _show(
          UpdatePhase.idle,
          api.checkedFeed ? '已检查 GitHub 近期发布，未发现适用的新版本。' : '已是当前渠道的最新版本。',
        );
      } else {
        _show(UpdatePhase.available, '下载并校验后，应用将在空闲时自动安装并重启。');
      }
    } on FileSystemException {
      _show(UpdatePhase.failed, '无法写入更新文件，请检查更新目录的权限和可用空间。');
    } on FormatException {
      _show(UpdatePhase.failed, '更新清单校验失败，已停止更新。');
    } catch (error) {
      _show(UpdatePhase.failed, switch (error) {
        TlsException() => '无法与 GitHub 建立安全连接，请检查网络或代理设置后重试。',
        TimeoutException() => '连接 GitHub 超时，请检查网络后重试。',
        _ when api.rateLimited => 'GitHub 接口限流，近期发布也无法读取，请稍后重试。',
        _ => '无法读取 GitHub 更新信息，请检查网络后重试。',
      }, networkFailure: true);
    }
  }

  Future<void> download() async {
    if (!canDownload) return;
    final target = offer!;
    progress = 0;
    _show(UpdatePhase.downloading, '正在下载安装包…');
    try {
      await service!.download(target, (value) {
        if (_disposed) return;
        progress = value;
        if (value == 1) message = '正在校验安装包…';
        notifyListeners();
      });
      if (_disposed) return;
      activity();
      _show(UpdatePhase.waiting, '等待空闲，停止操作 30 秒后自动更新。');
      _timer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_tryInstall(target)),
      );
    } on FormatException {
      _show(UpdatePhase.failed, '安装包校验失败，已停止安装。请重新检查更新。');
    } on FileSystemException {
      _show(UpdatePhase.failed, '无法保存安装包，请检查更新目录的权限和可用空间。');
    } catch (_) {
      _show(UpdatePhase.failed, '下载中断，请检查网络后重新下载。', networkFailure: true);
    }
  }

  String? _obstacle() {
    if (_idle.elapsed < const Duration(seconds: 30)) return '停止操作 30 秒后自动更新。';
    if (navigationReady?.call() != true) {
      return '请先完成当前操作并返回应用管理。';
    }
    final local = ref.read(localRepositories).value;
    if (local == null ||
        local.packages.state.busy ||
        !local.queue.idleForUpdate ||
        (ref.read(libraryProvider.exists) &&
            ref.read(libraryProvider.notifier).choosing) ||
        (ref.read(accountsProvider.exists) &&
            (ref.read(accountsProvider).value?.busy != false ||
                ref.read(accountsProvider.notifier).lookingUp))) {
      return '等待当前任务完成。';
    }
    final draft = saveOpenDrafts(ref.read(openDrafts));
    if (draft != null) return draft.busy ? '等待发布操作完成。' : '草稿未保存，已推迟安装。';
    return null;
  }

  Future<void> _tryInstall(UpdateOffer target) async {
    if (phase != UpdatePhase.waiting) return;
    final reason = _obstacle();
    if (reason != null) {
      if (reason != message) _show(phase, reason);
      return;
    }
    final queue = ref.read(queueProvider);
    if (queue == null || !queue.pauseForUpdate()) return;
    _show(UpdatePhase.installing, '正在准备安装…');
    try {
      final api = service!;
      final ready = await installUpdate(
        api.setup,
        target.digest,
        target.version,
        () =>
            !_disposed &&
            _obstacle() == null &&
            ref.read(queueProvider) == queue,
      );
      if (ready) {
        await ref.read(localRepositories).requireValue.close();
        exit(0);
      }
      _show(UpdatePhase.waiting, '操作完成后将继续更新。');
    } catch (_) {
      _timer?.cancel();
      _show(UpdatePhase.failed, '未能安全启动安装程序，请重新检查更新或手动修复。');
    } finally {
      queue.resumeAfterUpdate();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    service?.client.close();
    super.dispose();
  }
}
