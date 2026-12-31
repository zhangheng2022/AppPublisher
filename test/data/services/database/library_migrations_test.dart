import 'dart:io';

import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/package_fixtures.dart';
import '../../fixtures/publish_fixture.dart';

void main() {
  test('v9 新增暂存表并保留已有草稿和批次', () async {
    final f = PublishFixture()..open();
    addTearDown(f.dispose);
    final db = f.store.tasks.db;
    db.execute("""
      DROP TABLE pending_bindings;
      INSERT INTO accounts(market,alias,demo,personal,credential) VALUES('honor','local',0,0,'reference');
      INSERT INTO apps VALUES(1,'app',0);
      INSERT INTO drafts VALUES(1,3,'keep',1);
      INSERT INTO mock_confirmations VALUES(1,1,3,0,'{"environment":"live","targets":[]}',1);
      INSERT INTO release_batches(id,paused) VALUES(1,0);
      PRAGMA user_version=9;
    """);
    await f.local.close();
    f.open();
    final updated = f.store.tasks.db;
    expect(updated.userVersion, 12);
    expect(updated.select('SELECT * FROM pending_bindings'), isEmpty);
    expect(updated.select('SELECT * FROM drafts').single['notes'], 'keep');
    expect(updated.select('SELECT * FROM release_batches'), hasLength(1));
    expect(
      updated.select('SELECT * FROM accounts').single['credential'],
      'reference',
    );
  });

  test('升级仅清理模拟记录和独用副本，保留共用、历史真实、未引用包及原件', () async {
    final f = PublishFixture()..open();
    addTearDown(f.dispose);
    final only = await f.add('only.apk', apk());
    final shared = await f.add('shared.apk', apk(version: '2.6'));
    final unused = await f.add('unused.apk', apk(version: '2.7'));
    final db = f.store.tasks.db;
    db.execute('''
      INSERT INTO accounts(market,alias,demo,personal) VALUES('honor','test',1,0);
      INSERT INTO accounts(market,alias,demo,personal,credential) VALUES('honor','local',0,0,'reference');
      INSERT INTO drafts VALUES(1,0,'old',0),(1,1,'keep',1);
      INSERT INTO draft_targets VALUES(1,1,'honor','id',1,1,'1',1,'${only.hash}','${shared.hash}','upload',NULL,0,'{}',NULL,1,1);
      INSERT INTO mock_confirmations VALUES(1,1,1,0,'{"environment":"simulation","targets":[]}',0),
        (2,1,1,0,'{"environment":"live","targets":[{"files":[{"hash":"${shared.hash}"}]}]}',1);
      INSERT INTO release_batches(id,paused) VALUES(1,0);
      INSERT INTO release_jobs(id,batch,slot,market,identifier,remote,phase,action,notes) VALUES(1,1,0,'honor','id','1','queued','upload','');
      INSERT INTO release_files(job,position,hash,size) VALUES(1,0,'${only.hash}',1);
      INSERT INTO reviews(job,stage,source) VALUES(1,'submitted','simulation');
      PRAGMA user_version=8;
    ''');
    await f.local.close();
    f.open();
    final upgraded = f.store.tasks.db;
    expect(upgraded.userVersion, 12);
    for (final table in [
      'release_jobs',
      'release_files',
      'reviews',
      'release_batches',
      'draft_targets',
      'cache_cleanup',
    ]) {
      expect(upgraded.select('SELECT * FROM $table'), isEmpty);
    }
    expect(
      upgraded.select('SELECT * FROM accounts').single['credential'],
      'reference',
    );
    expect(upgraded.select('SELECT * FROM drafts').single['notes'], 'keep');
    expect(
      upgraded.select('SELECT * FROM mock_confirmations').single['live'],
      1,
    );
    expect(f.store.copy(only.hash).existsSync(), isFalse);
    expect(f.store.copy(shared.hash).existsSync(), isTrue);
    expect(f.store.copy(unused.hash).existsSync(), isTrue);
    expect(File('${f.root.path}/only.apk').existsSync(), isTrue);
    await f.packages.importFiles(['${f.root.path}/only.apk']);
    upgraded.execute('INSERT INTO cache_cleanup VALUES(?)', [shared.hash]);
    await f.local.close();
    f.open();
    expect(f.store.copy(only.hash).existsSync(), isTrue);
    expect(f.store.copy(shared.hash).existsSync(), isTrue);
  });

  test('环境冲突时回滚，不触碰安装包', () async {
    final f = PublishFixture()..open();
    addTearDown(() => f.root.deleteSync(recursive: true));
    final file = await f.add('only.apk', apk());
    final copy = f.store.copy(file.hash);
    f.store.tasks.db.execute('''
      DROP TABLE policy;
      INSERT INTO mock_confirmations VALUES(1,1,1,0,'{"environment":"live"}',0);
      PRAGMA user_version=8;
    ''');
    await f.local.close();
    expect(() => PackageStore.open(f.root), throwsA(isA<ImportFailure>()));
    final db = sqlite3.open('${f.root.path}/library.sqlite');
    addTearDown(db.close);
    expect(db.userVersion, 8);
    expect(
      db.select("SELECT 1 FROM sqlite_master WHERE name='policy'"),
      isEmpty,
    );
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(db.select('SELECT * FROM mock_confirmations'), hasLength(1));
    expect(copy.existsSync(), isTrue);
  });
}
