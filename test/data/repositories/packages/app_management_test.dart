import 'dart:io';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/live_fixture.dart';
import '../../fixtures/package_fixtures.dart';

void main() {
  late LiveFixture f;
  setUp(() => f = LiveFixture()..open());
  tearDown(() => f.dispose());
  final blocked = throwsA(isA<ImportFailure>());

  test('旧库升级后合并两平台，保留不同草稿说明、渠道、包和快照，旧编辑器不能覆盖', () async {
    final android = await f.add('demo.apk', apk());
    final ios = await f.add('demo.ipa', ipa());
    final first = f.repo.read(1)..notes = '安卓说明';
    first.rows.add(await f.bind(Market.huawei, android));
    f.repo.save(first);
    final second = f.repo.read(2)..notes = '苹果说明';
    second.rows.add(
      await f.bind(Market.apple, ios)
        ..action = PublishAction.manual,
    );
    f.repo.save(second);
    final db = f.store.tasks.db;
    db.execute('DROP TABLE retired_apps; PRAGMA user_version=10');
    await f.local.close();
    f.open();
    expect(f.store.tasks.db.userVersion, 11);
    expect(f.repo.library.similarApps(' 松林笔记 ', []), [1, 2]);
    expect(f.repo.library.similarApps('另一名称', [ios.info.identity]), [1, 2]);
    f.requests.clear();
    f.packages.retireApp(2, destination: 1);
    expect(f.repo.library.apps.keys, [1]);
    expect(f.repo.library.identities(1), hasLength(2));
    expect(f.repo.library.forApp(1), hasLength(2));
    expect(f.accounts.state.links.map((l) => l.target.appId), [1, 1]);
    final draft = f.repo.read(1);
    expect(draft.rows.map((r) => r.notes ?? draft.notes), ['安卓说明', '苹果说明']);
    expect(draft.rows.last.action, PublishAction.manual);
    expect(draft.rows.last.first, ios.hash);
    expect(() => f.repo.save(first), throwsA(isA<DraftError>()));
    expect(() => f.repo.save(second), throwsA(isA<DraftError>()));
    expect(f.requests, isEmpty);
    expect((await f.repo.check(1)).results, hasLength(2));
    await f.local.close();
    f.open();
    expect(f.repo.read(1).rows, hasLength(2));
    expect(f.repo.library.apps.keys, [1]);
    expect(f.store.tasks.db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('排队或审核时禁止合并和删除，结束后保留不可改写的历史和原件，支持重复导入', () async {
    final file = await f.add('demo.apk', apk());
    await f.add('demo.ipa', ipa());
    await f.bindOnline(Market.huawei, file, action: PublishAction.upload);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    final tasks = f.store.tasks;
    String payload() =>
        tasks.db
                .select('SELECT payload FROM mock_confirmations')
                .single['payload']
            as String;
    final original = payload();
    void checkBlocked() {
      expect(() => f.packages.retireApp(1), blocked);
      expect(() => f.packages.retireApp(1, destination: 2), blocked);
      expect(() => f.packages.retireApp(2, destination: 1), blocked);
      expect(f.store.copy(file.hash).existsSync(), isTrue);
      expect(f.accounts.state.links, hasLength(1));
    }

    checkBlocked();
    tasks.db.execute(
      "UPDATE release_jobs SET phase='submitted'; INSERT INTO reviews(job,stage,source) VALUES(1,'reviewing','store')",
    );
    checkBlocked();
    tasks.db.execute("UPDATE reviews SET stage='listed'");
    f.packages.retireApp(1, destination: 2);
    expect(tasks.summaries(app: 2).single.app, 2);
    expect(tasks.batches(app: 2).single.jobs.single.app, 2);
    expect(tasks.summaries(app: 1), isEmpty);
    expect(payload(), original);
    f.packages.retireApp(2);
    expect(f.repo.library.apps, isEmpty);
    expect(f.repo.library.packages, isEmpty);
    expect(f.accounts.state.accounts, hasLength(1));
    expect(f.accounts.state.links, isEmpty);
    expect(f.repo.read(2).notes, isEmpty);
    expect(f.store.copy(file.hash).existsSync(), isFalse);
    expect(File('${f.root.path}/demo.apk').existsSync(), isTrue);
    expect(tasks.job(1).files.single.hash, file.hash);
    expect(payload(), original);
    final id = f.packages.saveApp('另一应用', [file.info.identity]);
    expect(id, greaterThan(2));
    await f.packages.importFiles(
      ['${f.root.path}/demo.apk'],
      preferred: id,
      expected: file.info.identity,
    );
    expect(f.repo.library.find(file.hash)!.appId, id);
    expect(tasks.summaries(app: id), isEmpty);
    expect(tasks.db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('合并失败完全回滚，未保存草稿受保护，删除仅清理自己的缓存', () async {
    final a = await f.add('demo.apk', apk());
    final b = await f.add('demo.ipa', ipa());
    await f.bindOnline(Market.huawei, a);
    final draft = f.repo.read(1);
    f.repo.markEdited(draft);
    expect(() => f.packages.retireApp(1), blocked);
    f.repo.discardEdits(draft);
    f.store.tasks.db.execute(
      "CREATE TRIGGER fail BEFORE INSERT ON retired_apps BEGIN SELECT RAISE(ABORT,'rollback'); END",
    );
    expect(
      () => f.packages.retireApp(1, destination: 2),
      throwsA(isA<SqliteException>()),
    );
    expect(f.repo.read(1).rows.single.first, a.hash);
    expect(f.repo.read(2).rows, isEmpty);
    expect(f.accounts.state.links.single.target.appId, 1);
    f.store.tasks.db.execute('DROP TRIGGER fail');
    f.packages.retireApp(1);
    expect(f.repo.read(1).rows, isEmpty);
    expect(f.store.copy(a.hash).existsSync(), isFalse);
    expect(f.store.copy(b.hash).existsSync(), isTrue);
    expect(f.repo.library.apps.keys, [2]);
  });
}
