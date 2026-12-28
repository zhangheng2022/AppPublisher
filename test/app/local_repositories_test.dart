import 'dart:async';
import 'dart:io';

import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/fixtures/account_fixtures.dart';
import '../data/fixtures/package_fixtures.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync());
  tearDown(() => root.deleteSync(recursive: true));

  test('组装仓库失败释放独占锁，更正设置后可以重开', () async {
    final store = PackageStore.open(root);
    store.tasks.db.execute("UPDATE policy SET mode='invalid'");
    store.close();
    await expectLater(LocalRepositories.open(root), throwsArgumentError);
    final recovered = PackageStore.open(root);
    recovered.tasks.db.execute("UPDATE policy SET mode='manual'");
    recovered.close();
    final session = await LocalRepositories.open(root);
    expect(session.packages.state.library.packages, isEmpty);
    await session.close();
  });

  test('重复关闭会话只停止一次，等待导入清理后释放数据库', () async {
    final store = PackageStore.open(root);
    final started = Completer<void>();
    final resume = Completer<void>();
    final local = LocalRepositories(
      store,
      MemoryVault(),
      reader: (path, ext) async {
        started.complete();
        await resume.future;
        return inspectPackage(path, ext, useTools: false);
      },
    );
    final file = zip('${root.path}/input.apk', apk());
    local.queue.start();
    final importing = local.packages.importFiles([file.path]);
    await started.future;
    final closing = local.close();
    expect(local.close(), same(closing));
    expect(store.tasks.onQueued, isNull);
    expect(store.staging.existsSync(), isTrue);
    expect(store.snapshot().packages, isEmpty);
    resume.complete();
    await importing;
    await closing;
    expect(store.staging.existsSync(), isFalse);
    expect(file.existsSync(), isTrue);
    final reopened = PackageStore.open(root);
    expect(reopened.snapshot().packages, isEmpty);
    reopened.close();
  });
}
