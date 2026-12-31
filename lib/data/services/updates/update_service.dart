import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'windows_update.dart';

const _repo = 'zhangheng2022/AppPublisher';
const _setup = 'AppPublisher-Setup.exe';
const _manifest = 'windows-x64.p7m';
const _headers = {'User-Agent': 'AppPublisher-Windows'};

class _RateLimited implements Exception {}

final _version = RegExp(
  r'^(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})(?:-beta\.([1-9]\d{0,8}))?(?:\+([1-9]\d{0,4}))?$',
);

RegExpMatch? _windowsVersion(String value) {
  final match = _version.firstMatch(value);
  if (match == null) return null;
  for (final field in [1, 2, 3, 5]) {
    if (int.parse(match[field] ?? '0') > 65535) return null;
  }
  return match;
}

// A release tag identifies one immutable build. Build metadata has no precedence.
bool newerVersion(String current, String next, {bool followChannel = true}) {
  final a = _windowsVersion(current), b = _windowsVersion(next);
  if (a == null ||
      b == null ||
      (followChannel && a[4] == null && b[4] != null)) {
    return false;
  }
  for (var i = 1; i <= 4; i++) {
    final left = int.parse(a[i] ?? '1000000000');
    final right = int.parse(b[i] ?? '1000000000');
    if (left != right) return right > left;
  }
  return false;
}

class UpdateOffer {
  UpdateOffer._(this.version, this.notes, this.size, this.digest);
  final String version, notes, digest;
  final int size;
  String get tag => version.split('+').first;

  factory UpdateOffer.parse(String json, String expectedTag) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    final version = data['version'] as String;
    final size = data['size'] as int;
    final digest = data['sha256'] as String;
    final notes = data['notes'] as String;
    if (data['product'] != 'AppPublisher' ||
        data['platform'] != 'windows-x64' ||
        _windowsVersion(version)?[5] == null ||
        version.split('+').first != expectedTag ||
        data['channel'] != (version.contains('-beta.') ? 'beta' : 'stable') ||
        notes.trim().isEmpty ||
        notes.length > 4000 ||
        size <= 0 ||
        size > 512 * 1024 * 1024 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('更新清单不匹配');
    }
    return UpdateOffer._(version, notes, size, digest);
  }
}

class UpdateService {
  static final releases = Uri.https('github.com', '/$_repo/releases');

  UpdateService(
    this.root,
    this.current,
    this.client, {
    this.verify = verifyManifest,
    this.checkFile = checkInstaller,
  });
  final Directory root;
  final String current;
  final http.Client client;
  // Release downloads can lose the connection during the redirect to GitHub storage.
  late final _downloads = RetryClient(
    client,
    retries: 1,
    whenError: (error, _) =>
        error is IOException || error is http.ClientException,
  );
  final Future<String> Function(File) verify;
  final Future<void> Function(File, String) checkFile;

  // Only the Setup installation has this marker. ZIP, debug and test runs stay offline.
  static UpdateService? installed() {
    if (!Platform.isWindows ||
        Platform.environment['APP_PUBLISHER_OFFLINE'] == '1') {
      return null;
    }
    final dir = File(Platform.resolvedExecutable).parent;
    final marker = File(p.join(dir.path, 'version.txt'));
    if (p.basename(dir.path) != 'current' || !marker.existsSync()) return null;
    final version = marker.readAsStringSync().trim();
    if (_windowsVersion(version)?[5] == null) throw const FormatException();
    return UpdateService(
      Directory(p.join(dir.parent.path, 'updates')),
      version,
      http.Client(),
    );
  }

  File get settings => File(p.join(root.path, 'preferences.json'));
  File get failure => File(p.join(root.path, 'failed'));
  File get setup => File(p.join(root.path, _setup));
  bool enabled = true;
  DateTime? checked;
  DateTime? _retryAt;
  bool get rateLimited => _retryAt?.isAfter(DateTime.now()) ?? false;
  bool checkedFeed = false;

  void load() {
    root.createSync(recursive: true);
    final verified = Directory(p.join(root.path, 'verified-old'));
    if (verified.existsSync()) verified.deleteSync(recursive: true);
    if ([
      'previous',
      'copying',
    ].any((name) => Directory(p.join(root.path, name)).existsSync())) {
      failure.writeAsStringSync('repair');
    }
    if (!settings.existsSync()) return;
    final data =
        jsonDecode(settings.readAsStringSync()) as Map<String, dynamic>;
    enabled = data['enabled'] as bool;
    checked = DateTime.tryParse(data['checked'] as String);
  }

  void save(bool value, DateTime? date) {
    File('${settings.path}.tmp')
      ..writeAsStringSync(
        jsonEncode({
          'enabled': value,
          'checked': date?.toIso8601String() ?? '',
        }),
        flush: true,
      )
      ..renameSync(settings.path);
    enabled = value;
    checked = date;
  }

  static const checkInterval = Duration(hours: 4);

