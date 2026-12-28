import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/release_tasks.dart';
import 'package:app_publisher/data/repositories/release_queue.dart';
import 'package:app_publisher/data/review.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures.dart';
import '../live_fixture.dart';
import '../publish_fixture.dart';

Future<int> confirm(PublishFixture f, {bool live = false}) async =>
    f.repo.confirm(
      await f.repo.check(1, live: live),
      acceptSignature: true,
      acceptVersion: true,
      acceptPartial: true,
    );

void main() {
  for (final round in [1, 2]) {
    test('第 $round 轮，七个模拟渠道从导入到恢复、放行和驳回修复', () async {
      final f = PublishFixture()..open();
      addTearDown(f.dispose);
      f.vault.failRead = true;
      final ios = await f.add('演练.ipa', ipa());
      final android = await f.add('演练.apk', apk(), appId: 1);
      final draft = f.repo.read(1)..notes = '修复已知问题';
      for (final m in Market.values) {
        final row = await f.bind(m, m == Market.apple ? ios : android);
        row.action = switch (m) {
          Market.huawei ||
          Market.honor ||
          Market.tencent => PublishAction.automatic,
          _ => PublishAction.upload,
        };
        draft.rows.add(row);
      }
      f.repo.save(draft);
      final checked = await f.repo.check(1);
      expect(checked.included, hasLength(6));
      await expectLater(
        f.repo.confirm(
          checked,
          acceptSignature: true,
          acceptVersion: true,
          acceptPartial: false,
        ),
        throwsA(isA<DraftError>()),
      );
      expect(f.store.tasks.batches(), isEmpty);
      final batch = await confirm(f);
      expect(f.repo.read(1).rows.single.market, Market.xiaomi);
      var now = DateTime.utc(2026, 12, 1);
      var q = ReleaseQueue(f.store, clock: () => now);
      addTearDown(() => q.close());
      ReleaseTask job(Market market) => q.tasks
          .batches(id: batch)
          .single
          .jobs
          .singleWhere((j) => j.market == market);
      List<String> calls(Market market) => [
        for (final r in q.tasks.db.select(
          'SELECT step FROM simulated_calls WHERE job=? ORDER BY attempt',
          [job(market).id],
        ))
          r['step'] as String,
      ];
      Future<void> steps(int count) async {
        for (int i = 0; i < count; i++) {
          now = now.add(const Duration(seconds: 1));
          await q.tick();
          expect(q.error, isNull);
        }
      }

      void restart() {
        q.close();
        f.packages.close();
        f.open();
        q = ReleaseQueue(f.store, clock: () => now);
      }

      for (
        int i = 0;
        i < 100 && job(Market.tencent).phase != TaskPhase.unknown;
        i++
      ) {
        await steps(1);
      }
      expect(job(Market.tencent).phase, TaskPhase.unknown);
      restart();
      await steps(64);
      expect(calls(Market.huawei), ['single', 'review']);
      expect(calls(Market.honor), ['single', 'single', 'review']);
      expect(calls(Market.tencent), ['single', 'review']);
      expect(job(Market.tencent).phase, TaskPhase.submitted);
      for (final m in [Market.apple, Market.oppo, Market.vivo]) {
        expect(job(m).phase, TaskPhase.staged);
        expect(calls(m), ['single']);
      }
      now = now.add(const Duration(minutes: 11));
      restart();
      await steps(4);
      expect(job(Market.vivo).phase, TaskPhase.expired);
      expect(job(Market.oppo).phase, TaskPhase.staged);
      expect(calls(Market.vivo), ['single']);
      q.reupload(job(Market.vivo).id);
      final apple = job(Market.apple).id;
      q.submit(apple, PublishAction.manual, draft.notes);
      await steps(25);
      expect(calls(Market.vivo), ['single', 'single']);
      expect(calls(Market.oppo), ['single']);
      expect(calls(Market.apple), ['single', 'review']);
      for (int n = 0; n < 2; n++) {
        await q.refreshReview(apple);
        await q.refreshReview(job(Market.honor).id);
      }
      await q.releaseVersion(
        apple,
        revision: job(Market.apple).review!.revision,
      );
      restart();
      await q.refreshReview(apple);
      expect(job(Market.apple).review!.stage, ReviewStage.listed);
      expect(
        () => q.releaseVersion(
          apple,
          revision: job(Market.apple).review!.revision,
        ),
        throwsA(isA<DraftError>()),
      );
      expect(
        q.tasks.history(apple).where((e) => e.text.contains('已二次确认放行')),
        hasLength(1),
      );
      final old = job(Market.honor);
      expect(old.review!.stage, ReviewStage.rejected);
      final before = q.tasks.db.select('SELECT * FROM simulated_calls').length;
      final repair = f.repo.repair(
        old.id,
        revision: f.repo.read(1).revision,
        reviewRevision: old.review!.revision,
        replace: false,
      );
      expect(repair.rows.map((r) => r.market), [Market.xiaomi, Market.honor]);
      expect(repair.notes, draft.notes);
      repair.rows.last.first = (await f.add(
        '修复.apk',
        apk(version: '2.6', code: 26),
      )).hash;
      f.repo.save(repair);
      expect(
        (await f.repo.check(1)).included.single.target.market,
        Market.honor,
      );
      expect(
        q.tasks.db.select('SELECT * FROM simulated_calls'),
        hasLength(before),
      );
      repair.rows.removeLast();
      repair.rows.single.action = PublishAction.automatic;
      f.repo.save(repair);
      final mi = await confirm(f);
      await steps(20);
      final j = q.tasks.batches(id: mi).single.jobs.single;
      expect(j.market, Market.xiaomi);
      q.recordReview(
        j.id,
        revision: j.review!.revision,
        identifier: j.identifier,
        version: j.version,
        builds: j.builds,
        stage: ReviewStage.listed,
      );
      expect(q.tasks.batches(id: mi).single.summary, '人工核实在架 1');
      expect(calls(Market.huawei), ['single', 'review']);
      expect(calls(Market.tencent), ['single', 'review']);
      expect(f.vault.values, isEmpty);
    });
  }
  test('无匹配的接口请求必须由替身拒绝并记录', () async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    final account = await f.account(Market.huawei);
    final api = await f.store.live!.open(account);
    addTearDown(api.close);
    await expectLater(
      api.request('https://offline.invalid/unmatched'),
      throwsA(isA<StoreFailure>()),
    );
    expect(f.unexpected, ['GET /unmatched']);
    expect(f.requests, hasLength(1));
  });
  test('七个渠道真实请求实现仅访问替身，写入各一次，密钥和签名地址不落库', () async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    final ios = await f.add('离线.ipa', ipa());
    final android = await f.add('离线.apk', apk(), appId: 1);
    for (final m in Market.values) {
      await f.bindOnline(m, m == Market.apple ? ios : android);
    }
    final batch = await confirm(f, live: true);
    final q = f.packages.queue;
    List<ReleaseTask> jobs() => q.tasks.batches(id: batch).single.jobs;
    expect(jobs(), hasLength(7));
    for (int i = 0; i < 18 && jobs().any((j) => !j.phase.terminal); i++) {
      q.tasks.db.execute('UPDATE release_jobs SET due=0');
      await q.tick();
    }
    for (final job in jobs()) {
      expect(
        job.phase,
        TaskPhase.submitted,
        reason: '${job.market} ${job.message}',
      );
    }
    for (final path in [
      'review',
      'app-submit',
      'submit-audit',
      'upd',
      'push',
      'update_app',
    ]) {
      expect(
        f.calls(path).where((r) => r.method != 'GET'),
        hasLength(1),
        reason: path,
      );
    }
    expect(
      f.calls('rest').where((r) => body(r).contains('app.sync.update.app')),
      hasLength(1),
    );
    expect(f.unexpected, isEmpty);
    final contents = latin1.decode(
      f.root
          .listSync()
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('library.sqlite'))
          .readAsBytesSync(),
    );
    for (final marker in [token, key, 'private-url', 'BEGIN PRIVATE KEY']) {
      expect(contents.contains(marker), isFalse);
    }
  });
}
