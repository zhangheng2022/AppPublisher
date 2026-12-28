import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/release_tasks.dart';
import 'package:app_publisher/ui/local_repositories.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:app_publisher/data/repositories/release_queue.dart';

import '../../../data/fixtures.dart';
import '../../../data/publish_fixture.dart';

void main() {
  late PublishFixture f;
  setUp(() async {
    f = PublishFixture()..open();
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
      acceptPartial: true,
      acceptVersion: true,
    );
    for (var i = 0; i < 14; i++) {
      await f.packages.queue.tick();
    }
  });
  tearDown(() => f.dispose());
  testWidgets('限流阻止提前重试，其他目标仍可操作', (tester) async {
    var now = DateTime(2026, 12, 25);
    final queue = ReleaseQueue(f.store, clock: () => now);
    addTearDown(queue.close);
    f.store.tasks.db.execute("UPDATE release_jobs SET due=? WHERE id=2", [
      queue.now + 10000,
    ]);
    expect(queue.retryLimited(queue.tasks.job(2)), isFalse);
    f.store.tasks.db.execute(
      "UPDATE simulated_calls SET result='limited' WHERE job=2",
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith(
            (_) => (packages: f.packages, accounts: f.accounts),
          ),
          queueProvider.overrideWithValue(queue),
        ],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    final batch = find.textContaining('  #1').first;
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
    now = now.add(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(tester.widget<FButton>(retry).onPress, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('工作台和发布记录共享部分成功的批次，单独提审与取消', (tester) async {
    final q = f.packages.queue;
    expect(q.tasks.job(1).phase, TaskPhase.staged);
    expect(q.tasks.job(2).phase, TaskPhase.waiting);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1080, 920));
    final container = ProviderContainer(
      overrides: [
        localRepositories.overrideWith(
          (_) => (packages: f.packages, accounts: f.accounts),
        ),
      ],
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

    await tap('  #1');
    expect(find.textContaining('等待重试 1'), findsOneWidget);
    await tap('继续提审');
    expect(find.text('修复离线同步问题'), findsOneWidget);
    await tap('确认模拟提审');
    expect(q.tasks.job(1).phase, TaskPhase.queued);
    await tap('返回');
    await tester.runAsync(() async {
      await q.tick();
      await q.tick();
    });
    await tester.pumpAndSettle();
    await tap('发布记录');
    await tap('  #1');
    expect(find.textContaining('提审已受理 1'), findsOneWidget);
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
