import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/packages.dart';
import 'package:app_publisher/data/repositories/account_repository.dart';
import 'package:app_publisher/data/services/offline_catalog.dart';
import 'package:app_publisher/data/services/package_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../account_fixtures.dart';

void main() {
  late Directory root;
  late PackageStore store;
  late AccountRepository repo;
  late MemoryVault vault;
  void open() {
    store = PackageStore.open(root);
    repo = AccountRepository(store.accounts, vault);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync();
    vault = MemoryVault();
    open();
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });
  Future<Account> create(Market market, {bool demo = true}) async {
    final id = await repo.save(
      alias: '同名账号',
      market: market,
      demo: demo,
      fields: demo ? null : credentials(market),
    );
    return repo.state.find(id)!;
  }

  StoreApp remote(AppTarget target) => (
    identifier: target.identity.identifier,
    remoteId: '123456',
    name: '松林笔记',
  );
  final rejected = throwsA(isA<AccountError>());

  for (final market in Market.values) {
    test('${market.label} 六种离线查询与本地凭证隔离', () async {
      final target = addApp(store, 1, platform: market.platform);
      final mock = await create(market);
      final real = await create(market, demo: false);
      expect(mock.display, isNot(real.display));
      await expectLater(repo.query(real, target, Scenario.unique), rejected);
      for (final scenario in Scenario.values) {
        final result = await repo.query(mock, target, scenario);
        expect(result.candidates.length, switch (scenario) {
          Scenario.unique || Scenario.conflict => 1,
          Scenario.multiple => 2,
          _ => 0,
        });
        if (result.blocked) {
          expect(
            () => repo.confirm(mock, target, remote(target), evidence: result),
            rejected,
          );
        } else {
          final selected = result.candidates.lastOrNull ?? remote(target);
          repo.confirm(mock, target, selected, evidence: result);
          final link = repo.state.forAccount(mock.id).single;
          expect(link.matched, scenario != Scenario.empty);
          expect(
            () => repo.confirm(mock, target, selected, evidence: result),
            rejected,
          );
          repo.unlink(link);
        }
      }
      repo.confirm(real, target, remote(target));
      repo.confirm(mock, target, remote(target));
      expect(repo.state.links, hasLength(2));
      expect(repo.state.forAccount(real.id).single.matched, isFalse);
      expect(vault.values.length, 1);
    });
  }

  test('M2 升级失败回滚，重启保留原有副本、标识和清理策略', () async {
    final target = addApp(store, 1);
    store.savePolicy((mode: CleanupMode.days, limit: 45));
    final hash = store.snapshot().packages.single.hash;
    store.close();
    final db = sqlite3.open('${root.path}/library.sqlite');
    db.execute(
      'DROP TABLE bindings; DROP TABLE accounts; DROP TABLE credential_cleanup; PRAGMA user_version=0',
    );
    db.execute(
      'CREATE TABLE conflict(n); CREATE INDEX bindings ON conflict(n)',
    );
    expect(() => PackageStore.open(root), throwsA(isA<SqliteException>()));
    expect(
      db.select("SELECT name FROM sqlite_master WHERE name='accounts'"),
      isEmpty,
    );
    db.execute('DROP TABLE conflict');
    db.close();
    open();
    expect(store.owner(target.identity), target.appId);
    expect(store.snapshot().find(hash)!.cached, isTrue);
    expect(store.snapshot().policy.limit, 45);
    final a = await create(Market.honor);
    repo.confirm(a, target, remote(target));
    store.close();
    open();
    expect(repo.state.links.single.target, target);
  });

  test('账号密钥轮换、拒绝访问、丢失及重启恢复', () async {
    final a = await create(Market.huawei, demo: false);
    final key = vault.values.keys.single;
    final fields = credentials(a.market, secret: 'synthetic-NEW-secret');
    Future<int> rotate() => repo.save(
      old: a,
      alias: '新账号',
      market: a.market,
      demo: false,
      fields: fields,
    );
    vault.failWrite = true;
    await expectLater(rotate(), rejected);
    expect(vault.values.keys.single, key);
    expect(repo.state.find(a.id)!.alias, a.alias);
    vault.failWrite = false;
    await rotate();
    expect(vault.values.keys.single, isNot(key));
    final database = File('${root.path}/library.sqlite').readAsBytesSync();
    expect(latin1.decode(database), isNot(contains('synthetic-')));
    vault.failRead = true;
    await repo.initialize();
    expect(repo.state.find(a.id)!.usable, isFalse);
    vault.failRead = false;
    store.close();
    open();
    await repo.initialize();
    expect(repo.state.find(a.id)!.usable, isTrue);
    vault.values.clear();
    await repo.initialize();
    expect(repo.state.find(a.id)!.available, isFalse);
  });

  test('同应用多标识、跨渠道独立，禁止跨平台，忽略停用前迟到的查询', () async {
    final first = addApp(store, 1);
    final second = addApp(store, 2, appId: first.appId);
    final a = await create(Market.honor);
    final b = await create(Market.honor);
    final x = await create(Market.xiaomi);
    final apple = await create(Market.apple);
    expect(() => repo.confirm(apple, first, remote(first)), rejected);
    expect(() => repo.confirm(a, first, remote(second)), rejected);
    repo.confirm(a, first, remote(first));
    repo.confirm(a, second, remote(second));
    repo.confirm(x, first, remote(first));
    final old = repo.state.current(first, a.market, true)!;
    repo.confirm(b, first, remote(first), replace: old.id);
    expect(repo.state.forAccount(a.id).single.target, second);
    expect(repo.state.forAccount(x.id).single.target, first);
    expect(() => repo.unlink(old), rejected);
    final pending = repo.query(b, first, Scenario.unique);
    repo.toggle(b);
    await expectLater(pending, rejected);
    expect(repo.state.find(b.id)!.usable, isFalse);
    expect(repo.state.links.length, 3);
  });

  test('五条绑定批量迁移，冲突、取消、目标停用不破坏原关联', () async {
    final a = await create(Market.huawei);
    final b = await create(Market.huawei);
    final other = await create(Market.honor);
    final real = await create(Market.huawei, demo: false);
    for (var i = 1; i <= 5; i++) {
      final target = addApp(store, i);
      repo.confirm(a, target, remote(target));
    }
    final links = repo.state.forAccount(a.id);
    List<Migration> plan(Account dest) => [
      for (final (i, link) in links.indexed)
        Migration(link, i < 3 ? dest : null),
    ];
    await expectLater(repo.preview(a, plan(other)), rejected);
    await expectLater(repo.preview(a, plan(real)), rejected);
    await expectLater(repo.preview(a, plan(b).sublist(1)), rejected);
    final conflict = AccountRepository(
      store.accounts,
      vault,
      lookup: (acct, target, s) => offlineLookup(
        acct,
        target,
        target.appId == 2 ? Scenario.conflict : s,
      ),
    );
    await expectLater(conflict.preview(a, plan(b)), rejected);
    final reviewed = await repo.preview(a, plan(b));
    expect(repo.state.forAccount(a.id), hasLength(5));
    repo.toggle(b);
    await expectLater(repo.remove(a, reviewed), rejected);
    expect(repo.state.forAccount(a.id), hasLength(5));
    repo.toggle(repo.state.find(b.id)!);
    await repo.remove(a, await repo.preview(a, plan(repo.state.find(b.id)!)));
    expect(repo.state.find(a.id), isNull);
    expect(repo.state.forAccount(b.id), hasLength(3));
    expect(store.snapshot().packages, hasLength(5));
  });

  test('凭证清理失败后重启只清理旧凭证，不重复迁移', () async {
    final from = await create(Market.vivo, demo: false);
    final to = await create(Market.vivo, demo: false);
    final target = addApp(store, 1);
    repo.confirm(from, target, remote(target));
    final old = repo.state.links.single;
    vault.failDelete = true;
    await repo.remove(from, await repo.preview(from, [Migration(old, to)]));
    expect(repo.state.find(from.id)!.deleting, isTrue);
    expect(repo.state.pending, 1);
    final link = repo.state.links.single;
    expect(link.accountId, to.id);
    expect(link.matched, isFalse);
    vault.failDelete = false;
    store.close();
    open();
    await repo.initialize();
    expect(repo.state.find(from.id), isNull);
    expect(repo.state.links.single.id, link.id);
    expect(vault.values.keys.single, store.accounts.credentials[to.id]);
  });
  test('应用宝按应用授权；个人 Apple 密钥无需 Issuer ID', () async {
    final t = await create(Market.tencent, demo: false);
    final target = addApp(store, 1);
    expect(
      () => repo.confirm(t, target, (
        identifier: target.identity.identifier,
        remoteId: '456',
        name: '其他',
      )),
      rejected,
    );
    expect(Market.apple.inputs(true), isNot(contains('Issuer ID')));
    await repo.save(
      alias: '个人',
      market: Market.apple,
      demo: false,
      personal: true,
      fields: credentials(Market.apple, personal: true),
    );
    expect(() => Market.xiaomi.validate({}, false), rejected);
  });

  test('迁移第二条写入失败时首条同步回滚，仍可重试', () async {
    final a = await create(Market.huawei);
    final b = await create(Market.huawei);
    for (final n in [1, 2]) {
      final target = addApp(store, n);
      repo.confirm(a, target, remote(target));
    }
    final before = repo.state.links;
    final changes = await repo.preview(a, [
      for (final link in before) Migration(link, b),
    ]);
    final db = sqlite3.open('${root.path}/library.sqlite');
    try {
      db.execute(
        """CREATE TRIGGER interrupt_migration BEFORE INSERT ON bindings
        WHEN NEW.identifier='cn.example.pine2' BEGIN SELECT RAISE(ABORT, 'test'); END;""",
      );
      await expectLater(
        repo.remove(a, changes),
        throwsA(isA<SqliteException>()),
      );
      expect(
        repo.state.forAccount(a.id).map((link) => link.id),
        before.map((link) => link.id),
      );
      expect(repo.state.forAccount(b.id), isEmpty);
      db.execute('DROP TRIGGER interrupt_migration');
      await repo.remove(a, changes);
      expect(repo.state.forAccount(b.id), hasLength(2));
    } finally {
      db.close();
    }
  });
  test('同渠道账号凭证错放不影响其他账号，不把错放凭证当作可用', () async {
    final a = await create(Market.huawei, demo: false);
    final b = await create(Market.huawei, demo: false);
    final keys = store.accounts.credentials;
    vault.values[keys[a.id]!] = vault.values[keys[b.id]]!;
    await repo.initialize();
    expect(repo.state.find(a.id)!.available, isFalse);
    expect(repo.state.find(b.id)!.available, isTrue);
  });
}
