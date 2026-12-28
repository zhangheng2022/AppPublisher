import 'dart:io';

import 'package:app_publisher/data/accounts.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/data/fixtures.dart';
import '../../test/data/history_fixture.dart';
import '../../test/data/publish_fixture.dart';

void main() {
  test('历史读取及按应用筛选，100 和 1000 个已提交批次', () async {
    final f = PublishFixture()..open();
    addTearDown(f.dispose);
    final file = await f.add('history.apk', apk());
    final d = f.repo.read(1)..notes = '合成批次';
    d.rows.add(await f.bind(Market.huawei, file));
    f.repo.save(d);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptVersion: true,
      acceptPartial: true,
      acceptSignature: true,
    );
    final tasks = f.store.tasks;
    for (final count in [100, 1000]) {
      fillHistory(f, count);
      for (final app in [null, 1]) {
        final samples = <int>[];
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
        }
        samples.sort();
        stdout.writeln(
          'history count=$count app=$app medianUs=${samples[2]} maxUs=${samples.last}',
        );
      }
    }
  });
}
