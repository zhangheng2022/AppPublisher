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

import '../../fixtures/history_fixture.dart';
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
  void newDraft() {
    final draft = f.repo.read(1)..notes = '修正应用资料';
    final row = DraftTarget.select(
      f.accounts.state.links.single,
      f.accounts.state.accounts.single,
      f.repo.library,
    )..action = PublishAction.automatic;
    if (row.market == Market.xiaomi) row.extras['icon'] = samplePng(512, 512);
    if (row.market == Market.oppo) row.extras['test_desc'] = '无需测试账号';
    draft.rows.add(row);
    f.repo.save(draft);
  }

  Future<int> confirm() async => f.repo.confirm(
    await f.repo.check(1),
    acceptSignature: true,
    acceptVersion: true,
    acceptDraft: true,
  );

  void record(ReviewStage stage, {String note = ''}) => queue().recordReview(
    1,
    revision: review().revision,
    identifier: pkg,
    version: job().version,
    builds: job().builds,
    stage: stage,
    note: note,
  );
  test('应用宝无版本驳回必须后台核实，恢复后才能预检更高版本', () async {
    await f.submit(Market.tencent);
    final next = await f.add('next.apk', apk(version: '2.6', code: 26));
    f.intercept = (r) async => r.url.path.endsWith('query_app_update_status')
        ? reply({'ret': 0, 'audit_status': 2})
        : null;
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.unknown);
    newDraft();
    final draft = f.repo.read(1);
    draft.rows.single.first = next.hash;
    f.repo.save(draft);
    expect((await f.repo.check(1)).included, isEmpty);
    record(ReviewStage.rejected);
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('后台'),
    );
    f.intercept = null;
    expect((await f.repo.check(1)).included.single.origin, isNull);
    expect(f.calls('update_app'), isEmpty);
  });

  test('暂停的构建不阻塞同账号查审，重启后仍可核实', () async {
    await f.submit(Market.huawei);
    fillHistory(f, 2);
    final db = queue().tasks.db;
    db.execute('DELETE FROM reviews WHERE job=2');
    db.execute(
      "UPDATE release_jobs SET phase='processing',paused=1 WHERE id=2",
    );
    await restart();
    f.intercept = f.status;
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.listed);
    expect(queue().tasks.job(2).held, isTrue);
  });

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
    final intent = review().intent;
    final history = queue().events(1).map((event) => event.text).toList();
    queue().tasks.db.execute(
      'DROP TABLE pending_bindings; PRAGMA user_version=9',
    );
    await restart();
    expect(review().intent, intent);
    expect(queue().events(1).map((event) => event.text), history);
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
        : f.status(r);
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.unknown);
  });
  test('驳回只复制本目标，保留其他草稿，同号换包和升级均可关联', () async {
    await f.submit(Market.huawei);
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {
              'releaseState': 8,
              'defaultLang': 'zh-CN',
              'versionCode': 25,
              'onShelfVersionCode': 1,
              'auditReason': '补充说明',
            },
            'languages': [
              {'lang': 'zh-CN'},
            ],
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
    expect((await f.repo.check(1)).results.last.eligible, isTrue);
    final reused = await f.add('changed.apk', apk(version: '2.6', code: 25));
    copy.rows.last.first = reused.hash;
    f.repo.save(copy);
    final changed = (await f.repo.check(1)).results.last;
    expect(changed.errors, isEmpty);
    expect(changed.repeat?.id, 1);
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
      acceptVersion: true,
    );
    expect(queue().tasks.steps(2)['repairOf'], '1');
    expect(job().review!.stage, ReviewStage.rejected);
  });
  for (final note in [
    'password=fake123',
    'https://example.invalid/?k=fake',
    '旧操作说明',
    '无需测试账号',
  ]) {
    test('OPPO 驳回带回仅复用无需测试账号 $note', () async {
      await f.submit(Market.oppo);
      final db = queue().tasks.db;
      db.execute("UPDATE reviews SET stage='rejected' WHERE job=1");
      db.execute(
        r'''UPDATE mock_confirmations SET payload=json_set(payload,'$.targets[0].extras.test_desc',?)''',
        [note],
      );
      if (note.startsWith('http') || note == '旧操作说明') {
        db.execute(
          r'''UPDATE mock_confirmations SET payload=json_remove(payload,'$.targets[0].manualKeys')''',
        );
      }
      final original = db
          .select('SELECT payload FROM mock_confirmations')
          .single['payload'];
      f.repo.repair(
        1,
        revision: f.repo.read(1).revision,
        reviewRevision: review().revision,
        replace: false,
      );
      await restart();
      expect(
        f.repo.read(1).rows.single.extras['test_desc'],
        note == '无需测试账号' ? note : null,
      );
      expect(
        queue().tasks.db
            .select('SELECT payload FROM mock_confirmations')
            .single['payload'],
        original,
      );
    });
  }

  for (final (reason, legacy, want) in [
    ('补充图片', null, '补充图片'),
    ('修改说明', '旧原因', '修改说明'),
    ('  ', '旧原因', '旧原因'),
    ('https://example.invalid/?token=fake', '旧原因', '请在商店后台查看驳回原因'),
    ('假' * 301, null, '请在商店后台查看驳回原因'),
    (null, null, '其他原因'),
  ]) {
    test('vivo 驳回原因优先级与脱敏 $want ${reason?.length}', () async {
      await f.submit(Market.vivo);
      f.intercept = (r) async => r.url.path.endsWith('/rest')
          ? reply({
              'code': 0,
              'data': {
                'packageName': pkg,
                'versionCode': 25,
                'status': 4,
                'unPassReason': ?reason,
                'auditReason': ?legacy,
                if (reason == null) 'rejectReason': '其他原因',
              },
            })
          : null;
      await queue().refreshReview(1);
      expect(review().stage, ReviewStage.rejected);
      expect(review().detail, want);
      expect(
        queue().events(1).map((e) => e.text).join(),
        isNot(contains('fake')),
      );
    });
  }

  test('人工结束处理只关闭该待办，保留草稿和驳回证据，重启后不再查询', () async {
    await f.submit(Market.xiaomi);
    BatchGroup group() => queue().summary(1)!.group;
    void finish(int revision) => queue().finishRejection(1, revision: revision);
    record(ReviewStage.reviewing);
    expect(group(), BatchGroup.running);
    final old = review().revision;
    expect(() => finish(old), throwsA(isA<DraftError>()));
    record(ReviewStage.rejected, note: '补充截图');
    expect(group(), BatchGroup.attention);
    expect(() => finish(old), throwsA(isA<DraftError>()));
    final draft = f.repo.repair(
      1,
      revision: f.repo.read(1).revision,
      reviewRevision: review().revision,
      replace: false,
    );
    finish(review().revision);
    expect(() => finish(review().revision), throwsA(isA<DraftError>()));
    expect(() => record(ReviewStage.listed), throwsA(isA<DraftError>()));
    await restart();
    await queue().refreshReview(1);
    expect(f.requests, isEmpty);
    expect(group(), BatchGroup.finished);
    expect(queue().historyPage().pending, 0);
    expect(job().status, '已驳回 · 已结束处理');
    expect(queue().summary(1)!.summary, queue().batch(1)!.summary);
    expect(review().stage, ReviewStage.rejected);
    expect(review().detail, '补充截图');
    expect(queue().events(1).first.text, contains('已结束处理'));
    expect(f.repo.read(1).revision, draft.revision);
    expect(f.repo.read(1).rows.single.origin, 1);
  });

  for (final repair in [true, false]) {
    test('小米同号重提后旧驳回退出待办且不能阻塞后续版本，带回草稿=$repair', () async {
      await f.submit(Market.xiaomi);
      record(ReviewStage.rejected, note: '修改说明');
      var online = 24;
      f.intercept = (r) async => r.url.path.endsWith('/query')
          ? reply({
              'result': 0,
              'updateVersion': true,
              'packageInfo': {
                'suitableType': 0,
                'packageName': pkg,
                'appName': name,
                'versionCode': 25,
                'versionName': '2.5',
                'onlineVersionCode': online,
              },
            })
          : null;
      final revision = review().revision;
      await queue().refreshReview(1);
      expect(review().revision, revision);
      expect(review().detail, '修改说明');
      if (repair) {
        f.repo.repair(
          1,
          revision: f.repo.read(1).revision,
          reviewRevision: revision,
          replace: false,
        );
      } else {
        newDraft();
      }
      await confirm();
      expect(queue().summary(1)!.group, BatchGroup.attention);
      await queue().tick();
      expect(queue().tasks.job(2).phase, TaskPhase.submitted);
      expect(queue().summary(1)!.group, BatchGroup.finished);
      expect(queue().summary(2)!.group, BatchGroup.running);
      expect(queue().activeByApp()[1]?.id, 2);
      online = 25;
      await queue().refreshReview(2);
      expect(queue().review(2)!.stage, ReviewStage.unknown);
      queue().recordReview(
        2,
        revision: queue().review(2)!.revision,
        identifier: pkg,
        version: queue().tasks.job(2).version,
        builds: '25',
        stage: ReviewStage.listed,
      );
      await restart();
      expect(queue().historyPage().pending, 0);
      expect(queue().activeByApp(), isEmpty);
      expect(review().resolution?.batch, 2);
      expect(job().status, '已驳回 · 已重新提交');
      expect(queue().summary(1)!.summary, queue().batch(1)!.summary);
      final requests = f.requests.length;
      await queue().refreshReview(1);
      expect(f.requests, hasLength(requests));
      expect(review().stage, ReviewStage.rejected);
      expect(() => record(ReviewStage.reviewing), throwsA(isA<DraftError>()));
      final next = await f.add('new.apk', apk(version: '2.6', code: 26));
      newDraft();
      final draft = f.repo.read(1);
      draft.rows.single.first = next.hash;
      f.repo.save(draft);
      expect((await f.repo.check(1)).included.single.origin, isNull);
    });
  }

  test('隐藏驳回记录后仍能预检已有修复草稿', () async {
    await f.submit(Market.xiaomi);
    record(ReviewStage.rejected);
    f.intercept = null;
    f.repo.repair(
      1,
      revision: f.repo.read(1).revision,
      reviewRevision: review().revision,
      replace: false,
    );
    queue().deleteBatches({1});
    await restart();
    expect(queue().historyPage().total, 0);
    expect((await f.repo.check(1)).included.single.origin, 1);
  });

  test('取消修复任务后原驳回仍可处理', () async {
    await f.submit(Market.xiaomi);
    record(ReviewStage.rejected);
    f.intercept = null;
    newDraft();
    await confirm();
    queue().cancel(2);
    expect(queue().summary(1)!.group, BatchGroup.attention);
    expect(review().resolution, isNull);
  });
  test('小米自动关联最近一次驳回，保留新资料，在架同号拦截，-92 停止推送', () async {
    await f.submit(Market.xiaomi);
    record(ReviewStage.rejected);
    newDraft();
    var online = 25;
    f.intercept = (r) async {
      if (r.url.path.endsWith('/query')) {
        return reply({
          'result': 0,
          'updateVersion': true,
          'packageInfo': {
            'suitableType': 0,
            'packageName': pkg,
            'appName': name,
            'versionCode': 25,
            'versionName': '2.5',
            'onlineVersionCode': online,
          },
        });
      }
      if (r.url.path.endsWith('/push') && f.calls('push').length == 2) {
        return reply({'result': -92});
      }
      return null;
    };
    expect((await f.repo.check(1)).included, isEmpty);
    online = 24;
    final result = (await f.repo.check(1)).included.single;
    expect(result.repeat?.id, 1);
    expect(result.notes, '修正应用资料');
    expect(f.repo.read(1).rows.single.origin, isNull);
    await confirm();
    await queue().tick();
    final second = queue().tasks.job(2);
    expect(second.phase, TaskPhase.submitted, reason: second.message);
    expect(second.origin, 1);
    queue().recordReview(
      2,
      revision: second.review!.revision,
      identifier: pkg,
      version: second.version,
      builds: second.builds,
      stage: ReviewStage.rejected,
    );
    newDraft();
    await confirm();
    expect(queue().tasks.job(3).origin, 2);
    await queue().tick();
    await queue().tick();
    expect(queue().tasks.job(3).phase, TaskPhase.blocked);
    expect(queue().summary(1)!.group, BatchGroup.finished);
    expect(queue().summary(2)!.group, BatchGroup.attention);
    expect(queue().tasks.job(3).message, contains('-92'));
    expect(f.calls('push'), hasLength(2));
  });

  for (final market in [
    Market.huawei,
    Market.honor,
    Market.oppo,
    Market.vivo,
    Market.tencent,
  ]) {
    test('${market.label} 在线匹配驳回后，同号原包可确认入队', () async {
      await f.submit(market);
      var status = 4;
      f.intercept = (r) async {
        final path = r.url.pathSegments.last;
        if (path == 'get-app-current-release') {
          return reply({
            'code': 0,
            'data': {
              'versionCode': 25,
              'releaseId': 'review',
              'auditResult': 2,
            },
          });
        }
        if (path == 'get-audit-result') {
          return reply({
            'code': 0,
            'data': [
              {'releaseId': 'review', 'auditResult': 2},
            ],
          });
        }
        if (path == 'query_app_update_status') {
          return reply({'ret': 0, 'audit_status': 2, 'version_code': 25});
        }
        if (path == 'app-info' ||
            path == 'info' ||
            path == 'rest' && body(r).contains('app.query.details')) {
          final response = f.respond(r)! as Json;
          final data = (response['appInfo'] ?? response['data']) as Json;
          final changes = switch (market) {
            Market.huawei => {'releaseState': 8, 'versionCode': 25},
            Market.oppo => {'audit_status': '444', 'version_code': 25},
            _ => {'status': status, 'versionCode': 25},
          };
          return reply({
            ...response,
            (path == 'app-info' ? 'appInfo' : 'data'): {...data, ...changes},
          });
        }
        return null;
      };
      await queue().refreshReview(1);
      expect(review().stage, ReviewStage.rejected, reason: review().error);
      newDraft();
      final check = (await f.repo.check(1)).results.single;
      expect(check.eligible, isTrue, reason: check.errors.toString());
      expect(check.origin, 1);
      await confirm();
      expect(queue().tasks.steps(2)['repairOf'], '1');
      if (market == Market.vivo || market == Market.honor) {
        await queue().tick();
        await queue().tick();
        expect(review().resolution?.batch, 2);
        expect(queue().summary(1)!.group, BatchGroup.finished);
        await queue().refreshReview(2);
        expect(queue().tasks.job(2).review!.stage, ReviewStage.unknown);
      }
      if (market == Market.vivo) {
        status = 2;
        await queue().refreshReview(2);
        expect(queue().tasks.job(2).review!.stage, ReviewStage.reviewing);
        await restart();
        status = 4;
        await queue().refreshReview(2);
        expect(queue().tasks.job(2).review!.stage, ReviewStage.rejected);
      }
    });
  }

  test('Apple 元数据驳回仅复用原草稿的有效构建', () async {
    await f.submit(Market.apple);
    f.state = 'METADATA_REJECTED';
    f.item = 'REJECTED';
    await queue().refreshReview(1);
    expect(review().stage, ReviewStage.rejected);
    newDraft();
    f.intercept = null;
    expect((await f.repo.check(1)).included, isEmpty);
    f.intercept = (r) async {
      if (r.url.path.endsWith('/version') && r.method == 'PATCH') {
        return reply({
          'data': {'id': 'version'},
        });
      }
      if (r.url.queryParameters['filter[appVersionState]']?.startsWith(
            'PREPARE',
          ) ==
          true) {
        return f.status(r);
      }
      return null;
    };
    final check = (await f.repo.check(1)).results.single;
    expect(check.eligible, isTrue, reason: check.errors.toString());
    expect(check.reuseBuild, 'build');
    await confirm();
    expect(queue().tasks.job(2).input['reuseBuild'], 'build');
    await queue().tick();
    expect(queue().tasks.job(2).phase, TaskPhase.submitted);
    expect(review().resolution?.batch, 2);
    expect(queue().summary(1)!.group, BatchGroup.finished);
    expect(f.calls('buildUploads'), isEmpty);
  });

  test('双包按架构和构建号一起匹配，单包不能沿用双包驳回记录', () async {
    final a = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/a.so': [1],
    });
    final b = await f.add('64.apk', {
      ...apk(),
      'lib/arm64-v8a/a.so': [2],
    });
    await f.bindOnline(Market.xiaomi, a);
    final draft = f.repo.read(1);
    draft.rows.single
      ..dual = true
      ..first = a.hash
      ..second = b.hash;
    f.repo.save(draft);
    await confirm();
    await queue().tick();
    record(ReviewStage.rejected);
    newDraft();
    expect((await f.repo.check(1)).included.single.origin, 1);
    final single = f.repo.read(1);
    single.rows.single
      ..dual = false
      ..first = b.hash
      ..second = null;
    f.repo.save(single);
    expect((await f.repo.check(1)).included, isEmpty);
  });

  test('排队后原驳回改为已上架，重启后停止推送', () async {
    await f.submit(Market.xiaomi);
    record(ReviewStage.rejected);
    f.intercept = null;
    newDraft();
    await confirm();
    record(ReviewStage.listed);
    await restart();
    await queue().tick();
    expect(queue().tasks.job(2).phase, TaskPhase.blocked);
    expect(f.calls('push'), isEmpty);
  });

  test('预检后驳回记录变化，取消本次确认并保留草稿', () async {
    await f.submit(Market.xiaomi);
    record(ReviewStage.rejected);
    f.intercept = null;
    newDraft();
    final report = await f.repo.check(1);
    expect(report.included.single.origin, 1);
    record(ReviewStage.listed);
    await expectLater(
      f.repo.confirm(report, acceptSignature: true, acceptVersion: true),
      throwsA(isA<DraftError>()),
    );
    expect(f.repo.read(1).rows, hasLength(1));
    expect(f.calls('push'), isEmpty);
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
    expect(queue().tasks.db.userVersion, 12);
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
