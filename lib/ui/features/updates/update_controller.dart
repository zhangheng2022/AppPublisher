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
  UpdateController(this.ref, {this.install = installUpdate});
  final Future<bool> Function(File, String, String, bool Function()) install;
  final Ref ref;
  UpdateService? service;
  bool Function()? navigationReady;
  UpdatePhase phase = UpdatePhase.idle;
  String message = '请使用 Windows 安装版获取自动更新。';
  UpdateOffer? offer;
  bool networkFailure = false;
  bool settingsSaveFailed = false;
  bool get canDownload =>
      offer != null && (phase == UpdatePhase.available || networkFailure);
  double progress = 0;
  Timer? _checkTimer, _installTimer;
  bool _disposed = false;
  bool _automatic = false;
  bool _cancelled = false;
  bool get canInstallNow => _automatic && phase == UpdatePhase.waiting;

  void activity() {
    if (_disposed ||
        !_automatic ||
        (phase != UpdatePhase.waiting && phase != UpdatePhase.installing)) {
      return;
    }
    _installTimer?.cancel();
    _installTimer = Timer(const Duration(seconds: 30), _tryInstall);
  }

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
      _scheduleCheck();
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
    } catch (_) {
      settingsSaveFailed = true;
      notifyListeners();
      return;
    }
    settingsSaveFailed = false;
    _scheduleCheck();
    if (!api.enabled && _automatic && busy) {
      _cancelled = true;
      _installTimer?.cancel();
      if (phase == UpdatePhase.waiting) {
        _finishCancellation();
      } else {
        _show(phase, '正在停止自动更新…');
      }
      return;
    }
    notifyListeners();
  }

  void _finishCancellation() {
    offer = null;
    _show(UpdatePhase.idle, '本次自动更新已停止。可手动检查新版本。');
  }

  void _scheduleCheck() {
    _checkTimer?.cancel();
    final delay = service!.nextCheckIn(DateTime.now());
    if (delay == null) return;
    _checkTimer = Timer(delay, _autoCheck);
  }

  void _autoCheck() {
    // 不替换正在手动确认的版本，也不因一次忙碌或下载中断而丢失后续检查。
    if (busy || (!_automatic && canDownload)) {
      _checkTimer = Timer(UpdateService.checkInterval, _autoCheck);
      return;
    }
    unawaited(check(automatic: true));
  }

  Future<void> check({bool automatic = false}) async {
    final api = service;
    if (_disposed || api == null || busy || (automatic && !api.enabled)) return;
    _checkTimer?.cancel();
    _automatic = automatic;
    _cancelled = false;
    offer = null;
    _show(UpdatePhase.checking, '正在检查更新…');
    try {
      api.save(api.enabled, DateTime.now());
      _scheduleCheck();
      final target = await api.check();
      if (_disposed) return;
      if (_cancelled) return _finishCancellation();
      offer = target;
      if (target == null) {
        _show(
          UpdatePhase.idle,
          api.checkedFeed ? '已检查 GitHub 近期发布，未发现适用的新版本。' : '已是当前渠道的最新版本。',
        );
      } else if (automatic) {
        await _download(target);
      } else {
        _show(UpdatePhase.available, '下载并校验后将立即安装并重启。有任务运行或草稿未保存时会推迟安装。');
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
    _automatic = false;
    await _download(offer!);
  }

  Future<void> _download(UpdateOffer target) async {
    progress = 0;
    _show(UpdatePhase.downloading, '正在下载安装包…');
    try {
      await service!.download(target, (value) {
        // 中断数据流，让下载服务清理未完成的安装包。
        if (_disposed || _cancelled) throw const HttpException('已取消下载');
        progress = value;
        if (value == 1) message = '正在校验安装包…';
        notifyListeners();
      });
    } on FormatException {
      _show(UpdatePhase.failed, '安装包校验失败，已停止安装。请重新检查更新。');
      return;
    } on FileSystemException {
      _show(UpdatePhase.failed, '无法保存安装包，请检查更新目录的权限和可用空间。');
      return;
    } catch (_) {
      if (_cancelled) return _finishCancellation();
      _show(UpdatePhase.failed, '下载中断，请检查网络后重新下载。', networkFailure: true);
      return;
    }
    if (_disposed) return;
    if (_cancelled) return _finishCancellation();
    if (_automatic) {
      _show(UpdatePhase.waiting, '校验通过。应用空闲 30 秒后将自动安装并重启。');
      activity();
    } else {
      _show(UpdatePhase.waiting, '正在检查安装条件…');
      await _tryInstall();
    }
  }

  Future<void> installNow() async {
    if (!canInstallNow || _disposed) return;
    _automatic = false;
    _installTimer?.cancel();
    _show(UpdatePhase.waiting, '正在检查安装条件…');
    await _tryInstall();
  }

  String? _obstacle() {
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

  void _defer(String reason) {
    if (_disposed) return;
    if (reason != message || phase != UpdatePhase.waiting) {
      _show(UpdatePhase.waiting, reason);
    }
    // 安装交接期间有输入时，保留已重新开始的空闲计时。
    if (_installTimer?.isActive != true) {
      _installTimer = Timer(const Duration(seconds: 2), _tryInstall);
    }
  }

  Future<void> _tryInstall() async {
    if (_disposed || phase != UpdatePhase.waiting) return;
    final target = offer!;
    final reason = _obstacle();
    if (reason != null) return _defer(reason);
    final queue = ref.read(queueProvider);
    if (queue == null || !queue.pauseForUpdate()) return _defer('等待当前任务完成。');
    _show(UpdatePhase.installing, '正在准备安装…');
    try {
      final api = service!;
      final ready = await install(
        api.setup,
        target.digest,
        target.version,
        () =>
            !_disposed &&
            !_cancelled &&
            _installTimer?.isActive != true &&
            _obstacle() == null &&
            ref.read(queueProvider) == queue,
      );
      if (ready) {
        await ref.read(localRepositories).requireValue.close();
        exit(0);
      }
      if (_cancelled) return _finishCancellation();
      _defer('操作完成后将继续更新。');
    } catch (_) {
      _installTimer?.cancel();
      _show(UpdatePhase.failed, '未能安全启动安装程序，请重新检查更新或手动修复。');
    } finally {
      queue.resumeAfterUpdate();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _checkTimer?.cancel();
    _installTimer?.cancel();
    service?.client.close();
    super.dispose();
  }
}
