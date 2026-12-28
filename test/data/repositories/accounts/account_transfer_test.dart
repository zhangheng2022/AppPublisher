import 'dart:io';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/repositories/accounts/account_repository.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:app_publisher/data/services/credentials/account_backup.dart';
import 'package:app_publisher/data/services/credentials/credential_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/account_fixtures.dart';

class _Vault extends MemoryVault {
  int? failAt;
  @override
  Future<void> write(String key, String value) async {
    if (values.length == failAt) throw StateError('test');
    await super.write(key, value);
  }
}

void main() {
  late Directory root, local;
  late PackageStore store;
  late AccountRepository repo;
  late _Vault vault;
  late String file;
  const password = 'test password';
  final rejected = throwsA(isA<AccountError>());

  Future<Account> create(
    AccountRepository r,
    Market m, {
    String secret = 'test',
  }) async {
    final id = await r.save(
      alias: '公司',
      market: m,
      fields: credentials(m, secret: secret),
    );
    return r.state.find(id)!;
  }

  void open() {
    store = PackageStore.open(local);
    repo = AccountRepository(store.accounts, vault);
  }

  Future<AccountImport> preview() => repo.previewBackup(file, password);

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync();
    file = '${root.path}/fixture.apbackup';
    final source = PackageStore.open(Directory('${root.path}/source'));
    final r = AccountRepository(source.accounts, MemoryVault());
    final target = addApp(source, 1);
    for (final market in [Market.huawei, Market.honor]) {
      final a = await create(r, market);
      r.confirm(a, target, (
        identifier: target.identity.identifier,
        remoteId: '123',
        name: '商店应用',
      ));
    }
    await r.exportBackup(file, password);
    source.close();
  });
  tearDownAll(() => root.deleteSync(recursive: true));
  setUp(() {
    local = root.createTempSync();
    vault = _Vault();
    open();
  });
  tearDown(() => store.close());

  test('Windows 临时 DPAPI 目录导入，重启后读回并再导出', () async {
    final dir = Directory('${local.path}/credential-test');
    final secure = DeviceVault(dir);
    repo = AccountRepository(store.accounts, secure);
    await repo.importBackup(await preview());
    store.close();
    open();
    repo = AccountRepository(store.accounts, DeviceVault(dir));
    await repo.initialize();
    expect(repo.state.accounts.every((a) => a.available), isTrue);
    final out = '${local.path}/again.apbackup';
    await repo.exportBackup(out, password);
    expect(
      (await repo.previewBackup(
        out,
        password,
      )).rows.every((r) => r.target != null),
      isTrue,
    );
  }, skip: !Platform.isWindows);

  test('空库暂存、重复导入去重、重启后确认归属，补齐绑定并保留原记录', () async {
    final first = await preview();
    expect(repo.state.accounts, isEmpty);
    expect(vault.values, isEmpty);
    expect(
      first.bindings.map((l) => l.action),
      everyElement(BindingAction.wait),
    );
    await repo.importBackup(first);
    expect(repo.state.accounts.every((a) => !a.online), isTrue);
    expect(repo.state.waiting, hasLength(2));
    await repo.importBackup(await preview());
    expect(repo.state.waiting, hasLength(2));
    expect(vault.values, hasLength(2));
    store.close();
    open();
    await repo.initialize();
    final target = addApp(store, 1);
    final p = repo.state.waiting.first;
    await repo.restoreBinding(p, target, repo.state.find(p.accountId)!);
    expect(repo.state.links.single.matched, isFalse);
    expect(repo.state.waiting, hasLength(1));
    final id = repo.state.links.single.id;
    await repo.importBackup(await preview());
    expect(repo.state.waiting, isEmpty);
    expect(repo.state.links, hasLength(2));
    expect(repo.state.links.first.id, id);
    expect(repo.state.accounts.every((a) => a.revision == 1), isTrue);
  });

  test('同名不同凭证改名、多个匹配手选、跳过、已有绑定冲突', () async {
    final t = addApp(store, 1);
    final a = await create(repo, Market.huawei);
    final b = await create(repo, Market.huawei);
    final old = await create(repo, Market.honor, secret: 'other');
    repo.confirm(old, t, (
      name: '原绑定',
      identifier: t.identity.identifier,
      remoteId: '42',
    ));
    final plan = await preview();
    final multi = plan.rows.firstWhere((r) => r.market == Market.huawei);
    final rename = plan.rows.firstWhere((r) => r.market == Market.honor);
    expect(multi.target, isNull);
    expect(rename.rename, isTrue);
    await expectLater(repo.importBackup(plan), rejected);
    multi.target = multi.candidates.singleWhere((c) => c.id == b.id);
    rename.skip = true;
    expect(plan.bindings, hasLength(1));
    rename.skip = false;
    rename.alias = '新公司';
    expect(
      plan.bindings.any((l) => l.action == BindingAction.conflict),
      isTrue,
    );
    await repo.importBackup(plan);
    expect(repo.state.forAccount(a.id), isEmpty);
    expect(repo.state.forAccount(b.id), hasLength(1));
    expect(repo.state.forAccount(old.id).single.remote.remoteId, '42');
    expect(repo.state.accounts.map((a) => a.alias), contains('新公司'));
  });

  test('预览后归属变动拒绝提交，凭证更换后不能用旧预览恢复，删除清理暂存', () async {
    final plan = await preview();
    final t = addApp(store, 1);
    await expectLater(repo.importBackup(plan), rejected);
    expect(vault.values, isEmpty);
    final a = await create(repo, Market.huawei);
    store.accounts.deferBinding(a.id, t.identity, (
      identifier: t.identity.identifier,
      name: '测试',
      remoteId: '42',
    ));
    final p = repo.state.waiting.single;
    await repo.save(
      old: a,
      alias: a.alias,
      market: a.market,
      fields: credentials(a.market, secret: 'new'),
    );
    await expectLater(repo.restoreBinding(p, t, a), rejected);
    expect(repo.state.waiting.single.changed, isTrue);
    await repo.remove(repo.state.find(a.id)!, []);
    expect(repo.state.waiting, isEmpty);
  });

  test('同一渠道有多个目标时不按文件顺序抢占绑定，停用状态保留', () async {
    final target = addApp(store, 1);
    final path = '${local.path}/ambiguous.apbackup';
    final data = await AccountBackup.encode([
      for (final name in ['甲', '乙'])
        BackupAccount(
          Market.honor,
          name,
          false,
          name == '甲',
          credentials(Market.honor, secret: name),
          [
            (
              identifier: target.identity.identifier,
              remoteId: '123',
              name: '测试',
            ),
          ],
        ),
    ], password);
    await AccountBackup.write(path, data);
    final plan = await repo.previewBackup(path, password);
    expect(
      plan.bindings.map((l) => l.action),
      everyElement(BindingAction.conflict),
    );
    await repo.importBackup(plan);
    expect(repo.state.links, isEmpty);
    expect(
      repo.state.accounts.singleWhere((a) => a.alias == '乙').enabled,
      isFalse,
    );
  });

  test('重启后只清理中断导入遗留的孤立凭证，不重放已提交操作', () async {
    await repo.importBackup(await preview());
    final committed = Map.of(vault.values);
    final key = 'ap_${'a' * 32}';
    store.accounts.schedule(key);
    await vault.write(key, 'synthetic');
    store.close();
    open();
    await repo.initialize();
    expect(vault.values, committed);
    expect(repo.state.accounts, hasLength(2));
    expect(repo.state.waiting, hasLength(2));
    expect(repo.state.pending, 0);
  });

  test('第二次凭证写入失败，无部分账号，清理失败重启后重试', () async {
    final plan = await preview();
    vault
      ..failAt = 1
      ..failDelete = true;
    await expectLater(repo.importBackup(plan), rejected);
    expect(repo.state.accounts, isEmpty);
    expect(repo.state.pending, greaterThan(0));
    store.close();
    open();
    vault.failDelete = false;
    await repo.initialize();
    expect(vault.values, isEmpty);
    expect(repo.state.pending, 0);
  });

  test('第二条绑定写入失败回滚整批，不改动已有凭证', () async {
    addApp(store, 1);
    await create(repo, Market.apple);
    final saved = Map.of(vault.values);
    store.tasks.db.execute(
      """CREATE TRIGGER reject_second BEFORE INSERT ON bindings
      WHEN (SELECT COUNT(*) FROM bindings)=1 BEGIN SELECT RAISE(ABORT,'test'); END;""",
    );
    await expectLater(
      repo.importBackup(await preview()),
      throwsA(isA<SqliteException>()),
    );
    expect(repo.state.accounts, hasLength(1));
    expect(repo.state.links, isEmpty);
    expect(vault.values, saved);
    vault.failRead = true;
    final output = '${local.path}/failed.apbackup';
    await expectLater(repo.exportBackup(output, password), rejected);
    expect(File(output).existsSync(), isFalse);
  });
}
