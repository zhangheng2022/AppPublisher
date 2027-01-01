import 'dart:io';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/data/fixtures/package_fixtures.dart';
import '../../test/data/fixtures/history_fixture.dart';
import '../../test/data/fixtures/live_fixture.dart';

void main() {
  test('含图批次每轮只解码同账号的首条到期任务', () async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    final file = await f.add('wait.apk', apk());
    await f.bindOnline(Market.xiaomi, file);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    final tasks = f.store.tasks;
    for (final count in [100, 1000]) {
      fillHistory(f, count);
      tasks.db.execute(
        "UPDATE release_jobs SET phase=CASE WHEN id%2=0 THEN 'processing' ELSE 'waiting' END,due=60000",
      );
      tasks.db.execute('UPDATE release_jobs SET due=59999 WHERE id=1');
      for (final (time, expected) in [(59998, 0), (59999, 1), (60000, count)]) {
        final samples = <int>[];
        var decoded = 0;
        for (var i = 0; i < 6; i++) {
          final sw = Stopwatch()..start();
          decoded = tasks.dueJobs(time).length;
          if (i > 0) samples.add(sw.elapsedMicroseconds);
        }
        samples.sort();
        stdout.writeln(
          'scheduler count=$count due=$expected decoded=$decoded medianUs=${samples[2]}',
        );
        expect(decoded, expected == 0 ? 0 : 1);
      }
    }
  });

  test('历史读取及按应用筛选，100 和 1000 个已提交批次', () async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    final file = await f.add('history.apk', apk());
    final d = f.repo.read(1)..notes = '合成批次';
    d.rows.add(await f.bind(Market.huawei, file));
    f.repo.save(d);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptVersion: true,
      acceptSignature: true,
    );
    final tasks = f.store.tasks;
    for (final count in [100, 1000]) {
      fillHistory(f, count);
      for (final app in [null, 1]) {
        final samples = <int>[];
        final summaries = <int>[];
        final loads = <int>[];
        final cached = <int>[];
        for (int i = 0; i < 6; i++) {
          final sw = Stopwatch()..start();
          final rows = tasks.batches(app: app);
          final matching = rows
              .where(
                (b) => b.jobs.any(
                  (j) => j.market == Market.huawei && j.status == '提审已受理',
                ),
              )
              .length;
          if (i > 0) samples.add(sw.elapsedMicroseconds);
          expect(matching, count);
          expect(rows.first.id, count);
          sw.reset();
          final page = f.local.queue.historyPage(
            appId: app,
            market: Market.huawei,
            status: '提审已受理',
          );
          if (i > 0) summaries.add(sw.elapsedMicroseconds);
          final ids = [for (final b in page.visible) b.id];
          tasks.versions.clear();
          sw.reset();
          final versions = await tasks.versions.read(ids);
          if (i > 0) loads.add(sw.elapsedMicroseconds);
          sw.reset();
          final again = await tasks.versions.read(ids);
          if (i > 0) cached.add(sw.elapsedMicroseconds);
          expect(again, same(versions));
          expect(page.matched, count);
          expect(page.visible.map((b) => b.id), rows.take(20).map((b) => b.id));
          for (final b in page.visible) {
            final original = rows[count - b.id];
            expect(b.summary, original.summary);
            expect(versions[b.id], original.jobs.first.version);
          }
        }
        samples.sort();
        summaries.sort();
        loads.sort();
        cached.sort();
        stdout.writeln(
          'history count=$count app=$app medianUs=${samples[2]} maxUs=${samples.last} summaryMedianUs=${summaries[2]} versionMedianUs=${loads[2]} cachedMedianUs=${cached[2]}',
        );
      }
    }
  });
}
