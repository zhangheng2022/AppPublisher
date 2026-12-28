import 'package:app_publisher/data/repositories/release_queue.dart';
import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/release_tasks.dart';
import 'package:app_publisher/ui/local_repositories.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/review.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../data/fixtures.dart';
import '../../../data/publish_fixture.dart';

void main() {
  late PublishFixture f;
  setUp(() async {
    f = PublishFixture()..open();
    final file = await f.add('pine-universal.apk', apk());
    final d = f.repo.read(1)..notes = '修复离线同步问题';
    d.rows.addAll([
      (await f.bind(Market.huawei, file))..action = PublishAction.manual,
      (await f.bind(Market.honor, file))..action = PublishAction.automatic,
      (await f.bind(Market.xiaomi, file))..action = PublishAction.automatic,
      (await f.bind(Market.vivo, file))..action = PublishAction.automatic,
    ]);
    f.repo.save(d);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptPartial: true,
      acceptVersion: true,
    );
    for (var i = 0; i < 54; i++) {
      f.store.tasks.db.execute(
        "UPDATE release_jobs SET due=0 WHERE phase='waiting'",
      );
      await f.packages.queue.tick();
    }
    for (final id in [1, 2, 4]) {
      final q = f.packages.queue;
      expect(
        q.tasks.job(id).phase,
        TaskPhase.submitted,
        reason: q.tasks.job(id).message,
      );
      await q.refreshReview(id);
      if (id != 4) {
        await q.refreshReview(id);
      }
    }
  });
  tearDown(() => f.dispose());
  testWidgets('限流期间仅禁用受限目标的刷新和放行，到期自动恢复', (tester) async {
    var now = DateTime(2026, 12, 25);
    final queue = ReleaseQueue(f.store, clock: () => now);
    addTearDown(queue.close);
    f.store.tasks.db.execute('UPDATE reviews SET limited=? WHERE job=1', [
      queue.now + 10000,
    ]);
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
    expect(find.textContaining('模拟待办 1 批'), findsOneWidget);
    final batch = find.textContaining('  #1').first;
    await tester.ensureVisible(batch);
    await tester.pumpAndSettle();
    await tester.tap(batch);
    await tester.pumpAndSettle();
    final buttons = find.widgetWithText(FButton, '刷新审核状态');
    final release = find.widgetWithText(FButton, '立即上架');
    expect(tester.widget<FButton>(buttons.first).onPress, isNull);
    expect(tester.widget<FButton>(buttons.last).onPress, isNotNull);
    expect(tester.widget<FButton>(release).onPress, isNull);
    now = now.add(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(tester.widget<FButton>(buttons.first).onPress, isNotNull);
    expect(tester.widget<FButton>(release).onPress, isNotNull);
    expect(find.textContaining('商店限流至'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('四目标审核待办、二次确认、人工核实与驳回修复', (tester) async {
    final q = f.packages.queue;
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

    expect(find.text('待手动上架 · 1'), findsOneWidget);
    expect(find.text('已驳回 · 1'), findsOneWidget);
    await tap('  #1');
    await tap('立即上架');
    expect(q.tasks.job(1).review!.intent, isNull);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.binding.setSurfaceSize(const Size(320, 380));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tap('确认模拟上架');
    expect(q.tasks.job(1).review!.stage, ReviewStage.processing);
    await tester.binding.setSurfaceSize(const Size(1080, 920));
    await tester.pumpAndSettle();
    await tap('刷新审核状态');
    expect(q.tasks.job(1).review!.stage, ReviewStage.listed);
    expect(find.textContaining('未上架'), findsNothing);
    await tap('人工核实');
    final fields = find.byType(EditableText);
    final j = q.tasks.job(3);
    await tester.enterText(fields.at(0), j.identifier);
    await tester.enterText(fields.at(1), j.version);
    await tester.enterText(fields.at(2), j.builds);
    await tap('已上架');
    await tap('保存核实结果');
    expect(q.tasks.job(3).review!.source, Evidence.manual);
    expect(q.tasks.job(3).review!.stage, ReviewStage.listed);
    await tap('带回草稿');
    await tap('确认带回草稿');
    expect(find.textContaining('修复任务 #2'), findsOneWidget);
    expect(f.repo.read(1).rows.single.origin, 2);
    await tester.pumpWidget(const SizedBox());
  });
}
