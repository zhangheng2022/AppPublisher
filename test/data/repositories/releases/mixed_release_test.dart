import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/package_fixtures.dart';
import '../../fixtures/live_fixture.dart';
import '../../fixtures/publish_fixture.dart';

Future<int> confirm(PublishFixture f) async => f.repo.confirm(
  await f.repo.check(1),
  acceptSignature: true,
  acceptVersion: true,
  acceptPartial: true,
);

void main() {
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
    final batch = await confirm(f);
    final q = f.local.queue;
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