  Duration? nextCheckIn(DateTime now) {
    if (!enabled) return null;
    final last = checked;
    if (last == null || last.isAfter(now)) return Duration.zero;
    final remaining = checkInterval - now.difference(last);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  Uri _asset(String tag, String file) =>
      Uri.https('github.com', '/$_repo/releases/download/v$tag/$file');

  Stream<List<int>> _get(Uri uri, int limit) async* {
    final request = http.Request('GET', uri)..headers.addAll(_headers);
    final source = uri.host == 'api.github.com' ? client : _downloads;
    final response = await source
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200 || (response.contentLength ?? 0) > limit) {
      await response.stream.listen(null).cancel();
      final headers = response.headers;
      if (uri.host == 'api.github.com' &&
          (response.statusCode == 429 ||
              response.statusCode == 403 &&
                  (headers['x-ratelimit-remaining'] == '0' ||
                      headers.containsKey('retry-after')))) {
        final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '') ?? 0;
        final delay = int.tryParse(headers['retry-after'] ?? '') ?? 60;
        final now = DateTime.now();
        final seconds = (reset - now.millisecondsSinceEpoch ~/ 1000).clamp(
          delay.clamp(1, 86400),
          86400,
        );
        _retryAt = now.add(Duration(seconds: seconds));
        throw _RateLimited();
      }
      throw const HttpException('更新源不可用');
    }
    var received = 0;
    await for (final bytes in response.stream.timeout(
      const Duration(seconds: 30),
    )) {
      received += bytes.length;
      if (received > limit) throw const FormatException();
      yield bytes;
    }
  }

  Future<String> _apiVersion() async {
    var best = current;
    for (var page = 1; ; page++) {
      final uri = Uri.https('api.github.com', '/repos/$_repo/releases', {
        'per_page': '100',
        'page': '$page',
      });
      final entries = jsonDecode(
        await utf8.decoder.bind(_get(uri, 8 << 20)).join(),
      ) as List<dynamic>;
      for (final entry in entries.cast<Map<String, dynamic>>()) {
        final tag = entry['tag_name'];
        if (tag is! String || !tag.startsWith('v') || entry['draft'] != false) {
          continue;
        }
        final v = tag.substring(1);
        if (!newerVersion(current, v) ||
            v.contains('+') ||
            entry['prerelease'] != v.contains('-beta.')) {
          continue;
        }
        final files = (entry['assets'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .map((a) => a['name'])
            .toSet();
        if (files.contains(_setup) &&
            files.contains(_manifest) &&
            newerVersion(best, v, followChannel: false)) {
          best = v;
        }
      }
      if (entries.length < 100) break;
    }
    return best;
  }

  // The public feed lists recent tags only. Never use feed URLs as download targets.
  Future<String> _feedVersion() async {
    final uri = Uri.https('github.com', '/$_repo/releases.atom');
    final xml = await utf8.decoder.bind(_get(uri, 2 << 20)).join();
    final feed = XmlDocument.parse(xml).rootElement;
    const prefix = 'https://github.com/$_repo/releases/tag/v';
    final versions = <String>{};
    for (final entry in feed.findElements('entry').take(10)) {
      final link = entry.getElement('link')?.getAttribute('href');
      if (link == null || !link.startsWith(prefix)) continue;
      final version = link.substring(prefix.length);
      if (_windowsVersion(version) != null && !version.contains('+')) {
        versions.add(version);
      }
    }
    if (feed.name.local != 'feed' || versions.isEmpty) {
      throw const HttpException('无法读取发布订阅');
    }
    var best = current;
    for (final v in versions) {
      if (!newerVersion(current, v) ||
          !newerVersion(best, v, followChannel: false)) {
        continue;
      }
      if (await _exists(v, _manifest) && await _exists(v, _setup)) best = v;
    }
    return best;
  }

  Future<bool> _exists(String tag, String name) async {
    final response = await _downloads
        .head(_asset(tag, name), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) return false;
    if (response.statusCode != 200) throw const HttpException('无法检查更新附件');
    return true;
  }

  Future<String> _latestVersion() async {
    checkedFeed = false;
    if (!rateLimited) {
      try {
        return await _apiVersion();
      } on Exception catch (error) {
        if (error is! _RateLimited &&
            error is! IOException &&
            error is! http.ClientException &&
            error is! TimeoutException) {
          rethrow;
        }
      }
    }
    checkedFeed = true;
    return _feedVersion();
  }

  Future<UpdateOffer?> check() async {
    final best = await _latestVersion();
    if (best == current) return null;
    final file = File(p.join(root.path, _manifest));
    await _get(_asset(best, _manifest), 65536).pipe(file.openWrite());
    return UpdateOffer.parse(await verify(file), best);
  }

  Future<void> download(
    UpdateOffer offer,
    void Function(double) progress,
  ) async {
    final part = File('${setup.path}.part');
    try {
      var count = 0;
      await _get(_asset(offer.tag, _setup), offer.size)
          .map((bytes) {
            count += bytes.length;
            progress(count / offer.size);
            return bytes;
          })
          .pipe(part.openWrite());
      if (count != offer.size ||
          (await sha256.bind(part.openRead()).first).toString() !=
              offer.digest) {
        throw const FormatException('安装包摘要不匹配');
      }
      await part.rename(setup.path);
      await checkFile(setup, offer.digest);
    } finally {
      if (await part.exists()) await part.delete();
    }
  }
}
