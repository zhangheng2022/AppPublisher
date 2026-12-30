import 'dart:convert';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/review.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_publisher/data/repositories/packages/package_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

  const time = '2099-06-01 10:30';
  const appointment = {releaseTimeKey: time, scheduleVerifiedKey: time};
  final utc = DateTime.utc(2099, 6, 1, 2, 30);

  for (final market in Market.values) {
    test('${market.label} 原生预约按北京时间转换，仅提审一次', () async {
      final file = market == Market.apple
          ? await f.add('app.ipa', ipa())
          : await f.add('app.apk', apk());
      await f.bindOnline(market, file, action: PublishAction.scheduled);
      final draft = f.repo.read(1);
      draft.rows.single.extras.addAll(appointment);
      f.repo.save(draft);
      await send();
      final job = f.local.queue.tasks.job(1);
      expect(job.extras[releaseTimeKey], time);
      switch (market) {
        case Market.huawei:
          expect(
            f.calls('app-submit').single.url.queryParameters['releaseTime'],
            '2099-06-01T10:30:00+0800',
          );
        case Market.honor:
          expect(
            jsonDecode(body(f.calls('submit-audit').single)),
            containsPair('releaseTime', '2099-06-01T10:30:00+0800'),
          );
        case Market.oppo:
          final fields = f.calls('upd').single.bodyFields;
          expect(fields, containsPair('sche_online_time', '$time:00'));
          expect(fields.containsKey(releaseTimeKey), isFalse);
        case Market.vivo:
          expect(
            f
                .calls('rest')
                .singleWhere((r) => body(r).contains('app.sync.update.app'))
                .bodyFields['scheOnlineTime'],
            '$time:00',
          );
        case Market.tencent:
          expect(
            f.calls('update_app').single.bodyFields['deploy_time'],
            '${utc.millisecondsSinceEpoch ~/ 1000}',
          );
        case Market.xiaomi:
          expect(
            body(f.calls('push').single),
            contains('"onlineTime":${utc.millisecondsSinceEpoch}'),
          );
        case Market.apple:
          final text = body(
            f.calls('appStoreVersions').singleWhere((r) => r.method == 'POST'),
          );
          expect(text, contains('"SCHEDULED"'));
          expect(text, contains(utc.toIso8601String()));
          await f.local.close();
          f.open();
          f.scheduled = utc;
          f.intercept = f.status;
          await f.local.queue.refreshReview(1);
          expect(
            f.local.queue.tasks.job(1).review!.stage,
            ReviewStage.scheduled,
          );
          expect(f.local.queue.tasks.job(1).review!.canRelease, isFalse);
          final late = ReleaseQueue(
            f.store,
            live: f.live,
            clock: () => utc.add(const Duration(days: 1)),
          );
          await late.refreshReview(1);
          expect(late.tasks.job(1).review!.stage, ReviewStage.processing);
          f.state = 'READY_FOR_DISTRIBUTION';
          await late.refreshReview(1);
          expect(late.tasks.job(1).review!.stage, ReviewStage.listed);
          expect(f.calls('appStoreVersionReleaseRequests'), isEmpty);
          expect(
            f.calls('appStoreVersions').where((r) => r.method == 'POST'),
            hasLength(1),
          );
          late.close();
      }
    });
  }

  test('暂存后预约必须重新确认有效时间及资格，记录与重试时间独立', () async {
    await f.bindOnline(
      Market.honor,
      await f.add('app.apk', apk()),
      action: PublishAction.upload,
    );
    await send(TaskPhase.staged);
    final q = f.local.queue;
    void schedule(Map<String, String> fields) =>
        q.submit(1, PublishAction.scheduled, '修复已知问题', details: fields);
    for (final date in ['2099-02-29 12:00', '2001-01-01 10:00', '', time]) {
      expect(() => schedule({releaseTimeKey: date}), throwsA(isA<Exception>()));
    }
    expect(f.calls('submit-audit'), isEmpty);
    schedule(appointment);
    expect(q.tasks.job(1).extras[releaseTimeKey], time);
    await q.tick();
    await q.tick();
    expect(f.calls('submit-audit'), hasLength(1));
  });

  test('一次下载，三个目标复用同一摘要，确认预约后重启只回查', () async {
    const id = (platform: 'Android', identifier: pkg);
    var downloads = 0;
    final bytes = zip('${f.root.path}/input.apk', apk()).readAsBytesSync();
    final importer = PackageRepository(
      f.store,
      reader: f.packages.reader,
      transport: () => MockClient((r) async {
        downloads++;
        return http.Response.bytes(bytes, 200);
      }),
    );
    final app = importer.saveApp('松林', [id]);
    await importer.importUrl(
      'https://example.org/object?secret=private',
      app,
      id,
    );
    final hash = importer.state.batch.single.hash!;
    final file = f.repo.library.find(hash)!;
    for (final market in [Market.huawei, Market.honor, Market.vivo]) {
      await f.bindOnline(market, file, action: PublishAction.scheduled);
    }
    final d = f.repo.read(app);
    for (final row in d.rows) {
      row.extras.addAll(appointment);
      if (row.market == Market.honor) row.extras['intro'] = '更新应用介绍';
    }
    f.repo.save(d);
    final report = await f.repo.check(app);
    expect(report.included, hasLength(3));
    final batch = await f.repo.confirm(
      report,
      acceptSignature: true,
      acceptVersion: true,
    );
    final q = f.local.queue;
    for (int i = 0; i < 10; i++) {
      q.tasks.db.execute('UPDATE release_jobs SET due=0');
      await q.tick();
    }
    expect(body(f.calls('update-language-info').single), contains('更新应用介绍'));
    await f.local.close();
    f.open();
    f.intercept = f.status;
    for (final j in f.local.queue.tasks.batches(id: batch).single.jobs) {
      expect(j.files.single.hash, hash);
      expect(j.input.toString(), isNot(contains('private')));
      await f.local.queue.refreshReview(j.id);
      expect(f.local.queue.tasks.job(j.id).review!.stage, ReviewStage.listed);
    }
    expect(downloads, 1);
    expect(f.calls('app-submit'), hasLength(1));
    expect(f.calls('submit-audit'), hasLength(1));
    expect(
      f.requests.every((r) => !body(r).contains('secret=private')),
      isTrue,
    );
  });

  test('华为语言仅更新已选项，拒绝重复、未开通和后台变更', () async {
    await f.bindOnline(Market.huawei, await f.add('app.apk', apk()));
    var old = 'old';
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...(f.respond(r) as Map<String, dynamic>),
            'languages': [
              {'lang': 'zh-CN'},
              {'lang': 'en-US', 'newFeatures': old},
              {'lang': 'fr-FR'},
            ],
          })
        : null;
    final d = f.repo.read(1);
    expect(
      (await f.repo.materials(1, d.rows.single)).translations.values,
      contains('old'),
    );
    for (final bad in ['zh-CN=重复', 'ab=缺失', 'en-US=', 'en-US=a\nen-US=b']) {
      d.rows.single.extras[localizedNotes] = bad;
      f.repo.save(d);
      expect((await f.repo.check(1)).included, isEmpty);
    }
    d.rows.single.extras[localizedNotes] = 'en-US=Fixes';
    f.repo.save(d);
    final preview = await f.repo.check(1);
    old = 'changed';
    await expectLater(
      f.repo.confirm(preview, acceptSignature: true, acceptVersion: true),
      throwsA(anything),
    );
    await send();
    expect(f.calls('app-language-info').map(body), hasLength(2));
    expect(body(f.calls('app-language-info').last), contains('Fixes'));
  });

  test('小米截图校验数量、方向和尺寸，按序随包推送', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    final d = f.repo.read(1), img = samplePng(1080, 1920);
    final extra = d.rows.single.extras;
    extra['screenshot_1'] = img;
    extra['screenshot_3'] = img;
    f.repo.save(d);
    expect((await f.repo.check(1)).included, isEmpty);
    for (final bad in [extra['icon']!, samplePng(1920, 1080), 'broken']) {
      extra['screenshot_2'] = bad;
      f.repo.save(d);
      expect((await f.repo.check(1)).included, isEmpty);
    }
    extra['screenshot_2'] = img;
    f.repo.save(d);
    await send();
    final text = body(f.calls('push').single);
    expect(text, contains('name="screenshot_1"'));
    expect(
      text.indexOf('screenshot_3'),
      greaterThan(text.indexOf('screenshot_2')),
    );
  });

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
    var upload = 0;
    f.intercept = (r) async => r.url.path.endsWith('/post')
        ? reply({
            'errno': 0,
            'data': {'url': 'https://assets.heytap.com/${++upload}.apk'},
          })
        : null;
    final d = f.repo.read(1);
    d.rows.single
      ..dual = true
      ..first = a.hash
      ..second = b.hash;
    f.repo.save(d);
    expect((await f.repo.check(1)).included, hasLength(1));
    await send(TaskPhase.processing);
    f.local.queue.tasks.checkpoint(1, 'pollStart', '1');
    f.local.queue.tasks.db.execute('UPDATE release_jobs SET due=0');
    await f.local.queue.tick();
    expect(f.local.queue.tasks.job(1).phase, TaskPhase.unknown);
    f.local.queue.resolveManually(1, pkg, '25 / 26', submitted: true);
    f.requests.clear();
    f.intercept = f.status;
    await f.local.queue.refreshReview(1);
    expect(f.local.queue.tasks.job(1).review!.stage, ReviewStage.unknown);
    expect(f.calls('multi-info'), hasLength(1));
    f.intercept = (r) async => reply({
      'errno': 0,
      'data': {
        'pkg_name': pkg,
        'pkg_symbol': 1,
        'apk_info': {
          'a': {'version_code': '25', 'cpu_code': '32', 'audit_status': '111'},
          'b': {'version_code': '26', 'cpu_code': '64', 'audit_status': '111'},
        },
      },
    });
    await f.local.queue.refreshReview(1);
    expect(f.local.queue.tasks.job(1).review!.stage, ReviewStage.listed);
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
  test('OPPO 识别驳回并保留意见', () async {
    await f.submit(Market.oppo);
    f.intercept = (r) async => r.url.path.endsWith('app/info')
        ? reply({
            'errno': 0,
            'data': {
              'pkg_name': pkg,
              'version_code': 25,
              'audit_status': '444',
              'audit_status_name': '审核不通过',
              'refuse_reason': '补充资料',
            },
          })
        : null;
    await f.local.queue.refreshReview(1);
    expect(f.local.queue.tasks.job(1).review!.stage, ReviewStage.rejected);
  });
  test('Apple 仅显式同意后接管匹配的草稿', () async {
    await f.bindOnline(Market.apple, await f.add('draft.ipa', ipa()));
    f.intercept = (r) async {
      if (r.url.queryParameters['filter[appVersionState]']?.startsWith(
            'PREPARE',
          ) ==
          true) {
        return reply({
          'data': [
            {
              'id': 'draft',
              'attributes': {
                'versionString': '2.5',
                'platform': 'IOS',
                'appVersionState': 'PREPARE_FOR_SUBMISSION',
              },
              'relationships': {
                'build': {'data': null},
              },
            },
          ],
        });
      }
      if (r.url.path.endsWith('/draft')) {
        return reply({
          'data': {'id': 'draft'},
        });
      }
      return null;
    };
    final p = await f.repo.check(1);
    expect(p.resumesDraft, isTrue);
    await expectLater(
      f.repo.confirm(p, acceptSignature: true, acceptVersion: true),
      throwsA(isA<DraftError>()),
    );
    await f.repo.confirm(
      p,
      acceptSignature: true,
      acceptVersion: true,
      acceptDraft: true,
    );
    final q = f.local.queue;
    for (int i = 0; i < 4; i++) {
      q.tasks.db.execute('UPDATE release_jobs SET due=0');
      await q.tick();
    }
    expect(f.calls('draft').single.method, 'PATCH');
    expect(q.tasks.job(1).phase, TaskPhase.submitted);
  });
  test('OPPO 只读令牌失效限重试一次', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    int count = 0;
    f.intercept = (r) async => r.url.path.endsWith('/app/info') && count++ == 0
        ? reply({'errno': 800003})
        : null;
    expect((await f.repo.check(1)).included, hasLength(1));
    expect(count, 2);
    expect(f.calls('token'), hasLength(2));
  });
  test('vivo 已撤回停止轮询并解除后续版本阻塞', () async {
    await f.submit(Market.vivo);
    f.intercept = (r) async => reply({
      'code': 0,
      'data': {'packageName': pkg, 'versionCode': '25', 'status': '5'},
    });
    await f.local.queue.refreshReview(1);
    final tasks = f.local.queue.tasks;
    expect(tasks.job(1).review!.stage, ReviewStage.withdrawn);
    expect(tasks.reviewing('vivo', pkg, pkg), isFalse);
  });
  test('Apple 出口合规待办', () async {
    await f.submit(Market.apple, manual: true);
    f.state = 'WAITING_FOR_EXPORT_COMPLIANCE';
    await f.local.queue.refreshReview(1);
    expect(f.local.queue.tasks.job(1).review!.stage, ReviewStage.compliance);
  });

  test('荣耀送审失联后不能用同构建的另一申请认领受理', () async {
    await f.bindOnline(Market.honor, await f.add('app.apk', apk()));
    f.intercept = (r) async {
      if (r.url.path.endsWith('submit-audit')) throw const FormatException();
      if (r.url.path.endsWith('get-app-current-release') &&
          f.calls('submit-audit').isNotEmpty) {
        return reply({
          'code': 0,
          'data': {'releaseId': 'other', 'versionCode': 25, 'auditResult': 1},
        });
      }
      return null;
    };
    await send(TaskPhase.unknown);
    await f.local.close();
    f.open();
    f.local.queue.reconcile(1);
    await f.local.queue.tick();
    expect(f.local.queue.tasks.job(1).phase, TaskPhase.unknown);
    expect(f.calls('submit-audit'), hasLength(1));
  });
  test('荣耀使用对应申请的审核意见', () async {
    await f.submit(Market.honor);
    f.intercept = (r) async => r.url.path.endsWith('get-audit-result')
        ? reply({
            'code': 0,
            'data': [
              {'releaseId': 'review', 'auditResult': 2, 'auditMessage': '补充资料'},
            ],
          })
        : f.status(r);
    await f.local.queue.refreshReview(1);
    final rev = f.local.queue.tasks.job(1).review!;
    expect(rev.stage, ReviewStage.rejected);
    expect(rev.detail, contains('补充资料'));
    expect(f.calls('get-audit-result'), hasLength(1));
  });
  test('荣耀历史申请缺少审核意见时不使用后续申请的原因', () async {
    await f.submit(Market.honor);
    f.intercept = (r) async => switch (r.url.pathSegments.last) {
      'get-app-current-release' => reply({
        'code': 0,
        'data': {
          'releaseId': 'other',
          'auditResult': 2,
          'auditMessage': '其他版本原因',
        },
      }),
      'get-audit-result' => reply({
        'code': 0,
        'data': [
          {'releaseId': 'review', 'auditResult': 2},
        ],
      }),
      _ => await f.status(r),
    };
    await f.local.queue.refreshReview(1);
    final review = f.local.queue.tasks.job(1).review!;
    expect(review.stage, ReviewStage.rejected);
    expect(review.detail, isNot(contains('其他版本原因')));
  });
  test('小米包版本与在架版本分离', () async {
    await f.bindOnline(Market.xiaomi, await f.add('pine.apk', apk()));
    f.intercept = (r) async => r.url.path.endsWith('query')
        ? reply({
            'result': 0,
            'updateVersion': true,
            'packageInfo': {
              'suitableType': 0,
              'appName': name,
              'packageName': pkg,
              'versionCode': 24,
              'versionName': '2.4',
              'onlineVersionCode': 22,
            },
          })
        : null;
    final p = await f.repo.check(1);
    expect(p.included.single.toJson()['onlineBuild'], '22');
  });
  test('应用宝无版本驳回仅作提示', () async {
    await f.submit(Market.tencent);
    f.intercept = (r) async => r.url.path.endsWith('query_app_update_status')
        ? reply({'ret': 0, 'audit_status': 2, 'audit_reason': '补充资料'})
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(f.local.queue.tasks.job(1).review!.stage, ReviewStage.unknown);
    expect(f.local.queue.tasks.job(1).review!.detail, contains('补充资料'));
  });
}
