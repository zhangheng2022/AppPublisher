import 'dart:convert';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/repositories/publishing/publish_repository.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/package_fixtures.dart';
import '../../fixtures/live_fixture.dart';

void main() {
  late LiveFixture f;
  late LocalPackage apkFile;
  late PublishDraft d;
  Database db() => sqlite3.open('${f.root.path}/library.sqlite');
  setUp(() async {
    f = LiveFixture()..open();
    apkFile = await f.add('pine.apk', apk());
    d = f.repo.read(1);
  });
  tearDown(() => f.dispose());

  Future<int> confirm(
    Preflight r, {
    bool signature = true,
    bool version = true,
  }) => f.repo.confirm(r, acceptSignature: signature, acceptVersion: version);

  test('v5 直接升级清除模拟草稿和独用副本', () async {
    final row = await f.bind(Market.huawei, apkFile);
    row.action = PublishAction.manual;
    d.rows.add(row);
    f.repo.save(d);
    await f.local.close();
    final sql = db();
    sql.execute("""
      PRAGMA foreign_keys=OFF;
      UPDATE accounts SET demo=1,credential=NULL,online=0;
      UPDATE bindings SET demo=1;
      CREATE TABLE v5_draft AS SELECT app,revision,notes FROM drafts;
      CREATE TABLE v5_targets AS SELECT app,binding,market,identifier,account,account_revision,remote,dual,first_hash,second_hash,action,notes FROM draft_targets;
      CREATE TABLE v5_confirmations AS SELECT id,app,revision,created,payload FROM mock_confirmations;
      DROP TABLE draft_targets; DROP TABLE drafts; DROP TABLE mock_confirmations;
      ALTER TABLE v5_draft RENAME TO drafts;
      ALTER TABLE v5_targets RENAME TO draft_targets;
      ALTER TABLE v5_confirmations RENAME TO mock_confirmations;
      PRAGMA user_version=5;
    """);
    sql.close();
    f.open();
    expect(f.repo.read(1).rows, isEmpty);
    expect(f.store.copy(apkFile.hash).existsSync(), isFalse);
    expect(f.store.tasks.db.userVersion, 12);
  });

  test('七渠道中任一异常均不入队，移出异常并重新预检后一次提交', () async {
    final ios = await f.add('pine.ipa', ipa(version: '2.6'), appId: 1);
    final bad = await f.add('oppo.apk', apk(id: 'cn.example.oppo'), appId: 1);
    for (final m in Market.values) {
      final t = await f.bind(
        m,
        m == Market.apple
            ? ios
            : m == Market.oppo
            ? bad
            : apkFile,
      );
      d.rows.add(t);
      if (m == Market.honor) {
        t.action = PublishAction.automatic;
        t.notes = '荣耀专用说明';
      }
      if (m == Market.vivo) {
        f.accounts.toggle(f.accounts.state.find(t.accountId)!);
      }
    }
    f.store.block(bad.hash, Signature.invalid);
    d.notes = '通用说明';
    f.repo.save(d);
    f.reads = 0;
    final r = await f.repo.check(1);
    expect(f.reads, 2);
    expect(r.included.length, 4);
    expect(r.results.singleWhere((e) => e.skip).target.market, Market.xiaomi);
    expect(r.results.where((e) => e.errors.isNotEmpty), hasLength(2));
    expect(r.versionRisk, isTrue);
    expect(r.signatureRisk, isTrue);
    for (final fail in [
      () => confirm(r, version: false),
      () => confirm(r, signature: false),
      () => confirm(r),
    ]) {
      await expectLater(fail(), throwsA(isA<DraftError>()));
    }
    expect(f.repo.read(1).rows, hasLength(7));
    expect(f.store.tasks.summaries(), isEmpty);
    final ids = r.included.map((item) => item.target.linkId).toSet();
    d.rows.removeWhere((row) => !ids.contains(row.linkId));
    f.repo.save(d);
    await expectLater(confirm(r), throwsA(isA<DraftError>()));
    final fresh = await f.repo.check(1);
    await expectLater(
      confirm(fresh, signature: false),
      throwsA(isA<DraftError>()),
    );
    await expectLater(
      confirm(fresh, version: false),
      throwsA(isA<DraftError>()),
    );
    expect(await confirm(fresh), 1);
    await expectLater(confirm(r), throwsA(isA<DraftError>()));
    expect(f.repo.read(1).rows, isEmpty);
    final sql = db();
    final body =
        sql.select('SELECT payload FROM mock_confirmations').single['payload']
            as String;
    final json = jsonDecode(body) as Map<String, dynamic>;
    expect(json['targets'], hasLength(4));
    expect(body, contains('荣耀专用说明'));
    expect(body, isNot(contains(f.root.path)));
    expect(body, isNot(contains('xiaomi')));
    expect(body, isNot(contains('credential')));
    sql.close();
  });

  test('双包在两个目标间复用，重启并清理时保护全部引用，最后解除才可删除', () async {
    f.packages.clean({apkFile.hash});
    final files = <LocalPackage>[];
    for (final abi in ['armeabi-v7a', 'arm64-v8a']) {
      files.add(
        await f.add('$abi.apk', {
          ...apk(),
          'lib/$abi/libapp.so': [1],
        }, appId: 1),
      );
    }
    for (final market in [Market.xiaomi, Market.oppo]) {
      final row = await f.bind(market, files.first);
      expect(row.dual, isTrue);
      expect(row.hashes, files.map((e) => e.hash));
      row.action = PublishAction.automatic;
      d.rows.add(row);
    }
    d.notes = '更新版本说明';
    f.repo.save(d);
    f.store.savePolicy((mode: CleanupMode.days, limit: 1));
    await f.local.close();
    final sql = db();
    sql.execute('UPDATE packages SET used=0');
    sql.close();
    f.open();
    d = f.repo.read(1);
    final hashes = files.map((e) => e.hash).toSet();
    expect(f.repo.library.find(apkFile.hash)!.cached, isFalse);
    expect((await f.repo.check(1)).included, hasLength(2));
    d.rows.removeLast();
    f.repo.save(d);
    f.packages.clean(hashes);
    expect(f.packages.protected, hashes);
    expect(f.packages.preview(f.repo.library.policy), isEmpty);
    expect((await f.repo.check(1)).included, hasLength(1));
    d.rows.clear();
    f.repo.save(d);
    f.packages.clean(hashes);
    expect(f.repo.library.packages.any((p) => p.cached), isFalse);
  });

  test('不按文件名猜架构，未知架构、纯 Java 和混合包可区分', () {
    expect(classifyApk(['lib/arm64-v8a/foo.so']).label, '64 位');
    expect(classifyApk(['lib/armeabi-v7a/foo.so']).label, '32 位');
    expect(ApkKind.universal.label, '32/64 位通用');
    expect(
      classifyApk(['lib/arm64-v8a/foo.so', 'lib/armeabi-v7a/foo.so']),
      ApkKind.universal,
    );
    expect(classifyApk(['foo-arm64-v8a.apk']), ApkKind.portable);
    expect(classifyApk(['lib/other/foo.so']), ApkKind.other);
  });

  test('双包签名身份冲突阻断，自动上架必须明确选择', () async {
    final arm = await f.add('arm.apk', {
      ...apk(id: 'cn.example.arch'),
      'lib/armeabi-v7a/app.so': [1],
    }, appId: 1);
    await f.add('arm64.apk', {
      ...apk(id: 'cn.example.arch'),
      'lib/arm64-v8a/app.so': [2],
    }, appId: 1);
    final row = await f.bind(Market.xiaomi, arm);
    d.rows.add(row);
    d.notes = '更新使用体验';
    row.action = PublishAction.review;
    f.repo.save(d);
    expect(
      (await f.repo.check(1)).results.single.errors,
      contains('请明确选择可用的上线方式'),
    );
    row.action = PublishAction.automatic;
    f.repo.save(d);
    final signed = PublishRepository(f.store, (path, ext) async {
      final info = await inspectPackage(path, ext, useTools: false);
      return PackageInfo(
        identity: info.identity,
        version: info.version,
        build: info.build,
        apkKind: info.apkKind,
        signature: (status: Signature.verified, signer: info.apkKind!.name),
      );
    }, live: f.live);
    final check = await signed.check(1);
    expect(check.results.single.errors, contains('双包签名身份不一致'));
    expect(check.included, isEmpty);
  });

  test('双包版本不同、重复摘要、架构冲突或丢失一份均不能确认', () async {
    final p = await f.add('a.apk', {
      ...apk(),
      'lib/armeabi-v7a/p.so': [1],
    });
    final q = await f.add('b.apk', {
      ...apk(version: '3.1'),
      'lib/arm64-v8a/p.so': [2],
    });
    final row = await f.bind(Market.oppo, p);
    expect(row.first, isNull);
    row.dual = true;
    row.first = p.hash;
    d.rows.add(row);
    for (final second in [q.hash, p.hash, apkFile.hash, null]) {
      row.second = second;
      f.repo.save(d);
      final report = await f.repo.check(1);
      expect(report.included, isEmpty);
      await expectLater(confirm(report), throwsA(isA<DraftError>()));
    }
  });

  test('改绑、版本变化或同大小缓存被替换后拒绝旧确认', () async {
    final row = await f.bind(Market.huawei, apkFile);
    d.rows.add(row);
    f.repo.save(d);
    final r = await f.repo.check(1);
    d.notes = '修改说明';
    f.repo.save(d);
    await expectLater(confirm(r), throwsA(isA<DraftError>()));
    final next = await f.repo.check(1);
    final file = f.store.copy(apkFile.hash);
    final raw = file.readAsBytesSync();
    file.writeAsBytesSync(List.filled(raw.length, 0));
    await expectLater(confirm(next), throwsA(isA<DraftError>()));
    file.writeAsBytesSync(raw);
    await f.bind(Market.honor, apkFile);
    f.accounts.unlink(f.accounts.state.forAccount(row.accountId).single);
    await expectLater(confirm(next), throwsA(isA<DraftError>()));
    expect(f.repo.read(1).rows.single.linkId, row.linkId);
  });

  test('同店不同标识隔离，独立说明、清空、继承与长度校验', () async {
    final pro = await f.add('pro.apk', apk(id: 'cn.example.pro'), appId: 1);
    final a = await f.bind(Market.huawei, apkFile);
    final b = await f.bind(Market.huawei, pro);
    d.rows.addAll([a, b]);
    for (final t in d.rows) {
      t.action = PublishAction.automatic;
    }
    d.notes = '通用说明一';
    b.notes = '专业版说明';
    f.repo.save(d);
    d = f.repo.read(1);
    d.notes = '通用说明二';
    f.repo.save(d);
    expect((await f.repo.check(1)).included.map((e) => e.notes), [
      '通用说明二',
      '专业版说明',
    ]);
    d.rows.last.notes = '字' * 1000;
    f.repo.save(d);
    expect((await f.repo.check(1)).included, hasLength(2));
    for (final text in ['', '字' * 1001, null]) {
      d.rows.last.notes = text;
      f.repo.save(d);
      expect((await f.repo.check(1)).included.length, text == null ? 2 : 1);
    }
    d.rows.last.first = apkFile.hash;
    f.repo.save(d);
    expect((await f.repo.check(1)).results.last.errors, contains('平台或包标识不一致'));
  });

  test('草稿写入或交接失败回滚，过期并发草稿不能覆盖', () async {
    final stale = f.repo.read(1);
    d.rows.add(await f.bind(Market.honor, apkFile));
    f.repo.save(d);
    expect(() => f.repo.save(stale), throwsA(isA<DraftError>()));
    final sql = db();
    sql.execute(
      "CREATE TRIGGER reject_save BEFORE UPDATE ON drafts BEGIN SELECT RAISE(ABORT,'fail'); END",
    );
    final report = await f.repo.check(1);
    await expectLater(confirm(report), throwsA(isA<SqliteException>()));
    expect(f.repo.read(1).rows, hasLength(1));
    expect(sql.select('SELECT * FROM mock_confirmations'), isEmpty);
    sql.execute('DROP TRIGGER reject_save');
    sql.close();
    expect(await confirm(report), 1);
  });

  test('从 v3 原子迁移，失败保留账号和缓存，旧 APK 补读架构', () async {
    await f.bind(Market.honor, apkFile);
    await f.local.close();
    final sql = db();
    sql.execute(
      'DROP TABLE draft_targets;DROP TABLE drafts;DROP TABLE mock_confirmations; ALTER TABLE packages DROP COLUMN apk_kind; PRAGMA user_version=3; CREATE TABLE conflict(n);CREATE INDEX draft_targets ON conflict(n)',
    );
    expect(() => PackageStore.open(f.root), throwsA(isA<SqliteException>()));
    expect(sql.userVersion, 3);
    expect(
      sql.select("SELECT * FROM sqlite_master WHERE name='drafts'"),
      isEmpty,
    );
    sql.execute('DROP TABLE conflict');
    sql.close();
    f.open();
    expect(f.repo.accounts.links.single.matched, isTrue);
    expect(f.repo.library.packages.single.info.apkKind, isNull);
    await f.repo.backfill(1);
    expect(f.repo.library.packages.single.info.apkKind, ApkKind.portable);
  });
}
