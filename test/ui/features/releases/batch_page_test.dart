import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';

import '../../../data/fixtures/package_fixtures.dart';
import '../../../data/fixtures/live_fixture.dart';

void main() {
  late LiveFixture f;
  setUp(() async {
    f = LiveFixture()..open();
    final file = await f.add('pine-universal.apk', apk());
    final d = f.repo.read(1)..notes = '修复离线同步问题';
    d.rows.addAll([
      await f.bind(Market.huawei, file),
      await f.bind(Market.honor, file),
    ]);
    f.repo.save(d);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    await f.local.queue.tick();
    f.store.tasks.db.execute(
      "UPDATE release_jobs SET phase='waiting',due=9999999999999 WHERE id=2",
    );
  });
  tearDown(() => f.dispose());
  testWidgets('损坏的确认快照不阻断应用首页，详情禁止操作且保留原记录', (t) async {
    final db = f.store.tasks.db;
    db.execute("UPDATE mock_confirmations SET payload='{' WHERE id=1");
    await t.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('应用管理'), findsWidgets);
    await t.tap(find.text('发布记录').first);
    await t.pumpAndSettle();
    for (
      var i = 0;
      i < 100 && find.textContaining('正在读取版本').evaluate().isNotEmpty;
      i++
    ) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    final damaged = find.textContaining('版本记录异常');
    await t.ensureVisible(damaged);
    await t.pumpAndSettle();
    await t.tap(damaged);
    await t.pumpAndSettle();
    expect(find.textContaining('无法读取此批次'), findsOneWidget);
    expect(find.text('继续提审'), findsNothing);
    expect(
      db.select('SELECT payload FROM mock_confirmations').single['payload'],
      '{',
    );
    expect(db.select('SELECT * FROM release_jobs'), hasLength(2));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('待核实暂存文件时仅展示两种核实结果，暂停和恢复不改变回执', (t) async {
    final queue = ReleaseQueue(f.store, live: f.live);
    addTearDown(queue.close);
    queue.tasks.db.execute("""
      UPDATE release_jobs SET phase='verifyReceipt',due=0 WHERE id=2;
      UPDATE release_files SET receipt='synthetic',offset=size WHERE job=2;
    """);
    f.requests.clear();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1264, 720);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith((_) => f.local),
          queueProvider.overrideWithValue(queue),
        ],
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder button) async {
      await t.tap(button);
      await t.pumpAndSettle();
    }

    await tap(find.text('查看待办'));
    final menu = find.byWidgetPredicate(
      (w) => w is FButton && w.semanticsLabel == '更多目标操作 · 荣耀 #2',
    );
    final valid = find.text('已核实有效，继续');
    final expired = find.text('标记暂存已过期');
    final panel = find.ancestor(of: valid, matching: find.byType(FCard)).first;
    expect(
      find.descendant(of: panel, matching: find.text('暂停目标')),
      findsNothing,
    );
    expect(t.getCenter(valid).dy, closeTo(t.getCenter(menu).dy, 1));
    expect(t.getCenter(expired).dy, closeTo(t.getCenter(menu).dy, 1));
    await tap(menu);
    await tap(find.widgetWithText(FItem, '暂停目标'));
    expect(queue.tasks.job(2).paused, isTrue);
    expect(valid, findsNothing);
    await tap(find.text('恢复目标'));
    expect(queue.tasks.job(2).files.single.receipt, 'synthetic');
    await tap(expired);
    expect(queue.tasks.job(2).phase, TaskPhase.expired);
    expect(find.text('重新上传'), findsOneWidget);
    expect(f.requests, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('重传过期文件需确认，取消时任务不变', (t) async {
    final q = f.local.queue;
    f.store.tasks.db.execute(
      "UPDATE release_jobs SET phase='expired',due=0 WHERE id=2",
    );
    f.requests.clear();
    await t.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label).first;
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('查看待办');
    final menu = find.byWidgetPredicate(
      (w) => w is FButton && w.semanticsLabel == '更多批次操作',
    );
    await t.tap(menu);
    await t.pumpAndSettle();
    expect(find.text('队列设置'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('确认取消批次'), findsOneWidget);
    await tap('取消');
    expect(q.tasks.job(2).phase, TaskPhase.expired);
    await tap('重新上传');
    expect(find.byType(FDialog), findsOneWidget);
    await tap('取消');
    expect(q.tasks.job(2).phase, TaskPhase.expired);
    await tap('重新上传');
    await tap('确认重传');
    expect(q.tasks.job(2).phase, TaskPhase.queued);
    expect(f.requests, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('待核实查询按钮等到限流结束自动恢复', (t) async {
    var now = DateTime(2026, 12, 25);
    final queue = ReleaseQueue(f.store, live: f.live, clock: () => now);
    addTearDown(queue.close);
    final until = queue.now + 180000;
    queue.tasks.db.execute(
      "UPDATE release_jobs SET phase='unknown',stopped=1,due=? WHERE id=2",
      [until],
    );
    queue.tasks.checkpoint(2, 'pollLimitedUntil', '$until');
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith((_) => f.local),
          queueProvider.overrideWithValue(queue),
        ],
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    final batch = find.text('查看待办');
    await t.ensureVisible(batch);
    await t.pumpAndSettle();
    await t.tap(batch);
    await t.pumpAndSettle();
    final query = find.widgetWithText(FButton, '查询提交结果');
    expect(t.widget<FButton>(query).onPress, isNull);
    expect(find.textContaining('查询受限'), findsOneWidget);
    now = now.add(const Duration(seconds: 180));
    await t.pump(const Duration(seconds: 180));
    expect(t.widget<FButton>(query).onPress, isNotNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('限流阻止提前重试，其他目标仍可操作', (tester) async {
    var now = DateTime(2026, 12, 25);
    final queue = ReleaseQueue(f.store, live: f.live, clock: () => now);
    addTearDown(queue.close);
    f.store.tasks.db.execute("UPDATE release_jobs SET due=? WHERE id=2", [
      queue.now + 10000,
    ]);
    expect(queue.retryLimited(queue.tasks.job(2)), isTrue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith((_) => f.local),
          queueProvider.overrideWithValue(queue),
        ],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    final batch = find.text('查看待办');
    await tester.ensureVisible(batch);
    await tester.pumpAndSettle();
    await tester.tap(batch);
    await tester.pumpAndSettle();
    final retry = find.widgetWithText(FButton, '重试此目标');
    expect(tester.widget<FButton>(retry).onPress, isNull);
    expect(
      tester.widget<FButton>(find.widgetWithText(FButton, '继续提审')).onPress,
      isNotNull,
    );
    expect(find.textContaining('10 秒后重试'), findsOneWidget);
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('9 秒后重试'), findsOneWidget);
    expect(tester.widget<FButton>(retry).onPress, isNull);
    now = now.add(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(tester.widget<FButton>(retry).onPress, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('应用首页和发布记录共享部分成功的批次，单独提审与取消', (tester) async {
    final q = f.local.queue;
    expect(q.tasks.job(1).phase, TaskPhase.staged);
    expect(q.tasks.job(2).phase, TaskPhase.waiting);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1264, 681));
    final container = ProviderContainer(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = label == '  #1'
          ? find.textContaining(label).first
          : find.text(label).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('查看待办');
    expect(find.textContaining('等待重试 1'), findsOneWidget);
    final menus = find
        .byWidgetPredicate(
          (w) =>
              w is FButton && (w.semanticsLabel?.startsWith('更多目标操作') ?? false),
        )
        .hitTestable();
    expect(menus, findsNWidgets(2));
    expect(
      tester.getTopLeft(menus.first).dx,
      lessThan(tester.getTopLeft(menus.last).dx),
    );
    expect(find.text('操作记录'), findsNothing);
    await tester.tap(menus.first);
    await tester.pumpAndSettle();
    await tap('操作记录');
    expect(find.byType(FDialog), findsOneWidget);
    await tap('关闭');
    await tap('继续提审');
    expect(find.text('修复离线同步问题'), findsOneWidget);
    await tap('审核通过后自动上架');
    await tap('确认真实提审');
    expect(q.tasks.job(1).phase, TaskPhase.queued);
    await tap('返回');
    await tester.runAsync(() async {
      await q.tick();
      q.tasks.db.execute("UPDATE release_jobs SET due=0 WHERE id=1");
      await q.tick();
      expect(
        q.tasks.job(1).phase,
        TaskPhase.submitted,
        reason: q.tasks.job(1).message,
      );
    });
    await tester.pumpAndSettle();
    await tap('发布记录');
    expect(find.text('2 个目标 · 华为、荣耀'), findsOneWidget);
    await tap('  #1');
    expect(find.textContaining('提审已受理 1'), findsOneWidget);
    expect(find.text('取消目标'), findsNothing);
    await tester.tap(menus);
    await tester.pumpAndSettle();
    await tap('取消目标');
    expect(q.tasks.job(2).phase, TaskPhase.waiting);
    await tap('确认取消目标');
    expect(q.tasks.job(2).phase, TaskPhase.cancelled);
    expect(q.tasks.job(1).phase, TaskPhase.submitted);
    await tap('返回');
    expect(find.text('发布队列 · 1 批'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
