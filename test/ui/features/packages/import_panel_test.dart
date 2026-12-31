import 'dart:io';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:app_publisher/app/local_repositories.dart';

import '../../../data/fixtures/account_fixtures.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../data/fixtures/package_fixtures.dart';
import '../../../data/fixtures/publish_fixture.dart';

void main() {
  testWidgets('直接进入缓存管理会回填已保存的清理规则，主题切换保留编辑', (tester) async {
    final f = PublishFixture()..open();
    addTearDown(f.dispose);
    final id = f.packages.saveApp('笔记', [
      (platform: 'Android', identifier: 'org.example.notes'),
    ]);
    f.packages.savePolicy((mode: CleanupMode.days, limit: 21), {});
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    container.read(routerProvider).go('/apps/$id/cache');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未使用天数'), findsOneWidget);
    expect(find.text('21'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '30');
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(find.text('30'), findsOneWidget);
    expect(f.packages.state.library.policy.limit, 21);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('直接打开安装包详情时等待读库，切换安装包重新初始化归属', (tester) async {
    final f = PublishFixture()..open();
    addTearDown(f.dispose);
    final files = [
      for (final id in ['one', 'two'])
        zip('${f.root.path}/$id.apk', {
          ...apk(id: 'org.example.$id'),
          'lib/arm64-v8a/example.so': [1],
        }).path,
    ];
    await tester.runAsync(() => f.packages.importFiles(files));
    final [first, second] = f.packages.state.library.packages;
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    final router = container.read(routerProvider)
      ..go('/apps/package/${first.hash}');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    expect(f.packages.protected, contains(first.hash));
    expect(find.text('arm64-v8a'), findsOneWidget);
    expect(find.text('松林笔记'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '仅第一份');
    router.go('/apps/package/${second.hash}');
    await tester.pumpAndSettle();
    expect(f.packages.protected, isNot(contains(first.hash)));
    expect(f.packages.protected, contains(second.hash));
    expect(find.text('松林笔记'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(f.packages.protected, isEmpty);
  });

  testWidgets('旧库未归属安装包可找回、恢复绑定、窄窗清理和重启恢复', (tester) async {
    final temp = Directory.systemTemp.createTempSync();
    final filename = '松林笔记-${'渠道测试' * 9}.apk';
    final source = zip('${temp.path}/$filename', apk());
    final store = PackageStore.open(Directory('${temp.path}/library'));
    final local = LocalRepositories(
      store,
      MemoryVault(),
      reader: (path, ext) => inspectPackage(path, ext, useTools: false),
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final accounts = local.accounts;
    final repo = local.packages;
    await accounts.save(
      alias: '公司 A',
      market: Market.huawei,
      fields: credentials(Market.huawei),
    );
    store.accounts.deferBinding(
      1,
      (platform: 'Android', identifier: 'cn.example.pine'),
      (identifier: 'cn.example.pine', remoteId: '123', name: 'Pine'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith((ref) {
            ref.onDispose(local.close);
            return local;
          }),
        ],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    repo.saveApp('已有应用', [(platform: 'iOS', identifier: 'com.example.notes')]);
    await tester.runAsync(() => repo.importFiles([source.path]));
    await tester.pumpAndSettle();
    expect(find.text('待确认归属 · 1'), findsOneWidget);
    await tap(filename);
    expect(repo.state.batch.single.status, '待确认');
    expect(find.text('用此包准备发布'), findsNothing);
    expect(find.text('检测到签名，尚未验证'), findsOneWidget);
    await tap('已有应用');
    expect(find.text('应用名称'), findsNothing);
    expect(find.textContaining('com.example.notes'), findsOneWidget);
    expect(repo.state.library.packages.single.appId, isNull);
    await tap('新建应用');
    expect(find.text('应用名称'), findsOneWidget);
    await tap('确认归属');
    expect(find.byType(FDialog), findsOneWidget);
    await tap('稍后处理');
    await tap('查看应用');
    expect(find.textContaining('cn.example.pine'), findsWidgets);
    await tap('渠道配置');
    await tap('恢复绑定');
    expect(accounts.state.waiting, isEmpty);
    expect(accounts.state.links.single.matched, isFalse);
    await tap('返回');
    expect(find.textContaining('待核验'), findsWidgets);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.binding.setSurfaceSize(const Size(320, 240));
    await tester.pumpAndSettle();
    await tap('管理缓存');
    await tap('保留版本数');
    await tap('预览规则变更');
    expect(find.byType(FDialog), findsOneWidget);
    expect(repo.state.library.policy.mode, CleanupMode.manual);
    await tap('确认保存');
    expect(repo.state.library.policy.mode, CleanupMode.versions);
    await tap(filename);
    await tap('预览清理（1）');
    await tap('取消');
    expect(repo.state.library.packages.single.cached, isTrue);
    await tap('预览清理（1）');
    expect(find.byType(FDialog), findsOneWidget);
    final release = repo.retain(repo.state.library.packages.single.hash);
    await tap('确认清理');
    expect(repo.state.library.packages.single.cached, isTrue);
    expect(find.textContaining('跳过 1 份副本'), findsOneWidget);
    release();
    await tap('返回');
    await tap('管理缓存');
    await tap(filename);
    await tap('预览清理（1）');
    await tap('确认清理');
    expect(repo.state.library.packages.single.cached, isFalse);
    expect(source.existsSync(), isTrue);
    expect(repo.state.message, isNull);
    expect(find.textContaining('已释放'), findsOneWidget);
    await tap('返回');
    expect(find.textContaining('副本已清理'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    final reopened = PackageStore.open(Directory('${temp.path}/library'));
    try {
      expect(reopened.accounts.snapshot({}).links.single.matched, isFalse);
      expect(reopened.snapshot().packages.single.cached, isFalse);
    } finally {
      reopened.close();
    }
  });
}
