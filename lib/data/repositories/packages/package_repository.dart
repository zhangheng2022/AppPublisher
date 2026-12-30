import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../models/packages.dart';
import '../../services/packages/package_reader.dart';
import '../../services/database/package_store.dart';
import 'retention.dart';

typedef ImportItem = ({
  String name,
  String status,
  double? progress,
  String? hash,
  bool retry,
});
typedef LibraryState = ({
  Library library,
  List<ImportItem> batch,
  bool busy,
  String? message,
});

class PackageRepository {
  PackageRepository(
    this._store, {
    this.reader = readPackage,
    this.transport = http.Client.new,
  }) : _library = _store.snapshot() {
    if (!_store.upgraded) _autoClean();
  }
  final PackageStore _store;
  Completer<void>? _stopped;
  Set<String> get protected => {
    ..._references.keys,
    ..._store.drafts.protected,
    ..._store.tasks.protected,
  };
  final Future<PackageInfo> Function(String path, String ext) reader;
  Library _library;
  final _references = <String, int>{};
  List<ImportItem> _batch = [];
  List<String> _paths = [];
  bool _busy = false, _cancelled = false, _closed = false;
  int? _preferred;
  Identity? _expected;
  String? _message;
  void Function()? changed;
  LibraryState get state => (
    library: _library,
    batch: List.unmodifiable(_batch),
    busy: _busy,
    message: _message,
  );

  Future<void>? stop() {
    changed = null;
    _closed = true;
    cancel();
    return _busy ? (_stopped ??= Completer<void>()).future : null;
  }

  final http.Client Function() transport;
  http.Client? _download;
  void cancel() {
    _cancelled = true;
    _download?.close();
  }

