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
  const bytes = [1, 2, 3];
  late List<int> payload;
  late Map<String, Object> manifest;
  setUp(() {
    dir = Directory.systemTemp.createTempSync();
    requests = 0;
    validated = false;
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

  test('每天最多一次，选择关闭后仍可手动检查，确认前不下载', () async {
    final now = DateTime(2026, 12, 28, 23);
    expect(api.due(now), isTrue);
    api.save(true, now);
    expect(api.due(now.add(const Duration(minutes: 1))), isFalse);
    expect(api.due(now.add(const Duration(hours: 1))), isTrue);
    api.save(false, now);
    final restored = UpdateService(dir, api.current, api.client)..load();
    expect(restored.due(now.add(const Duration(days: 1))), isFalse);
    final controller = ProviderContainer.test().read(updatesProvider)
      ..start(api);
    expect(requests, 0);
    await controller.check();
    expect(controller.phase, UpdatePhase.available);
    expect(requests, 2);
    expect(api.setup.existsSync(), isFalse);
    await controller.download();
    expect(controller.phase, UpdatePhase.waiting);
    expect(validated, isTrue);
    expect(requests, 3);
    expect(controller.progress, 1);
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
  test('断网只影响更新检查，失败当日不会反复自动联网', () async {
    final offline = UpdateService(
      dir,
      api.current,
      MockClient((_) async => http.Response('', 503)),
    );
    final controller = ProviderContainer.test().read(updatesProvider)
      ..start(offline);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(controller.phase, UpdatePhase.failed);
    expect(offline.due(DateTime.now()), isFalse);
    expect(offline.setup.existsSync(), isFalse);
  });
}
