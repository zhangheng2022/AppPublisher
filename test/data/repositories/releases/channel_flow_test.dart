import 'dart:convert';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/review.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/live_fixture.dart';
import '../../fixtures/review_fixture.dart';
import '../../fixtures/package_fixtures.dart';

void main() {
  late ReviewFixture f;
  setUp(() => f = ReviewFixture()..open());
  tearDown(() async {
    await f.dispose();
    expect(f.unexpected, isEmpty);
  });
  Future<void> send([TaskPhase expected = TaskPhase.submitted]) async {
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    final q = f.local.queue;
    for (int i = 0; i < 5 && !q.tasks.job(1).phase.terminal; i++) {
      q.tasks.db.execute('UPDATE release_jobs SET due=0');
      await q.tick();
    }
    expect(q.tasks.job(1).phase, expected);
  }

  test('应用宝纯 ARM64 明确不传 32 位包', () async {
    await f.bindOnline(
      Market.tencent,
      await f.add('arm.apk', {
        ...apk(),
        'lib/arm64-v8a/a.so': [1],
      }),
    );
    await send();
    final p = f.calls('update_app').single.bodyFields;
    expect(p['apk64_flag'], '1');
    expect(p['apk32_flag'], '2');
  });
  test('vivo 签名声明与空业务码', () async {
    await f.bindOnline(Market.vivo, await f.add('pine.apk', apk()));
    expect(f.calls('rest').first.bodyFields['sign_method'], 'HMAC-SHA256');
    f.intercept = (r) async => r.url.path.endsWith('rest')
        ? reply({...(f.respond(r) as Map<String, dynamic>), 'subCode': ''})
        : null;
    expect((await f.repo.check(1)).included, hasLength(1));
  });
  test('华为按列表绑定，升级驳回后更换新构建', () async {
    await f.bindOnline(Market.huawei, await f.add('pine.apk', apk()));
    await send();
    expect(
      (jsonDecode(body(f.calls('app-file-info').single))
          as Map<String, dynamic>)['files'],
      isA<List<dynamic>>(),
    );
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {
              'defaultLang': 'zh-CN',
              'releaseState': 8,
              'versionCode': 25,
              'onShelfVersionCode': 1,
            },
            'languages': [
              {'lang': 'zh-CN'},
            ],
          })
        : null;
    await f.local.queue.refreshReview(1);
    final rev = f.local.queue.tasks.job(1).review!;
    expect(rev.stage, ReviewStage.rejected);
    final p = await f.add('fixed.apk', apk(version: '2.6', code: 26));
    final d = f.repo.repair(
      1,
      revision: f.repo.read(1).revision,
      reviewRevision: rev.revision,
      replace: true,
    );
    d.rows.single.first = p.hash;
    f.repo.save(d);
    expect((await f.repo.check(1)).included, hasLength(1));
  });
  test('双包不同构建不能以单包证据确认在架', () async {
    final a = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/a.so': [1],
    });
    final b = await f.add('64.apk', {
      ...apk(code: 26),
      'lib/arm64-v8a/a.so': [2],
    });
    await f.bindOnline(Market.oppo, a);
    final d = f.repo.read(1);
    d.rows.single
      ..dual = true
      ..first = a.hash
      ..second = b.hash;
    f.repo.save(d);
    expect((await f.repo.check(1)).included, hasLength(1));
    await send(TaskPhase.unknown);
    f.local.queue.resolveManually(1, pkg, '25 / 26', submitted: true);
    f.intercept = f.status;
    await f.local.queue.refreshReview(1);
    expect(f.local.queue.tasks.job(1).review!.stage, ReviewStage.unknown);
  });
  test('荣耀介绍缺失时阻止提审', () async {
    await f.bindOnline(Market.honor, await f.add('pine.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('get-app-detail')) return null;
      final info = jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      final data = info['data'] as Map<String, dynamic>;
      data['languageInfo'] = [
        {'languageId': 'zh-CN', 'appName': name},
      ];
      return reply(info);
    };
    expect(
      (await f.repo.check(1)).results.single.errors.single,
      contains('简介'),
    );
  });
  test('OPPO 仅电子版权证书也能预检', () async {
    await f.bindOnline(Market.oppo, await f.add('pine.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/app/info')) return null;
      final info = jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      final data = info['data'] as Map<String, dynamic>;
      data['copyright_url'] = '';
      data['electronic_cert_url'] = art;
      return reply(info);
    };
    expect(
      (await f.repo.check(1)).included.single.extras['copyright_url'],
      art,
    );
  });
  test('安卓跨商店版本不一致需确认', () async {
    final a = await f.add('a.apk', apk());
    await f.bindOnline(Market.honor, a);
    final b = await f.add('b.apk', apk(code: 26, version: '2.6'));
    await f.bindOnline(Market.tencent, b);
    final d = f.repo.read(1);
    d.rows.first.first = a.hash;
    d.rows.last.first = b.hash;
    f.repo.save(d);
    final p = await f.repo.check(1);
    expect(p.included, hasLength(2));
    expect(p.versionRisk, true);
  });
}
