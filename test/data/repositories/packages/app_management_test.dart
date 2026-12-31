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

  test('旧库升级后两个同名应用各自保留平台、草稿和渠道', () async {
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
    db.execute(
      'DROP TABLE removed_packages; DROP TABLE retired_apps; PRAGMA user_version=10',
    );
    await f.local.close();
    f.open();
    expect(f.store.tasks.db.userVersion, 12);
    expect(f.repo.library.similarApps(' 松林笔记 ', []), [1, 2]);
    expect(f.repo.library.similarApps('另一名称', [ios.info.identity]), [1, 2]);
    expect(f.repo.library.apps.keys, unorderedEquals([1, 2]));
    expect(f.repo.library.forApp(1).single.hash, android.hash);
    expect(f.repo.library.forApp(2).single.hash, ios.hash);
    expect(
      f.accounts.state.links.map((l) => l.target.appId),
      unorderedEquals([1, 2]),
    );
    expect(f.repo.read(1).notes, '安卓说明');
    expect(f.repo.read(2).notes, '苹果说明');
    expect(f.repo.read(2).rows.single.action, PublishAction.manual);
    expect(f.repo.read(2).rows.single.first, ios.hash);
    expect(f.store.tasks.db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('排队和审核时禁止删除，旧版已合并的历史仍可读取，删除后保留快照和原件', () async {
    final file = await f.add('demo.apk', apk());
    final ios = await f.add('demo.ipa', ipa());
    await f.bindOnline(Market.huawei, file, action: PublishAction.upload);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    var tasks = f.store.tasks;
    String payload() =>
        tasks.db
                .select('SELECT payload FROM mock_confirmations')
                .single['payload']
            as String;
    final original = payload();
    void checkBlocked() {
      expect(() => f.packages.retireApp(1), blocked);
      expect(f.store.copy(file.hash).existsSync(), isTrue);
      expect(f.accounts.state.links, hasLength(1));
    }

    checkBlocked();
    tasks.db.execute(
      "UPDATE release_jobs SET phase='submitted'; INSERT INTO reviews(job,stage,source) VALUES(1,'reviewing','store')",
    );
    checkBlocked();
    tasks.db.execute("UPDATE reviews SET stage='listed'");
    final stale = f.repo.read(1);
    await f.bindOnline(Market.apple, ios);
    // 模拟旧版合并后的 v11 库，确认快照仍属于原应用。
    tasks.db.execute('''
      UPDATE bindings SET app=2 WHERE app=1;
      UPDATE packages SET app=2 WHERE app=1;
      UPDATE identities SET app=2 WHERE app=1;
      UPDATE draft_targets SET app=2 WHERE app=1;
      DELETE FROM drafts WHERE app=1;
      INSERT INTO retired_apps(app, successor) VALUES(1, 2);
    ''');
    await f.local.close();
    f.open();
    tasks = f.store.tasks;
    expect(f.repo.library.apps.keys, [2]);
    expect(f.repo.library.identities(2), hasLength(2));
    expect(f.repo.library.forApp(2), hasLength(2));
    expect(f.accounts.state.links.map((l) => l.target.appId), [2, 2]);
    expect(f.repo.read(2).rows.map((r) => r.first), contains(ios.hash));
    expect(() => f.repo.save(stale), throwsA(isA<DraftError>()));
    expect(tasks.summaries(app: 2).single.app, 2);
    expect(tasks.batches(app: 2).single.jobs.single.app, 2);
    expect(tasks.summaries(app: 1), isEmpty);
    expect(payload(), original);
    tasks.db.execute(
      "CREATE TRIGGER fail BEFORE INSERT ON retired_apps BEGIN SELECT RAISE(ABORT,'rollback'); END",
    );
    expect(() => f.packages.retireApp(2), throwsA(isA<SqliteException>()));
    expect(tasks.summaries(app: 2), hasLength(1));
    tasks.db.execute('DROP TRIGGER fail');
    f.packages.retireApp(2);
    expect(tasks.summaries(), isEmpty);
    expect(tasks.batches(), isEmpty);
    expect(f.repo.library.apps, isEmpty);
    expect(f.repo.library.packages, isEmpty);
    expect(f.accounts.state.accounts, hasLength(2));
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
    expect(tasks.summaries(), isEmpty);
    expect(tasks.db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('删除失败完全回滚，未保存草稿受保护，删除仅清理自己的缓存', () async {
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
    expect(() => f.packages.retireApp(1), throwsA(isA<SqliteException>()));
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

  test('移除平台仅清理指定标识，下次启动仍保留另一端草稿和渠道', () async {
    final a = await f.add('demo.apk', apk());
    final b = await f.add('demo.ipa', ipa(), appId: 1);
    final draft = f.repo.read(1)..notes = '通用说明';
    draft.rows.add(await f.bind(Market.huawei, a));
    draft.rows.add(await f.bind(Market.apple, b));
    f.repo.save(draft);
    expect(() => f.packages.deletePackage(a.hash), blocked);
    f.packages.retireApp(1, remove: a.info.identity);
    expect(f.packages.owner(a.info.identity), isNull);
    expect(f.accounts.state.accounts, hasLength(2));
    expect(f.accounts.state.links.single.target.identity, b.info.identity);
    expect(f.repo.read(1).rows.single.first, b.hash);
    expect(f.repo.read(1).notes, '通用说明');
    expect(f.store.copy(a.hash).existsSync(), isFalse);
    expect(f.store.copy(b.hash).existsSync(), isTrue);
    expect(() => f.packages.retireApp(1, remove: b.info.identity), blocked);
    await f.local.close();
    f.open();
    expect(f.repo.library.identities(1).single, b.info.identity);
    expect(f.repo.read(1).rows.single.first, b.hash);
    expect(f.packages.saveApp('重新登记', [a.info.identity]), 2);
  });

  test('单包删除覆盖待归属项、已清理记录、占用与已结束批次', () async {
    final path = zip('${f.root.path}/unknown.apk', apk());
    await f.packages.importFiles([path.path]);
    final hash = f.repo.library.packages.single.hash;
    expect(f.repo.library.find(hash)!.appId, isNull);
    f.packages.deletePackage(hash);
    expect(f.repo.library.find(hash), isNull);
    expect(f.packages.state.batch, isEmpty);
    expect(path.existsSync(), isTrue);
    final a = await f.add('demo.apk', apk());
    final b = await f.add('next.apk', apk(version: '2.6', code: 26));
    f.packages.clean({b.hash});
    f.packages.deletePackage(b.hash);
    expect(f.repo.library.find(b.hash), isNull);
    await f.bindOnline(Market.huawei, a, action: PublishAction.upload);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    expect(() => f.packages.deletePackage(a.hash), blocked);
    final tasks = f.store.tasks;
    tasks.db.execute(
      "UPDATE release_jobs SET phase='submitted'; INSERT INTO reviews(job,stage,source) VALUES(1,'reviewing','store')",
    );
    expect(() => f.packages.deletePackage(a.hash), blocked);
    tasks.db.execute("UPDATE reviews SET stage='listed'");
    f.packages.deletePackage(a.hash);
    expect(f.repo.library.find(a.hash), isNull);
    expect(f.store.copy(a.hash).existsSync(), isFalse);
    expect(f.accounts.state.links, hasLength(1));
    expect(tasks.job(1).files.single.hash, a.hash);
    await f.packages.importFiles(
      ['${f.root.path}/demo.apk'],
      preferred: 1,
      expected: a.info.identity,
    );
    expect(f.repo.library.find(a.hash)!.cached, isTrue);
    expect(tasks.db.select('PRAGMA foreign_key_check'), isEmpty);
  });
}
