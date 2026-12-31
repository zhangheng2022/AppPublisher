import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/data/services/updates/update_service.dart';
import 'package:app_publisher/ui/features/updates/update_controller.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('官网、更新器和 Windows 构建共享版本边界', () {
    final cases = jsonDecode(
      File('site/test/windows-versions.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    for (final entry in cases.entries) {
      for (final version in (entry.value as List).cast<String>()) {
        expect(
          newerVersion('0.0.0', version, followChannel: false),
          entry.key == 'valid',
          reason: version,
        );
      }
    }
  });
  test('渠道切换与版本排序', () {
    expect(newerVersion('0.1.0-beta.2+1', '0.1.0-beta.10'), isTrue);
    expect(newerVersion('0.1.0-beta.2', '0.1.0'), isTrue);
    expect(newerVersion('0.1.0', '0.2.0-beta.1'), isFalse);
    expect(newerVersion('0.1.0', '0.1.0+5'), isFalse);
    expect(newerVersion('0.1.0', '0.0.9'), isFalse);
    expect(newerVersion('0.1.0', '0.2.0-rc.1'), isFalse);
    expect(newerVersion('0.1.0', '0.10.0'), isTrue);
  });
  late Directory dir;
  late UpdateService api;
  late int requests;
  late bool validated;
  late bool interruptDownload;
  const bytes = [1, 2, 3];
  late List<int> payload;
  late Map<String, Object> manifest;
  setUp(() {
    dir = Directory.systemTemp.createTempSync();
    requests = 0;
    validated = false;
    interruptDownload = false;
    payload = bytes;
    manifest = {
      'product': 'AppPublisher',
      'platform': 'windows-x64',
      'version': '0.2.0+5',
      'notes': '修复安装问题',
      'sha256': sha256.convert(bytes).toString(),
      'size': 3,
      'channel': 'stable',
    };
    final client = MockClient((request) async {
      requests++;
      if (request.url.host == 'api.github.com') {
        return http.Response(
          jsonEncode([
            for (final version in [
              '0.1.0',
              '0.2.0-beta.2',
              '0.2.0',
              '0.3.0-beta.3',
            ])
              {
                'tag_name': 'v$version',
                'draft': false,
                'prerelease': version.contains('-beta.'),
                'assets': [
                  {'name': 'AppPublisher-Setup.exe'},
                  {'name': 'windows-x64.p7m'},
                ],
              },
          ]),
          200,
        );
      }
      expect(request.url.host, 'github.com');
      expect(request.url.path, contains('/v0.2.0/'));
      if (request.url.path.endsWith('.p7m')) {
        return http.Response('signed', 200);
      }
      if (interruptDownload) throw const SocketException('closed');
      return http.Response.bytes(payload, 200);
    });
    api = UpdateService(
      dir,
      '0.1.0+1',
      client,
      verify: (file) async {
        expect(file.readAsStringSync(), 'signed');
        return jsonEncode(manifest);
      },
      checkFile: (file, hash) async {
        expect(file.readAsBytesSync(), bytes);
        expect(hash, manifest['sha256']);
        validated = true;
      },
    )..load();
  });
  tearDown(() {
    api.client.close();
    dir.deleteSync(recursive: true);
  });

  test('跨午夜仍按四小时间隔检查，关闭后可手动检查，确认前不下载', () async {
    final now = DateTime(2026, 12, 28, 23);
    expect(api.nextCheckIn(now), Duration.zero);
    api.save(true, now);
    final restored = UpdateService(dir, api.current, api.client)..load();
    expect(
      restored.nextCheckIn(now.add(const Duration(hours: 1))),
      const Duration(hours: 3),
    );
    expect(
      restored.nextCheckIn(now.add(const Duration(hours: 4))),
      Duration.zero,
    );
    expect(
      restored.nextCheckIn(now.subtract(const Duration(hours: 1))),
      Duration.zero,
    );
    api.save(false, now);
    expect(api.nextCheckIn(now.add(const Duration(days: 1))), isNull);
    final controller = ProviderContainer.test().read(updatesProvider)
      ..start(api);
    expect(requests, 0);
    await controller.check();
    expect(controller.phase, UpdatePhase.available);
    expect(requests, 2);
    expect(api.setup.existsSync(), isFalse);
    await controller.download();
    expect(controller.phase, UpdatePhase.waiting);
    expect(controller.message, contains('请先完成当前操作'));
    expect(controller.canInstallNow, isFalse);
    expect(validated, isTrue);
    expect(requests, 3);
    expect(controller.progress, 1);
  });

  test('GitHub 配额耗尽时改查公开订阅，过滤渠道和缺失附件，仍校验清单', () async {
    const releases = 'https://github.com/zhangheng2022/AppPublisher/releases';
    var checks = 0;
    final limited = UpdateService(
      dir,
      api.current,
      MockClient((request) async {
        final url = request.url;
        if (url.host == 'api.github.com') {
          checks++;
          return http.Response(
            '',
            403,
            headers: {'x-ratelimit-remaining': '0'},
          );
        }
        if (url.toString() == '$releases.atom') {
          return http.Response('''
            <feed xmlns="http://www.w3.org/2005/Atom">
              <entry><link href="https://example.org/releases/tag/v9.0.0"/></entry>
              <entry><link href="$releases/tag/v0.4.0-beta.1"/></entry>
              <entry><link href="$releases/tag/v0.3.0"/></entry>
              <entry><link href="$releases/tag/v0.2.0"/></entry>
            </feed>''', 200);
        }
        expect(url.host, 'github.com');
        if (request.method == 'HEAD') {
          expect(url.path, anyOf(contains('/v0.3.0/'), contains('/v0.2.0/')));
          return http.Response(
            '',
            url.path.endsWith('/v0.3.0/AppPublisher-Setup.exe') ? 404 : 200,
          );
        }
        expect(url.toString(), '$releases/download/v0.2.0/windows-x64.p7m');
        return http.Response('signed', 200);
      }),
      verify: api.verify,
    );
    addTearDown(limited.client.close);
    expect((await limited.check())?.version, manifest['version']);
    manifest['channel'] = 'beta';
    await expectLater(limited.check(), throwsFormatException);
    expect(checks, 1);
    expect(limited.setup.existsSync(), isFalse);
  });

  test('429 时只报告近期发布，订阅异常不能误报最新', () async {
    var feed =
        '<feed><entry><link href="https://github.com/zhangheng2022/AppPublisher/releases/tag/v0.1.0"/></entry></feed>';
    final limited = UpdateService(
      dir,
      api.current,
      MockClient(
        (r) async => r.url.host == 'api.github.com'
            ? http.Response('', 429)
            : http.Response(feed, 200),
      ),
    )..save(false, null);
    final controller = ProviderContainer.test().read(updatesProvider)
      ..start(limited);
    await controller.check();
    expect(controller.phase, UpdatePhase.idle);
    expect(controller.message, contains('近期发布'));
    feed = '<html/>';
    await controller.check();
    expect(controller.phase, UpdatePhase.failed);
    expect(controller.message, contains('限流'));
  });

  test('GitHub 接口连接中断时通过订阅找到更新，仍核验清单且不自动下载', () async {
    const releases = 'https://github.com/zhangheng2022/AppPublisher/releases';
    for (final error in [
      const HandshakeException(),
      const SocketException('offline'),
      TimeoutException('timeout'),
      http.ClientException('closed'),
      const HttpException('503'),
    ]) {
      final service = UpdateService(
        dir,
        '0.1.0-beta.5+5',
        MockClient((request) async {
          if (request.url.host == 'api.github.com') throw error;
          if (request.url.toString() == '$releases.atom') {
            return http.Response(
              '<feed><entry><link href="$releases/tag/v0.2.0"/></entry></feed>',
              200,
            );
          }
          if (request.method == 'HEAD') return http.Response('', 200);
          expect(
            request.url.toString(),
            '$releases/download/v0.2.0/windows-x64.p7m',
          );
          return http.Response('signed', 200);
        }),
        verify: api.verify,
      );
      addTearDown(service.client.close);
      expect((await service.check())?.version, manifest['version']);
      expect(service.checkedFeed, isTrue);
      expect(service.setup.existsSync(), isFalse);
    }
  });

  test('接口和订阅都无法建立安全连接时提供发布页，恢复后可重新检查', () async {
    var offline = true;
    final service = UpdateService(
      dir,
      api.current,
      MockClient((r) async {
        requests++;
        if (offline) throw const HandshakeException();
        return http.Response('[]', 200);
      }),
    )..save(false, null);
    final controller = ProviderContainer.test().read(updatesProvider)
      ..start(service);
    await controller.check();
    expect(requests, 3);
    expect(controller.phase, UpdatePhase.failed);
    expect(controller.message, contains('安全连接'));
    expect(controller.networkFailure, isTrue);
    offline = false;
    await controller.check();
    expect(requests, 4);
    expect(controller.phase, UpdatePhase.idle);
    expect(controller.networkFailure, isFalse);
  });

  test('读取更新清单时握手中断只重试该请求，不重复检查或自动下载安装包', () async {
    final service = UpdateService(
      dir,
      api.current,
      MockClient((r) async {
        if (r.url.path.endsWith('.p7m') && requests == 1) {
          requests++;
          throw const HandshakeException();
        }
        return api.client.get(r.url);
      }),
      verify: api.verify,
    );
    addTearDown(service.client.close);
    expect((await service.check())?.version, manifest['version']);
    expect(requests, 3);
    expect(service.setup.existsSync(), isFalse);
  });

  test('下载中断可使用已核验的清单重试，校验失败必须重新检查', () async {
    api.save(false, null);
    final controller = ProviderContainer.test().read(updatesProvider)
      ..start(api);
    await controller.check();
    interruptDownload = true;
    await controller.download();
    expect(controller.canDownload, isTrue);
    expect(controller.networkFailure, isTrue);
    expect(File('${api.setup.path}.part').existsSync(), isFalse);
    interruptDownload = false;
    payload = [1, 2, 4];
    await controller.download();
    expect(requests, 5);
    expect(controller.canDownload, isFalse);
    expect(controller.networkFailure, isFalse);
    expect(controller.phase, UpdatePhase.failed);
    expect(validated, isFalse);
  });

  test('自动下载中关闭开关会清理临时文件，重新开启也不恢复本次安装', () async {
    final controller = ProviderContainer.test().read(updatesProvider);
    var cancelled = false;
    controller.addListener(() {
      if (controller.phase == UpdatePhase.downloading && !cancelled) {
        cancelled = true;
        controller.toggle();
        controller.toggle();
      }
    });
    controller.start(api);
    await controller.check(automatic: true);
    expect(api.enabled, isTrue);
    expect(controller.phase, UpdatePhase.idle);
    expect(requests, 3);
    expect(api.setup.existsSync(), isFalse);
    expect(File('${api.setup.path}.part').existsSync(), isFalse);
    expect(validated, isFalse);
  });

  test('安装包被替换或截断时不进入安装', () async {
    final offer = (await api.check())!;
    for (final data in [
      [1],
      [1, 2, 4],
      [1, 2, 3, 4],
    ]) {
      payload = data;
      await expectLater(api.download(offer, (_) {}), throwsA(anything));
      expect(api.setup.existsSync(), isFalse);
      expect(File('${api.setup.path}.part').existsSync(), isFalse);
      expect(validated, isFalse);
    }
  });

  test('拒绝版本、平台或渠道不符的清单', () async {
    for (final entry in {
      'version': '0.1.0+4',
      'channel': 'beta',
      'platform': 'windows-arm64',
    }.entries) {
      final old = manifest[entry.key]!;
      manifest[entry.key] = entry.value;
      await expectLater(api.check(), throwsFormatException);
      manifest[entry.key] = old;
    }
  });
  test('断网只影响更新检查，失败后仍遵守检查间隔', () async {
    final offline = UpdateService(
      dir,
      api.current,
      MockClient((_) async => http.Response('', 503)),
    );
    final controller = ProviderContainer.test().read(updatesProvider);
    final done = Completer<void>();
    controller.addListener(() {
      if (controller.phase == UpdatePhase.failed) done.complete();
    });
    controller.start(offline);
    await done.future.timeout(const Duration(seconds: 5));
    expect(controller.phase, UpdatePhase.failed);
    expect(
      offline.nextCheckIn(DateTime.now()),
      greaterThan(const Duration(hours: 3)),
    );
    expect(offline.setup.existsSync(), isFalse);
  });
}
