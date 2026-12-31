import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../data/fixtures/package_fixtures.dart';
import '../../../data/fixtures/history_fixture.dart';
import '../../../data/fixtures/live_fixture.dart';

void main() {
  testWidgets('窄窗口全选跳过审核中批次，取消后可批量删除，详情支持单删', (t) async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    await t.runAsync(() async {
      final file = await f.add('示例.apk', apk());
      await f.bindOnline(Market.huawei, file);
      await f.repo.confirm(
        await f.repo.check(1),
        acceptVersion: true,
        acceptSignature: true,
      );
      fillHistory(f, 4);
      f.store.tasks.db.execute(
        "UPDATE reviews SET stage='listed' WHERE job<>1",
      );
    });
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    final router = container.read(routerProvider)..go('/releases');
    await t.binding.setSurfaceSize(const Size(320, 520));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('批量删除');
    expect(t.widget<FCheckbox>(find.byKey(const ValueKey(1))).enabled, isFalse);
    await tap('全选本页可删除的批次');
    expect(find.text('删除所选（3）'), findsOneWidget);
    await tap('筛选批次');
    await tap('华为');
    expect(find.text('删除所选（0）'), findsOneWidget);
    await tap('全选本页可删除的批次');
    final second = find.byKey(const ValueKey(2));
    await t.ensureVisible(second);
    await t.pumpAndSettle();
    await t.tap(second);
    await t.pumpAndSettle();
    await tap('删除所选（2）');
    await tap('取消');
    expect(f.local.queue.historyPage().total, 4);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await tap('删除所选（2）');
    Focus.of(t.element(find.text('确认删除'))).requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('发布队列 · 2 批'), findsOneWidget);
    expect(f.local.queue.batch(4), isNull);
    router.go('/releases/batch/2');
    await t.pumpAndSettle();
    await tap('删除记录');
    await tap('确认删除');
    expect(find.text('发布队列 · 1 批'), findsOneWidget);
    router.go('/releases/batch/2');
    await t.pumpAndSettle();
    expect(find.text('未找到此批次'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('空队列隐藏无效筛选，可用键盘前往应用管理', (tester) async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    container.read(routerProvider).go('/releases');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还没有发布记录'), findsOneWidget);
    expect(find.text('筛选批次'), findsNothing);
    expect(find.text('队列设置'), findsOneWidget);
    Focus.of(tester.element(find.text('前往应用管理'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('创建第一个应用'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('历史按页显示，切换筛选回到第一页，详情与原批次一致', (tester) async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    await tester.runAsync(() async {
      final file = await f.add('示例.apk', apk());
      final d = f.repo.read(1)..notes = '合成批次';
      d.rows.add(await f.bind(Market.huawei, file));
      f.repo.save(d);
      await f.repo.confirm(
        await f.repo.check(1),
        acceptVersion: true,
        acceptSignature: true,
      );
      fillHistory(f, 21);
    });
    await tester.binding.setSurfaceSize(const Size(320, 380));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('记录');
    final router = ProviderScope.containerOf(
      tester.element(find.byType(AppPublisher)),
    ).read(routerProvider);
    expect(canInstallUpdate(router), isTrue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tap('队列设置');
    expect(find.byType(FDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(FDialog), findsNothing);
    await tap('队列设置');
    expect(find.text('保存设置').hitTestable(), findsOneWidget);
    expect(canInstallUpdate(router), isFalse);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.byType(FDialog), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, '21');
    await tester.pumpAndSettle();
    expect(find.text('请输入 1 至 20 的整数'), findsOneWidget);
    await tap('恢复默认值');
    expect(
      tester.getBottomLeft(find.text('恢复默认值')).dy,
      lessThan(tester.getTopLeft(find.text('取消')).dy),
    );
    expect(
      tester.getCenter(find.text('取消')).dy,
      tester.getCenter(find.text('保存设置')).dy,
    );
    expect(find.text('请输入 1 至 20 的整数'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(FDialog), findsNothing);
    expect(canInstallUpdate(router), isTrue);
    await tap('队列设置');
    await tester.enterText(find.byType(EditableText).first, '7');
    await tester.pumpAndSettle();
    f.local.queue.tasks.db.execute('PRAGMA query_only = ON');
    try {
      await tap('保存设置');
      expect(find.text('保存失败，请重试').hitTestable(), findsOneWidget);
      expect(find.byType(FDialog), findsOneWidget);
      expect(f.local.queue.settings.parallel, isNot(7));
    } finally {
      f.local.queue.tasks.db.execute('PRAGMA query_only = OFF');
    }
    await tap('保存设置');
    expect(f.local.queue.settings.parallel, 7);
    expect(find.text('队列设置已保存'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 2 页 · 21 批'), findsOneWidget);
    await tap('已结束');
    expect(find.text('没有符合条件的批次，请调整筛选。'), findsOneWidget);
    await tap('清除筛选');
    expect(find.text('第 1 / 2 页 · 21 批'), findsOneWidget);
    expect(find.textContaining(RegExp(r'  #1$')), findsNothing);
    expect(find.byType(FPagination), findsOneWidget);
    await tap('筛选批次');
    await tap('华为');
    await tap('松林笔记 #1');
    await tap('2');
    await tap('收起筛选');
    expect(find.text('华为'), findsOneWidget);
    expect(find.text('松林笔记 #1'), findsOneWidget);
    expect(find.text('第 2 / 2 页 · 21 批'), findsOneWidget);
    expect(find.textContaining(RegExp(r'  #1$')), findsOneWidget);
    await tap('提审已受理 · 21');
    await tap('筛选批次');
    await tap('收起筛选');
    expect(
      tester
          .widget<FButton>(find.widgetWithText(FButton, '提审已受理 · 21'))
          .selected,
      isTrue,
    );
    expect(find.text('第 1 / 2 页 · 21 批'), findsOneWidget);
    final recent = find.textContaining('  #21').first;
    await tester.ensureVisible(recent);
    await tester.pumpAndSettle();
    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(find.text('任务详情 · #21'), findsOneWidget);
    expect(find.textContaining('示例.apk'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
