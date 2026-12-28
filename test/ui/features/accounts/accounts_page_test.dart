import 'dart:io';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/repositories/account_repository.dart';
import 'package:app_publisher/data/repositories/package_repository.dart';
import 'package:app_publisher/data/services/package_store.dart';
import 'package:app_publisher/ui/local_repositories.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../data/account_fixtures.dart';

void main() {
  late Directory root;
  late PackageStore store;
  late AccountRepository repo;
  late MemoryVault vault;
  setUp(() {
    root = Directory.systemTemp.createTempSync();
    store = PackageStore.open(root);
    addApp(store, 1);
    vault = MemoryVault();
    repo = AccountRepository(store.accounts, vault);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });
  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith(
            (_) => (packages: PackageRepository(store), accounts: repo),
          ),
        ],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label, {int index = 0}) async {
    final target = find.text(label).at(index);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('深色窄窗、键盘、密钥遮蔽和本地账号编辑', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await launch(tester);
    await tap(tester, '渠道账号');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('添加账号').first)).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('模拟账号'), findsNothing);
    expect(find.text('Issuer ID'), findsOneWidget);
    await tap(tester, '个人密钥');
    expect(find.text('Issuer ID'), findsNothing);
    await tap(tester, '返回');
    await tester.binding.setSurfaceSize(const Size(320, 240));
    await tester.pumpAndSettle();
    await tap(tester, '添加账号', index: 1);
    expect(
      tester
          .widgetList<EditableText>(find.byType(EditableText))
          .last
          .obscureText,
      isTrue,
    );
    for (final (i, value) in ['公司甲', 'synthetic-id', 'secret-test'].indexed) {
      await tester.enterText(find.byType(EditableText).at(i), value);
      await tester.pumpAndSettle();
    }
    await tap(tester, '保存账号');
    expect(repo.state.accounts.single.market, Market.huawei);
    expect(vault.values.length, 1);
    await tap(tester, '公司甲 · #1');
    await tap(tester, '编辑账号');
    expect(find.byType(FTextField), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '公司乙');
    await tester.pumpAndSettle();
    await tap(tester, '保存账号');
    expect(repo.state.accounts.single.alias, '公司乙');
    expect(vault.values.length, 1);
  });
}
