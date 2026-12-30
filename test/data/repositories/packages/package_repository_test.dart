import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:app_publisher/data/models/packages.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:app_publisher/data/repositories/packages/package_repository.dart';
import 'package:app_publisher/data/repositories/packages/retention.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/package_fixtures.dart';

void main() {
  late Directory temp, root;
  late PackageRepository repo;
  late PackageStore store;
  Verification? override;
  var fail = false;
  void open() {
    store = PackageStore.open(root);
    repo = PackageRepository(
      store,
      reader: (path, ext) async {
        if (fail) throw const FileSystemException('Disk full');
        final info = await inspectPackage(path, ext, useTools: false);
        return override == null
            ? info
            : PackageInfo(
                identity: info.identity,
                version: info.version,
                build: info.build,
                signature: override!,
              );
      },
    );
  }

  setUp(() {
    temp = Directory.systemTemp.createTempSync();
    root = Directory('${temp.path}/cache');
    override = null;
    fail = false;
    open();
  });
  tearDown(() {
    store.close();
    temp.deleteSync(recursive: true);
  });
  String create(String name, Map<String, List<int>> data) =>
      zip('${temp.path}/$name', data).path;
  Library library() => repo.state.library;
  Future<LocalPackage> add(String path, {int? id}) async {
    await repo.importFiles([path]);
    final hash = repo.state.batch.single.hash;
    expect(hash, isNotNull, reason: repo.state.batch.single.status);
    if (library().find(hash!)!.appId == null) {
      repo.confirm(hash, appId: id, name: '松林笔记');
    }
    return library().find(hash)!;
  }

  test('下载复用本地校验，不保留链接，拒绝重定向和摘要不符', () async {
    const id = (platform: 'Android', identifier: 'cn.example.pine');
    final bytes = File(create('a.apk', apk())).readAsBytesSync();
    var status = 200;
    repo = PackageRepository(
      store,
      reader: repo.reader,
      transport: () => MockClient((r) async {
        expect(r.followRedirects, false);
        return http.Response.bytes(bytes, status);
      }),
    );
    final app = repo.saveApp('松林', [id]);
    const address = 'https://files.example.org/object?auth=private';
    await expectLater(
      repo.importUrl('http://example.org', app, id),
      throwsA(isA<ImportFailure>()),
    );
    await repo.importUrl(address, app, id, digest: '0' * 64);
    expect(repo.state.batch.single.status, contains('不一致'));
    expect(store.staging.existsSync(), isFalse);
    status = 302;
    await repo.importUrl(address, app, id);
    expect(repo.state.batch.single.hash, isNull);
    status = 200;
    final digest = sha256.convert(bytes).toString();
    await repo.importUrl(address, app, id, digest: digest);
    expect(repo.state.batch.single.hash, digest);
    expect(library().find(digest)!.filename, 'download.apk');
    expect(library().find(digest)!.appId, app);
    expect(repo.state.batch.toString(), isNot(contains('private')));
  });

  test('直链截断、过大、取消、空间不足或签名无效时清理临时文件', () async {
    const id = (platform: 'Android', identifier: 'cn.example.pine');
    final bytes = File(create('a.apk', apk())).readAsBytesSync();
    final app = repo.saveApp('松林', [id]);
    const url = 'https://files.example.org/object?auth=private';
    for (final scenario in ['截断', '过大', '取消', '空间', '签名', '无长度']) {
      fail = scenario == '空间';
      override = scenario == '签名'
          ? (status: Signature.invalid, signer: null)
          : null;
      Stream<List<int>> stream() async* {
        yield bytes.sublist(0, 20);
        if (scenario == '取消') repo.cancel();
        if (scenario != '截断') yield bytes.sublist(20);
      }

      repo = PackageRepository(
        store,
        reader: repo.reader,
        transport: () => MockClient.streaming(
          (r, b) async => http.StreamedResponse(
            stream(),
            200,
            contentLength: switch (scenario) {
              '过大' => 7 << 30,
              '无长度' => null,
              _ => bytes.length,
            },
          ),
        ),
      );
      await repo.importUrl(url, app, id);
      final result = repo.state.batch.single;
      expect(result.hash, isNull, reason: scenario);
      expect(result.status, isNot(contains('private')));
      expect(store.staging.existsSync(), isFalse);
      expect(library().packages, isEmpty);
    }
  });

  test('无包建应用、追加平台、标识冲突回滚和指定平台导入', () async {
    const android = (platform: 'Android', identifier: 'cn.example.pine');
    const ios = (platform: 'iOS', identifier: 'cn.example.pine');
    final invalid = throwsA(isA<ImportFailure>());
    expect(() => repo.saveApp('松林', []), invalid);
    expect(() => repo.saveApp(' ', [android]), invalid);
    expect(
      () => repo.saveApp('松林', [(platform: 'Android', identifier: 'broken')]),
      invalid,
    );
    final id = repo.saveApp('松林', [android]);
    expect(() => repo.saveApp('重复', [ios, android]), invalid);
    expect(library().apps.length, 1);
    expect(repo.owner(ios), isNull);
    repo.saveApp('松林笔记', [ios], appId: id);
    store.close();
    open();
    expect(library().identities(id), unorderedEquals([android, ios]));
    expect(library().apps[id], '松林笔记');
    final path = create('a.apk', apk());
    await repo.importFiles([path], preferred: id, expected: ios);
    expect(repo.state.batch.single.status, contains('不符'));
    expect(library().packages, isEmpty);
    await repo.importFiles([path], preferred: id, expected: android);
    expect(library().forApp(id), hasLength(1));
  });

  test('短暂的只读事务不应中断队列写入', () async {
    final ready = ReceivePort();
    addTearDown(ready.close);
    final path = '${root.path}/library.sqlite';
    await Isolate.spawn(_holdReader, (path, ready.sendPort));
    final events = StreamIterator<dynamic>(ready);
    expect(await events.moveNext(), isTrue);
    expect(events.current, 'locked');
    store.tasks.db.execute('UPDATE queue_settings SET parallel=2');
    expect(await events.moveNext(), isTrue);
    expect(events.current, 'released');
    expect(store.tasks.settings.parallel, 2);
  });

  test('拒绝未来版本时不创建旧表或写入默认值，并释放文件锁', () {
    final dir = Directory('${temp.path}/future')..createSync();
    final path = '${dir.path}/library.sqlite';
    sqlite3.open(path)
      ..userVersion = 12
      ..close();
    expect(() => PackageStore.open(dir), throwsA(isA<ImportFailure>()));
    final db = sqlite3.open(path);
    expect(db.userVersion, 12);
    expect(db.select('SELECT name FROM sqlite_master'), isEmpty);
    db.userVersion = 0;
    db.close();
    PackageStore.open(dir).close();
  });

  test('批量自动归档，异常独立重试，待确认及副本跨重启保留', () async {
    final app = await add(create('first.apk', apk(version: '2.4', code: 24)));
    final a = create('a.apk', apk());
    final b = create('b.apk', apk(id: 'cn.example.pine.huawei'));
    final bad = File('${temp.path}/bad.ipa')..writeAsStringSync('bad');
    await repo.importFiles([
      a,
      b,
      File(a).copySync('${temp.path}/copy.apk').path,
      bad.path,
    ]);
    expect(repo.state.batch.map((e) => e.status), [
      '已导入',
      '待确认',
      '已存在',
      '安装包为空或不完整',
    ]);
    expect(library().packages, hasLength(3));
    final pending = repo.state.batch[1].hash!;
    create('bad.ipa', ipa());
    await repo.retry(3);
    expect(library().packages, hasLength(4));
    File(b).deleteSync();
    store.staging.writeAsStringSync('partial');
    store.close();
    open();
    expect(store.staging.existsSync(), isFalse);
    expect(library().find(pending)!.cached, isTrue);
    expect(library().find(pending)!.appId, isNull);
    repo.confirm(pending, appId: app.appId);
    expect(library().forApp(app.appId!), hasLength(3));
  });

  test('同一平台、标识和版本整体保留，独立标识不受影响，清理后恢复', () async {
    final original = create('23.apk', apk(version: '2.3', code: 23));
    final old = await add(original);
    await add(create('24.apk', apk(version: '2.4', code: 24)));
    await add(
      create('24b.apk', {
        ...apk(version: '2.4', code: 24),
        'channel': [0],
      }),
    );
    await add(create('25.apk', apk()));
    await add(
      create(
        '22.apk',
        apk(id: 'cn.example.pine.huawei', version: '2.2', code: 22),
      ),
      id: old.appId,
    );
    await add(create('21.ipa', ipa(version: '2.1')), id: old.appId);
    const policy = (mode: CleanupMode.versions, limit: 2);
    expect(library().policy.mode, CleanupMode.manual);
    expect(repo.preview(policy).single.hash, old.hash);
    final release = repo.retain(old.hash);
    final other = repo.retain(old.hash);
    release();
    expect(repo.preview(policy), isEmpty);
    repo.clean({old.hash});
    expect(library().find(old.hash)!.cached, isTrue);
    other();
    repo.savePolicy(policy, {old.hash});
    expect(library().find(old.hash)!.cached, isFalse);
    expect(File(original).existsSync(), isTrue);
    store.close();
    open();
    expect(library().policy, policy);
    repo.savePolicy((mode: CleanupMode.manual, limit: 2), {});
    await add(original);
    expect(library().packages, hasLength(6));
    expect(library().find(old.hash)!.cached, isTrue);
    expect(
      cleanupCandidates(library(), (
        mode: CleanupMode.days,
        limit: 3,
      ), DateTime.now().add(const Duration(days: 4))),
      hasLength(6),
    );
  });

  test('删除最后一个安装包仍保留已确认签名依据', () async {
    override = (status: Signature.verified, signer: 'old');
    final prev = await add(create('first.apk', apk()));
    repo.deletePackage(prev.hash);
    expect(library().packages, isEmpty);
    expect(store.copy(prev.hash).existsSync(), isFalse);
    override = (status: Signature.verified, signer: 'new');
    await repo.importFiles(
      [create('two.apk', apk(version: '2.6', code: 26))],
      preferred: prev.appId,
      expected: prev.info.identity,
    );
    final imported = library().packages.single;
    expect(imported.appId, isNull);
    expect(imported.conflict, contains('签名'));
  });

  test('签名变化保留原映射，验签失败无法通过确认绕过', () async {
    override = (status: Signature.verified, signer: 'old');
    final prev = await add(create('first.apk', apk()));
    override = (status: Signature.verified, signer: 'new');
    final path = create('two.apk', apk(version: '2.6', code: 26));
    await repo.importFiles([path]);
    final row = library().packages.first;
    expect(row.conflict, contains('签名'));
    expect(
      () => repo.confirm(row.hash, name: '另一款'),
      throwsA(isA<ImportFailure>()),
    );
    repo.confirm(row.hash, appId: prev.appId);
    override = (status: Signature.invalid, signer: null);
    await repo.importFiles([path]);
    expect(library().find(row.hash)!.info.signature.status, Signature.invalid);
    override = null;
    await repo.importFiles([path]);
    expect(repo.state.batch.single.status, contains('禁止发布'));
  });

  test('取消、存储故障不留下可用记录，清理跳过待确认项', () async {
    final path = create('a.ipa', ipa());
    repo.changed = repo.cancel;
    await repo.importFiles([path, path]);
    expect(repo.state.batch.every((item) => item.status == '已取消'), isTrue);
    repo.changed = null;
    fail = true;
    await repo.importFiles([path]);
    expect(repo.state.batch.single.status, contains('磁盘空间'));
    expect(library().packages, isEmpty);
    expect(store.staging.existsSync(), isFalse);
    fail = false;
    await repo.retry(0);
    final hash = library().packages.single.hash;
    repo.clean({hash});
    expect(store.copy(hash).existsSync(), isTrue);
  });

  test('同标识只需首次确认，省略工具时保存签名提示', () async {
    await repo.importFiles([
      create('a.apk', apk()),
      create('b.apk', {
        ...apk(),
        'channel': [2],
      }),
      create('c.apk', apk(id: 'cn.example.pine.other')),
    ]);
    final hash = repo.state.batch.first.hash!;
    repo.confirm(hash, name: '松林笔记');
    expect(library().forApp(library().apps.keys.single), hasLength(2));
    expect(library().packages.where((p) => p.appId == null), hasLength(1));
    expect(library().find(hash)!.info.signature.status, Signature.detected);
  });
  test('iOS 按数字段排序，无法排序的版本不自动移除', () async {
    final first = await add(create('9.ipa', ipa(version: '2.9')));
    await add(create('10.ipa', ipa(version: '2.10')));
    await add(create('rc.ipa', ipa(version: '2.9-rc')));
    final policy = (mode: CleanupMode.versions, limit: 1);
    expect(repo.preview(policy).single.hash, first.hash);
    repo.savePolicy(policy, {first.hash});
    await add(create('11.ipa', ipa(version: '2.11')));
    expect(
      library().packages.where((p) => p.cached).map((p) => p.info.version),
      ['2.11', '2.9-rc'],
    );
  });
  test('丢失或截断的缓存重启后不可用，原件可恢复', () async {
    final file = create('saved.apk', apk());
    final item = await add(file);
    store.copy(item.hash).writeAsBytesSync([1]);
    store.close();
    open();
    expect(library().find(item.hash)!.cached, isFalse);
    await add(file);
    expect(
      store.copy(item.hash).readAsBytesSync(),
      File(file).readAsBytesSync(),
    );
    expect(library().packages.length, 1);
  });

  test('升级中断后重试被占用的缓存，重新导入则撤销清理', () async {
    final source = create('busy.apk', apk());
    final item = await add(source);
    final file = store.copy(item.hash);
    store.tasks.db.execute('INSERT INTO cache_cleanup VALUES(?)', [item.hash]);
    store.close();
    IOOverrides.runZoned(
      open,
      createFile: (path) =>
          path == file.path ? _BusyFile(file) : Zone.root.run(() => File(path)),
    );
    expect(store.tasks.db.select('SELECT * FROM cache_cleanup'), hasLength(1));
    await repo.importFiles([source]);
    expect(store.tasks.db.select('SELECT * FROM cache_cleanup'), isEmpty);
    expect(file.existsSync(), isTrue);
    store.tasks.db.execute('INSERT INTO cache_cleanup VALUES(?)', [item.hash]);
    store.close();
    open();
    expect(file.existsSync(), isFalse);
    expect(File(source).existsSync(), isTrue);
  });

  test('文件被占用，保留索引并允许重试', () async {
    final item = await add(create('busy.apk', apk()));
    final file = store.copy(item.hash);
    IOOverrides.runZoned(
      () => repo.clean({item.hash}),
      createFile: (path) {
        expect(path, file.path);
        return _BusyFile(file);
      },
    );
    expect(repo.state.message, contains('已释放 0 字节'));
    expect(repo.state.message, contains('无法删除'));
    expect(library().find(item.hash)!.cached, isTrue);
    expect(file.existsSync(), isTrue);
    expect(repo.clean({item.hash}), item.size);
    expect(repo.state.message, isNull);
    expect(file.existsSync(), isFalse);
  });
}

void _holdReader((String, SendPort) args) {
  final db = sqlite3.open(args.$1, mode: OpenMode.readOnly);
  try {
    db.execute('BEGIN');
    db.select('SELECT * FROM queue_settings');
    args.$2.send('locked');
    sleep(const Duration(milliseconds: 60));
  } finally {
    db.close();
    args.$2.send('released');
  }
}

class _BusyFile implements File {
  _BusyFile(this.file);
  final File file;
  @override
  String get path => file.path;
  @override
  int lengthSync() => file.lengthSync();
  @override
  void deleteSync({bool recursive = false}) =>
      throw const FileSystemException('busy');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
