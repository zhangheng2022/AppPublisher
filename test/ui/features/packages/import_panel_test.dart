import 'dart:io';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/packages.dart';
import 'package:app_publisher/data/repositories/package_repository.dart';
import 'package:app_publisher/data/services/package_reader.dart';
import 'package:app_publisher/data/services/package_store.dart';
import 'package:app_publisher/ui/local_repositories.dart';
import 'package:app_publisher/data/repositories/account_repository.dart';

import '../../../data/account_fixtures.dart';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../data/fixtures.dart';

void main() {
  testWidgets('工作台拖放、确认归属、绑定渠道、窄窗清理和重启恢复', (tester) async {
    final temp = Directory.systemTemp.createTempSync();
    final filename = '松林笔记-${'渠道测试' * 9}.apk';
    final source = zip('${temp.path}/$filename', apk());
    final store = PackageStore.open(Directory('${temp.path}/library'));
    final repo = PackageRepository(
      store,
      reader: (path, ext) => inspectPackage(path, ext, useTools: false),
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final accounts = AccountRepository(store.accounts, MemoryVault());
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
            ref.onDispose(repo.close);
            return (packages: repo, accounts: accounts);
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

    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    expect(target.enable, isTrue);
    await tester.runAsync(() async {
      target.onDragDone!(
        DropDoneDetails(
          files: [DropItemFile(source.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      while (repo.state.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(repo.state.batch.single.status, '待确认');
    expect(find.text('用此包准备发布'), findsNothing);
    await tap('确认归属');
    expect(find.text('检测到签名，尚未验证'), findsOneWidget);
    await tap('确认归属');
    await tap('稍后处理');
    await tap('用此包准备发布');
    expect(find.textContaining('已选 · $filename'), findsOneWidget);
    await tap('绑定渠道');
    await tap('返回');
    expect(find.textContaining('已选 · $filename'), findsOneWidget);
    await tap('返回');
    expect(repo.publishing.has(1), isFalse);
    await tap(filename);
    await tap('查看应用');
    expect(find.text('Android  ·  cn.example.pine'), findsOneWidget);

    await tap('渠道绑定');
    await tap('恢复绑定');
    expect(accounts.state.waiting, isEmpty);
    expect(accounts.state.links.single.matched, isFalse);
    await tap('解绑');
    await tap('确认解除绑定');
    await tap('华为 · 公司 A · #1（本地）');
    await tester.enterText(find.byType(EditableText).first, 'Pine');
    await tester.enterText(find.byType(EditableText).last, '123');
    await tap('保存待验证的绑定');
    await tap('返回');
    expect(find.textContaining('待核验'), findsWidgets);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.binding.setSurfaceSize(const Size(320, 240));
    await tester.pumpAndSettle();
    await tap('管理缓存');
    await tap('保留版本数');
    await tap('预览规则变更');
    expect(repo.state.library.policy.mode, CleanupMode.manual);
    await tap('确认保存');
    expect(repo.state.library.policy.mode, CleanupMode.versions);
    await tap(filename);
    await tap('预览清理（1）');
    await tap('取消');
    expect(repo.state.library.packages.single.cached, isTrue);
    await tap('预览清理（1）');
    await tap('确认清理');
    expect(repo.state.library.packages.single.cached, isFalse);
    expect(source.existsSync(), isTrue);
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
