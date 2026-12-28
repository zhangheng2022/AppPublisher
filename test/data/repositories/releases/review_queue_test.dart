import 'dart:async';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:app_publisher/data/models/review.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/package_fixtures.dart';
import '../../fixtures/live_fixture.dart';
import '../../fixtures/review_fixture.dart';

void main() {
  late ReviewFixture f;
  ReleaseQueue queue() => f.local.queue;
  ReleaseTask job() => queue().tasks.job(1);
  Review review() => job().review!;
  Future<void> restart() async {
    await f.local.close();
    f.open();
  }

  void due() => queue().tasks.db.execute('UPDATE reviews SET due=0');
  void record(ReviewStage stage, {String note = ''}) => queue().recordReview(
    1,
    revision: review().revision,
    identifier: pkg,
    version: job().version,
    builds: job().builds,
    stage: stage,
    note: note,
  );
  int releases() => f.calls('appStoreVersionReleaseRequests').length;
  Future<void> ready() async {
    await f.submit(Market.apple, manual: true);
    await queue().refreshReview(1);
    expect(review().canRelease, isTrue);
  }

  setUp(() => f = ReviewFixture()..open());
  tearDown(() async {
    await f.dispose();
    expect(f.unexpected, isEmpty);
  });
  for (final m in Market.values.where((m) => m != Market.xiaomi)) {
    test('${m.label} 已受理后补查实际在架，不需要原包，不重放写入', () async {
      await f.submit(m);
      if (m == Market.apple) f.state = 'READY_FOR_DISTRIBUTION';
      expect(review().stage, ReviewStage.submitted);
      f.store.copy(job().files.single.hash).deleteSync();
      due();
      await restart();
      await queue().tick();
      expect(review().stage, ReviewStage.listed, reason: review().error);
      expect(review().source, Evidence.store);
      expect(review().due, 0);
      final before = f.requests.length;
      await queue().tick();
      expect(f.requests, hasLength(before));
      expect(releases(), 0);
      expect(f.calls('file'), isEmpty);
      expect(queue().tasks.batches().single.summary, contains('接口确认在架 1'));
    });
    test('${m.label} 权限不足、损坏回包、未知状态和其他版本均不能确认在架', () async {
      await f.submit(m);
      final path = switch (m) {
        Market.apple => 'appStoreVersions',
        Market.huawei => 'app-info',
        Market.honor => 'get-app-current-release',
        Market.oppo => 'info',
        Market.vivo => 'rest',
        Market.tencent => 'query_app_update_status',
        Market.xiaomi => throw StateError('仅人工'),
      };
      for (final invalid in [
        http.Response(key, 403),
        http.Response('{', 200),
      ]) {
        f.intercept = (r) =>
            r.url.path.endsWith('/$path') ? Future.value(invalid) : f.status(r);
        await queue().refreshReview(1);
        expect(review().stage, ReviewStage.submitted);
        expect(review().error, isNotEmpty);
        expect(review().error, isNot(contains(key)));
        expect(review().checked, 0);
      }
      f.state = 'NEW_STATE';
      f.intercept = (r) async {
        if (!r.url.path.endsWith('/$path')) return f.status(r);
        if (m == Market.tencent) return reply({'ret': 0, 'audit_status': 99});
        final response = (await f.status(r))!;
        return http.Response(
          response.body.replaceAllMapped(
            RegExp(
              r'("(?:releaseState|auditResult|audit_status|status)":)"?[0-9]+"?',
            ),
            (m) => '${m[1]}99',
          ),
          200,
        );
      };
      await queue().refreshReview(1);
      expect(review().stage, ReviewStage.unknown, reason: review().error);
      f.state = 'READY_FOR_DISTRIBUTION';
      f.build = 'other';
      f.intercept = (r) async {
        final res = await f.status(r);
        return res == null
            ? null
            : http.Response(res.body.replaceAll(':25', ':24'), 200);
      };
      await queue().refreshReview(1);
      expect(review().stage, ReviewStage.unknown);
      expect(review().error, isEmpty);
      expect(releases(), 0);
    });
  }
  test('小米仅人工核实，构建不符拒绝，允许追加更正', () async {
    await f.submit(Market.xiaomi);
    expect(review().stage, ReviewStage.unknown);
    await queue().tick();
    expect(
      () => queue().recordReview(
        1,
        revision: 0,
        identifier: pkg,
        version: job().version,
        builds: '26',
        stage: ReviewStage.listed,
      ),
      throwsA(isA<DraftError>()),
    );
    expect(
      () => record(ReviewStage.listed, note: 'https://test/?token=bad'),
      throwsA(isA<DraftError>()),
    );
    record(ReviewStage.listed);
    expect(queue().tasks.batches().single.summary, contains('人工核实在架 1'));
    record(ReviewStage.rejected, note: '商店更正');
    expect(review().detail, '商店更正');
    expect(
      queue().tasks.history(1).where((e) => e.text.contains('人工核实')),
      hasLength(2),
    );
    expect(f.requests, isEmpty);
  });
  test('放行只发一次，受理后需核实可用地区，迟到结果不回退', () async {
    await ready();
    final revision = review().revision;
    final first = queue().releaseVersion(1, revision: revision);
    expect(
      () => queue().releaseVersion(1, revision: revision),
      throwsA(isA<DraftError>()),
    );
    await first;
    expect(review().stage, ReviewStage.processing);
    expect(review().receipt, 'release');
    expect(releases(), 1);
    f.state = 'READY_FOR_DISTRIBUTION';
    f.available = false;
    await queue().refreshReview(1);
    expect(review().stage, isNot(ReviewStage.listed));
    f.available = true;
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.listed);
    f.state = 'IN_REVIEW';
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.listed);
    expect(releases(), 1);
  });
  test('超过一天仍待放行，提示核对且不重发', () async {
    await ready();
    await queue().releaseVersion(1, revision: review().revision);
    queue().tasks.db.execute('UPDATE reviews SET intent=intent-86400000');
    await queue().refreshReview(1);
    expect(review().detail, contains('24 小时'));
    expect(review().canRelease, isFalse);
    expect(releases(), 1);
  });
  test('放行回执丢失且重启，待开发者放行也不能重复发送', () async {
    await ready();
    f.intercept = (r) async {
      if (r.method == 'POST') {
        expect(review().intent, isNotNull);
        throw TimeoutException(key);
      }
      return f.status(r);
    };
    await queue().releaseVersion(1, revision: review().revision);
    expect(review().stage, ReviewStage.releasing);
    expect(review().error, isNot(contains(key)));
    due();
    await restart();
    await queue().tick();
    expect(review().canRelease, isFalse);
    expect(
      () => queue().releaseVersion(1, revision: review().revision),
      throwsA(isA<DraftError>()),
    );
    f.state = 'READY_FOR_DISTRIBUTION';
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.listed);
    expect(releases(), 1);
  });
  test('放行前构建改变、后台已放行或账号撤权都不能写入', () async {
    await ready();
    f.build = 'other';
    await queue().releaseVersion(1, revision: review().revision);
    expect(review().stage, ReviewStage.unknown);
    f.build = 'build';
    await queue().refreshReview(1);
    f.state = 'PROCESSING_FOR_DISTRIBUTION';
    await queue().releaseVersion(1, revision: review().revision);
    expect(review().stage, ReviewStage.processing);
    f.state = 'PENDING_DEVELOPER_RELEASE';
    await queue().refreshReview(1);
    f.accounts.connect(f.accounts.state.find(1)!, false);
    await queue().releaseVersion(1, revision: review().revision);
    expect(review().error, isNotEmpty);
    expect(releases(), 0);
  });
  test('仅自动上架和人工核实均不构成放行授权', () async {
    await f.submit(Market.apple);
    await queue().refreshReview(1);
    expect(review().canRelease, isFalse);
    record(ReviewStage.listed);
    expect(
      () => queue().releaseVersion(1, revision: review().revision),
      throwsA(isA<DraftError>()),
    );
    f.state = 'IN_REVIEW';
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.conflict);
    expect(releases(), 0);
  });
  test('请求合并，限流不覆盖既有审核状态，手动刷新尊重限流', () async {
    await f.submit(Market.huawei);
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {
              'releaseState': 5,
              'versionCode': 25,
              'onShelfVersionCode': 1,
            },
          })
        : null;
    final a = queue().refreshReview(1), b = queue().refreshReview(1);
    expect(identical(a, b), isTrue);
    await a;
    expect(review().stage, ReviewStage.reviewing);
    expect(f.calls('app-info'), hasLength(1));
    final at = review().checked;
    f.intercept = (_) async =>
        http.Response('', 429, headers: {'retry-after': '180'});
    await queue().refreshReview(1);
    expect(review().error, isNotEmpty);
    expect(review().checked, at);
    expect(review().stage, ReviewStage.reviewing);
    expect(review().limited - queue().now, greaterThan(175000));
    expect(() => queue().refreshReview(1), throwsA(isA<DraftError>()));
  });
  test('双包仅一个版本匹配不能判为在架', () async {
    await f.submit(Market.vivo);
    final api = await f.live.open(f.accounts.state.find(1)!);
    addTearDown(api.close);
    final j = job()
      ..files.add(TransferFile('test', 'second.apk', '64', '2.5', '26', 10));
    expect((await api.reviewStatus(j)).stage, ReviewStage.unknown);
  });
  test('最后一步构建变化时不写入放行意图', () async {
    await ready();
    f.intercept = (r) async {
      if (r.url.queryParameters['filter[appVersionState]'] ==
          'PENDING_DEVELOPER_RELEASE') {
        f.build = 'replaced';
      }
      return f.status(r);
    };
    await queue().releaseVersion(1, revision: review().revision);
    expect(releases(), 0);
    expect(review().intent, isNull);
    expect(review().canRelease, isFalse);
  });
  test('到期补查，断网退避，关闭后停止', () async {
    await f.submit(Market.huawei);
    var time = review().due - 1;
    final q = ReleaseQueue(
      f.store,
      live: f.live,
      clock: () => DateTime.fromMillisecondsSinceEpoch(time),
    );
    await q.tick();
    expect(f.requests, isEmpty);
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {'versionCode': 25, 'releaseState': 5},
          })
        : null;
    time++;
    await q.tick();
    expect(review().stage, ReviewStage.reviewing);
    expect(review().due - time, inInclusiveRange(900000, 930000));
    time = review().due + 100000;
    f.intercept = (r) async => throw TimeoutException('offline');
    for (final ms in [60000, 120000]) {
      await q.tick();
      expect(review().stage, ReviewStage.reviewing);
      expect(review().due - time, ms);
      time += ms;
    }
    q.close();
    final count = f.requests.length;
    await q.tick();
    expect(f.requests, hasLength(count));
  });
  test('迟到的审核结果不能覆盖撤权', () async {
    await f.submit(Market.huawei);
    f.intercept = (r) async {
      if (r.url.path.endsWith('app-info')) {
        f.accounts.connect(f.accounts.state.find(1)!, false);
      }
      return f.status(r);
    };
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.submitted);
    expect(review().error, isNotEmpty);
    expect(review().due, 0);
  });
  test('荣耀其他申请不能作为本次在架证据', () async {
    await f.submit(Market.honor);
    f.intercept = (r) async => r.url.path.endsWith('get-app-current-release')
        ? reply({
            'code': 0,
            'data': {'releaseId': 'other', 'auditResult': 1, 'versionCode': 25},
          })
        : null;
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.unknown);
  });
  test('驳回只复制本目标，保留其他草稿，原构建阻断，修复后创建关联批次', () async {
    await f.submit(Market.huawei);
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {
              'releaseState': 8,
              'versionCode': 25,
              'onShelfVersionCode': 1,
              'auditReason': '补充说明',
            },
          })
        : null;
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.rejected);
    expect(review().detail, '补充说明');
    final p = await f.add('fixed.apk', apk(version: '2.6', code: 26));
    await f.bindOnline(Market.honor, p);
    final d = f.repo.read(1)..notes = '新通用说明';
    f.repo.save(d);
    final before = f.requests.length;
    PublishDraft repair(bool replace) => f.repo.repair(
      1,
      revision: f.repo.read(1).revision,
      reviewRevision: review().revision,
      replace: replace,
    );
    final copy = repair(false);
    expect(copy.notes, '新通用说明');
    expect(copy.rows.first.market, Market.honor);
    expect(copy.rows.last.notes, job().notes);
    expect(f.requests, hasLength(before));
    expect(() => repair(false), throwsA(isA<DraftError>()));
    expect((await f.repo.check(1)).results.last.eligible, isFalse);
    final reused = await f.add('changed.apk', apk(version: '2.6', code: 25));
    copy.rows.last.first = reused.hash;
    f.repo.save(copy);
    expect(
      (await f.repo.check(1)).results.last.errors,
      contains('原构建已提审，请选择修复后的新构建'),
    );
    final fixed = repair(true);
    fixed.rows.removeAt(0);
    fixed.rows.single.first = p.hash;
    f.repo.save(fixed);
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {
              'defaultLang': 'zh-CN',
              'releaseState': 0,
              'onShelfVersionCode': 1,
            },
            'languages': [
              {'lang': 'zh-CN'},
            ],
          })
        : null;
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptPartial: true,
      acceptVersion: true,
    );
    expect(queue().tasks.steps(2)['repairOf'], '1');
    expect(job().review!.stage, ReviewStage.rejected);
  });
  test('驳回原包已清理，草稿需重选，旧草稿修订不可覆盖新编辑', () async {
    await f.submit(Market.xiaomi);
    record(ReviewStage.rejected);
    f.store.copy(job().files.single.hash).deleteSync();
    final draft = f.repo.read(1)..notes = '保留这条编辑';
    final old = draft.revision;
    f.repo.save(draft);
    PublishDraft copy(int rev) => f.repo.repair(
      1,
      revision: rev,
      reviewRevision: review().revision,
      replace: false,
    );
    expect(() => copy(old), throwsA(isA<DraftError>()));
    final restored = copy(draft.revision);
    expect(restored.notes, '保留这条编辑');
    expect(restored.rows.single.first, isNull);
    expect(f.requests, isEmpty);
  });
  test('仍在审核时换包也不能绕过预检', () async {
    await f.submit(Market.huawei);
    final p = await f.add('new.apk', apk(version: '2.6', code: 26));
    final d = f.repo.read(1);
    d.rows.add(
      DraftTarget.select(
        f.accounts.state.links.single,
        f.accounts.state.accounts.single,
        f.repo.library,
      )..first = p.hash,
    );
    f.repo.save(d);
    expect((await f.repo.check(1)).included, isEmpty);
    expect(f.requests, isEmpty);
  });
  test('v6 历史迁移保留人工受理，重启不重复生成、不会自动外联', () async {
    await f.submit(Market.huawei);
    final db = queue().tasks.db;
    db.execute(
      "UPDATE release_jobs SET stopped=1;DROP TABLE reviews;ALTER TABLE draft_targets DROP COLUMN origin;PRAGMA user_version=6;",
    );
    await restart();
    expect(queue().tasks.db.userVersion, 10);
    expect(review().source, Evidence.manual);
    expect(review().stage, ReviewStage.unknown);
    await restart();
    await queue().tick();
    expect(queue().tasks.db.select('SELECT * FROM reviews'), hasLength(1));
    expect(f.requests, isEmpty);
  });
  test('迁移失败原库回滚', () async {
    final db = queue().tasks.db;
    db.execute(
      'DROP TABLE reviews;ALTER TABLE draft_targets DROP COLUMN origin;PRAGMA user_version=6;CREATE INDEX reviews ON apps(name)',
    );
    await f.local.close();
    expect(f.open, throwsA(isA<SqliteException>()));
    final raw = sqlite3.open('${f.root.path}/library.sqlite');
    expect(raw.userVersion, 6);
    expect(
      raw
          .select('PRAGMA table_info(draft_targets)')
          .any((r) => r['name'] == 'origin'),
      isFalse,
    );
    raw.execute('DROP INDEX reviews');
    raw.close();
    f.open();
  });
}