  Future<void> importUrl(
    String address,
    int preferred,
    Identity expected, {
    String digest = '',
  }) async {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.port != 443) {
      throw const ImportFailure('请使用不含账号密码的 HTTPS 直链');
    }
    final sha = digest.trim().toLowerCase();
    if (sha.isNotEmpty && !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha)) {
      throw const ImportFailure('SHA-256 应为 64 位十六进制字符');
    }
    await _importBatch(
      [expected.platform == 'iOS' ? 'download.ipa' : 'download.apk'],
      preferred: preferred,
      expected: expected,
      uri: uri,
      digest: sha,
    );
  }

  void _refresh() {
    _library = _store.snapshot();
    changed?.call();
  }

  void _checkCancelled() {
    if (_cancelled) throw const ImportFailure('已取消');
  }

  Future<void> importFiles(
    List<String> paths, {
    int? preferred,
    int? retryIndex,
    Identity? expected,
  }) => _importBatch(
    paths,
    preferred: preferred,
    retryIndex: retryIndex,
    expected: expected,
  );

  Future<void> _importBatch(
    List<String> paths, {
    int? preferred,
    int? retryIndex,
    Identity? expected,
    Uri? uri,
    String digest = '',
  }) async {
    if (_busy || _closed || paths.isEmpty) return;
    _busy = true;
    _cancelled = false;
    _message = null;
    if (retryIndex == null) {
      _paths = List.of(paths);
      _preferred = preferred;
      _expected = expected;
      _batch = [
        for (final path in paths)
          (
            name: p.basename(path),
            status: '等待导入',
            progress: null,
            hash: null,
            retry: false,
          ),
      ];
    }
    try {
      for (final i
          in retryIndex == null
              ? List.generate(paths.length, (i) => i)
              : [retryIndex]) {
        final name = p.basename(_paths[i]);
        void update(
          String status, {
          String? hash,
          double? progress,
          bool retry = false,
        }) {
          _batch[i] = (
            name: name,
            status: status,
            hash: hash,
            progress: progress,
            retry: retry,
          );
          changed?.call();
        }

        try {
          _checkCancelled();
          final status = uri == null ? '正在复制' : '正在下载';
          update(status, progress: 0);
          final result = await _import(
            _paths[i],
            (n, bytes) => update(
              n == null
                  ? '已下载 ${(bytes / 1048576).toStringAsFixed(1)} MB'
                  : n >= 1
                  ? '解析与校验'
                  : status,
              progress: n,
            ),
            uri,
            digest,
          );
          update(result.status, hash: result.hash);
        } catch (e) {
          update(switch (e) {
            ImportFailure() => e.message,
            FileSystemException() => '无法读写文件，请检查权限、原文件和磁盘空间',
            _ =>
              _cancelled
                  ? '已取消'
                  : uri != null
                  ? '下载失败，请核对直链、有效期和网络'
                  : '导入失败，请检查本地存储后重试',
          }, retry: uri == null);
        } finally {
          _download?.close();
          _download = null;
          try {
            if (_store.staging.existsSync()) _store.staging.deleteSync();
          } on FileSystemException {
            _message = '临时副本被占用，下次启动将重试清理';
          }
        }
      }
      if (!_closed && !_cancelled) _autoClean();
    } finally {
      _busy = false;
      if (_closed) {
        _stopped?.complete();
      } else {
        changed?.call();
      }
    }
  }

  Future<void> retry(int i) => importFiles(_paths, retryIndex: i);

  Future<({String status, String hash})> _import(
    String path,
    void Function(double?, int) progress,
    Uri? uri,
    String digest,
  ) async {
    final ext = p.extension(path).toLowerCase();
    if (!const {'.apk', '.ipa'}.contains(ext)) {
      throw const ImportFailure('仅支持 IPA 和 APK 文件');
    }
    const maxDownload = 6 << 30;
    final Stream<List<int>> input;
    final int size;
    if (uri == null) {
      final file = File(path);
      if (!await file.exists()) throw const ImportFailure('找不到原文件，请重新选择');
      size = await file.length();
      input = file.openRead();
    } else {
      final client = _download = transport();
      final request = http.Request('GET', uri)..followRedirects = false;
      request.headers['Accept-Encoding'] = 'identity';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 45));
      _checkCancelled();
      if (response.statusCode != 200 || response.isRedirect) {
        throw const ImportFailure('下载地址无效或发生跳转，请使用有效直链');
      }
      size = response.contentLength ?? -1;
      if (size > maxDownload) throw const ImportFailure('下载文件超过 6 GiB');
      if (size < 0 && digest.isEmpty) {
        throw const ImportFailure('未提供文件长度，请填写预期 SHA-256');
      }
      input = response.stream.timeout(const Duration(seconds: 60));
    }
    if (size >= 0 && size < 22) throw const ImportFailure('安装包为空或不完整');
    final staging = _store.staging;
    if (FileSystemEntity.typeSync(staging.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const ImportFailure('临时文件被占用，请重新启动后导入');
    }
    final output = await staging.open(mode: FileMode.writeOnly);
    var done = 0, last = 0;
    Stream<List<int>> copy() async* {
      await for (final bytes in input) {
        _checkCancelled();
        done += bytes.length;
        if (size >= 0 && done > size) throw const ImportFailure('文件超过声明长度');
        if (uri != null && done > maxDownload) {
          throw const ImportFailure('下载文件超过 6 GiB');
        }
        await output.writeFrom(bytes);
        final step = size > 0 ? done * 100 ~/ size : 1 + (done >> 20);
        if (step > last && done != size) {
          last = step;
          progress(size > 0 ? done / size : null, done);
        }
        yield bytes;
      }
    }

    final String hash;
    try {
      hash = (await sha256.bind(copy()).single).toString();
      await output.flush();
    } finally {
      await output.close();
    }
    if (digest.isNotEmpty && hash != digest) {
      throw const ImportFailure('SHA-256 不一致，已丢弃下载文件');
    }
    if (size >= 0 && done != size) throw const ImportFailure('文件在导入时发生了变化，请重试');
    _checkCancelled();
    progress(1, done);
    final info = await reader(staging.path, ext);
    _checkCancelled();
    final previous = _library.find(hash);
    final status = info.signature.status;
    if (status.blocked) {
      if (previous != null) {
        _store.block(hash, status);
        _refresh();
      }
      throw ImportFailure(status.label);
    }
    if (previous != null &&
        previous.info.signature.status.blocked &&
        status != Signature.verified) {
      throw ImportFailure(previous.info.signature.status.label);
    }
    final owner = _store.owner(info.identity);
    if (_expected != null &&
        (info.identity != _expected || owner != _preferred)) {
      throw ImportFailure(
        '${info.identity.identifier} 与当前应用或平台不符，请选择 ${_expected!.identifier} 的安装包',
      );
    }
    final conflict = owner == null
        ? null
        : owner != _preferred && _preferred != null
        ? '与所选应用不一致，请核对原归属'
        : _store.signerChanged(info)
        ? '签名身份与历史记录不同，请核对'
        : null;
    final existing = _store.copy(hash);
    final reuse =
        previous?.cached == true &&
        await existing.exists() &&
        await existing.length() == done &&
        (await sha256.bind(existing.openRead()).single).toString() == hash;
    _checkCancelled();
    _store.register(
      hash,
      p.basename(path),
      done,
      info,
      conflict == null ? owner : null,
      conflict,
      reuse,
    );
    _refresh();
    return (
      status: reuse
          ? '已存在'
          : _library.find(hash)!.appId == null
          ? '待确认'
          : '已导入',
      hash: hash,
    );
  }

  int? get batchTarget => _preferred;
  Identity? get batchIdentity => _expected;
  int? suggested(String hash) =>
      _batch.any((item) => item.hash == hash) ? _preferred : null;

  int saveApp(String name, List<Identity> additions, {int? appId}) {
    if (_busy || _closed) throw const ImportFailure('请等待安装包导入完成');
    final id = _store.saveApp(name, additions, appId: appId);
    _refresh();
    return id;
  }

  void deletePackage(String hash) {
    if (_busy || _closed) throw const ImportFailure('请等待安装包导入完成');
    if (_references.containsKey(hash)) throw const ImportFailure('安装包仍在使用');
    _store.deletePackage(hash);
    for (var i = _batch.length - 1; i >= 0; i--) {
      if (_batch[i].hash == hash) {
        _batch.removeAt(i);
        _paths.removeAt(i);
      }
    }
    _message = null;
    _refresh();
  }

  void retireApp(int source, {Identity? remove}) {
    if (_busy || _closed) throw const ImportFailure('请等待安装包导入完成');
    if (_library
        .forApp(source)
        .any(
          (p) =>
              (remove == null || p.info.identity == remove) &&
              _references.containsKey(p.hash),
        )) {
      throw const ImportFailure('安装包仍在使用，请先关闭安装包详情');
    }
    if (remove == null) {
      _store.retireApp(source);
    } else {
      _store.removeIdentity(source, remove);
    }
    _message = null;
    if (_preferred == source && (remove == null || _expected == remove)) {
      _preferred = null;
      _expected = null;
      _batch = [];
      _paths = [];
    }
    _refresh();
  }

  int? owner(Identity id) => _store.owner(id);

  void confirm(String hash, {int? appId, String? name}) {
    final item = _library.find(hash);
    if (item == null ||
        item.appId != null ||
        !item.cached ||
        item.info.signature.status.blocked) {
      throw const ImportFailure('此副本无法确认，请重新导入');
    }
    _store.confirm(item, appId: appId, name: name);
    _message = null;
    _refresh();
    _autoClean();
  }

  void Function() retain(String hash) {
    _references[hash] = (_references[hash] ?? 0) + 1;
    _store.touch(hash);
    _library = _store.snapshot();
    return () {
      if ((_references[hash] ?? 0) <= 1) {
        _references.remove(hash);
      } else {
        _references[hash] = _references[hash]! - 1;
      }
    };
  }

  List<LocalPackage> preview(Policy policy) =>
      cleanupCandidates(_library, policy, DateTime.now(), protected: protected);

  int? savePolicy(Policy policy, Set<String> approved) {
    if (_busy) throw const ImportFailure('导入完成后再调整清理规则');
    final selected = preview(policy).map((p) => p.hash).toSet();
    _store.savePolicy(policy);
    _refresh();
    return clean(selected.intersection(approved));
  }

  void _autoClean() {
    if (_library.policy.mode == CleanupMode.manual) return;
    clean(preview(_library.policy).map((p) => p.hash).toSet(), automatic: true);
  }

  /// Returns the bytes released, or null when a cleanup error needs attention.
  int? clean(Set<String> hashes, {bool automatic = false}) {
    if (!automatic && _busy) throw const ImportFailure('请等待导入完成');
    final inUse = protected;
    var failed = 0, freed = 0;
    for (final hash in hashes) {
      final item = _library.find(hash);
      if (item == null ||
          !item.cached ||
          item.appId == null ||
          inUse.contains(hash)) {
        continue;
      }
      try {
        freed += _store.remove(item);
      } on FileSystemException {
        failed++;
      }
    }
    if (failed > 0) {
      _message = '已释放 $freed 字节，$failed 个文件无法删除，请解除占用后重试';
    } else if (!automatic) {
      _message = null;
    } else if (freed > 0) {
      _message = '已释放 $freed 字节';
    }
    _refresh();
    return failed == 0 ? freed : null;
  }
}
