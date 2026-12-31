import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/ui/features/releases/review_panel.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/review.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../wait_for_verification.dart';

import 'package:forui/forui.dart';

import '../../../data/fixtures/package_fixtures.dart';
import '../../../data/fixtures/review_fixture.dart';

void main() {
  late ReviewFixture f;
  setUp(() async {
    f = ReviewFixture()..open();
    final file = await f.add('pine-universal.apk', apk());
    final ios = await f.add('pine.ipa', ipa(), appId: 1);
    final d = f.repo.read(1)..notes = '修复离线同步问题';
    d.rows.addAll([
      (await f.bind(Market.apple, ios))..action = PublishAction.manual,
      (await f.bind(Market.honor, file))..action = PublishAction.automatic,
      (await f.bind(Market.xiaomi, file))..action = PublishAction.automatic,
      (await f.bind(Market.vivo, file))..action = PublishAction.automatic,
    ]);
    final arm32 = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/app.so': [1],
    });
    final arm64 = await f.add('64.apk', {
      ...apk(code: 26),
      'lib/arm64-v8a/app.so': [2],
    });
    d.rows.last
      ..dual = true
      ..first = arm32.hash
      ..second = arm64.hash;
    f.repo.save(d);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    f.intercept = f.status;
    final db = f.store.tasks.db;
    db.execute('''
UPDATE release_jobs SET phase='submitted';
INSERT INTO remote_steps VALUES(1,'version','version'),(1,'build','build'),(1,'review','review');
INSERT INTO reviews(job,stage,source) VALUES(1,'ready','store'),(2,'rejected','store'),(3,'unknown','local'),(4,'reviewing','store');
''');
  });
  tearDown(() => f.dispose());
  testWidgets('限流期间仅禁用受限目标的刷新和放行，到期自动恢复', (tester) async {
    var now = DateTime(2026, 12, 25);
    final queue = ReleaseQueue(f.store, live: f.live, clock: () => now);
    addTearDown(queue.close);
    f.store.tasks.db.execute('UPDATE reviews SET limited=? WHERE job=1', [
      queue.now + 10000,
    ]);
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
    await tester.tap(find.text('发布记录').first);
    await tester.pumpAndSettle();
    expect(find.text('待手动上架 · 1'), findsOneWidget);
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

  testWidgets('人工核实可取消，校验备注，拒绝覆盖已更新的审核记录', (tester) async {
    final q = f.local.queue;
    final j = q.tasks.job(4);
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    container.read(routerProvider).go('/releases/batch/1');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 380);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    final panel = find.byWidgetPredicate(
      (w) => w is ReviewPanel && w.job.id == j.id,
    );
    final dialog = find.byType(FDialog);
    Future<void> tap(Finder parent, String label) async {
      final target = find.descendant(of: parent, matching: find.text(label));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final more = find.descendant(
      of: panel,
      matching: find.byIcon(FLucideIcons.ellipsis),
    );
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    expect(find.text('操作记录'), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('打开商店后台').hitTestable(), findsOneWidget);
    await tester.tap(find.text('操作记录'));
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    await tap(dialog, '关闭');
    await tap(panel, '人工核实');
    expect(find.textContaining('32 位 · 25 / 64 位 · 26'), findsOneWidget);
    await tap(dialog, '已上架');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(q.review(j.id)!.revision, j.review!.revision);
    await tap(panel, '人工核实');
    await tap(dialog, '已驳回');
    await tester.enterText(find.byType(EditableText), 'https://example.com');
    await tester.pumpAndSettle();
    expect(find.text('备注限 300 字，不能含网址或凭证'), findsOneWidget);
    expect(
      tester.widget<FButton>(find.widgetWithText(FButton, '确认保存')).onPress,
      isNull,
    );
    await tester.enterText(find.byType(EditableText), '请补充说明');
    await tester.pumpAndSettle();
    await tap(dialog, '确认保存');
    expect(q.review(j.id)!.detail, '请补充说明');
    await tap(panel, '更正人工记录');
    await tap(dialog, '已上架');
    q.recordReview(
      j.id,
      revision: q.review(j.id)!.revision,
      identifier: j.identifier,
      version: j.version,
      builds: j.builds,
      stage: ReviewStage.reviewing,
    );
    await tester.pumpAndSettle();
    await tap(dialog, '确认保存');
    expect(find.text('记录已更新，请关闭后重新核对。'), findsOneWidget);
    expect(q.review(j.id)!.stage, ReviewStage.reviewing);
    await tap(dialog, '取消');
    expect(dialog, findsNothing);
    await tap(panel, '更正人工记录');
    await tap(dialog, '已驳回');
    await tap(dialog, '确认保存');
    Future<void> openFinish() async {
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('结束处理'));
      await tester.pumpAndSettle();
      expect(find.textContaining('此条驳回记录将移出待办'), findsOneWidget);
    }

    await openFinish();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(q.review(j.id)!.resolution, isNull);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await openFinish();
    await tap(dialog, '确认结束处理');
    expect(find.text('已驳回 · 已结束处理'), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.text('带回草稿')),
      findsNothing,
    );
    expect(q.historyPage().pending, 1);
    expect(q.review(2)!.resolution, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('旧驳回只保留历史操作，可跳到关联的新批次', (tester) async {
    final q = f.local.queue;
    await tester.runAsync(() async {
      f.intercept = null;
      f.repo.repair(
        2,
        revision: f.repo.read(1).revision,
        reviewRevision: q.review(2)!.revision,
        replace: false,
      );
      await f.repo.confirm(
        await f.repo.check(1),
        acceptSignature: true,
        acceptVersion: true,
      );
      final next = q.batch(2)!.jobs.single;
      q.tasks.save(next..phase = .submitted, q.now);
    });
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    container.read(routerProvider).go('/releases/batch/1');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('带回草稿'), findsNothing);
    expect(find.text('已驳回 · 已重新提交'), findsOneWidget);
    final link = find.text('查看新批次 #2');
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.text('任务详情 · #2'), findsOneWidget);
    expect(find.text('修复自任务 #2'), findsOneWidget);
    q.tasks.db.execute(
      "UPDATE reviews SET stage='listed' WHERE job IN (SELECT id FROM release_jobs WHERE batch=2)",
    );
    q.deleteBatches({2});
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(link, findsNothing);
    expect(find.text('已驳回 · 已重新提交'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('四目标审核待办、二次确认、人工核实与驳回修复', (tester) async {
    final q = f.local.queue;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1080, 920));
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
      if (['立即上架', '确认真实上架', '刷新审核状态'].contains(label)) {
        await tester.runAsync(() async {
          await tester.tap(target);
          for (var i = 0; i < 200 && q.reviewing(1); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        });
      } else {
        await tester.tap(target);
      }
      await tester.pumpAndSettle();
    }

    await tap('发布记录');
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
    expect(find.text('确认真实上架'), findsOneWidget);
    await tap('确认真实上架');
    expect(q.tasks.job(1).review!.stage, ReviewStage.processing);
    await tester.binding.setSurfaceSize(const Size(1080, 920));
    await tester.pumpAndSettle();
    f.state = 'READY_FOR_DISTRIBUTION';
    await tap('刷新审核状态');
    expect(q.tasks.job(1).review!.stage, ReviewStage.listed);
    final requests = f.requests.length;
    await tap('人工核实');
    final dialog = find.byType(FDialog);
    final j = q.tasks.job(3);
    expect(
      find.descendant(of: dialog, matching: find.textContaining(j.identifier)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.textContaining('${j.version}（构建号 ${j.builds}）'),
      ),
      findsOneWidget,
    );
    expect(find.byType(EditableText), findsOneWidget);
    expect(
      tester.widget<FButton>(find.widgetWithText(FButton, '确认保存')).onPress,
      isNull,
    );
    await tap('已上架');
    await tap('确认保存');
    expect(dialog, findsNothing);
    expect(f.requests, hasLength(requests));
    expect(q.tasks.job(3).review!.source, Evidence.manual);
    expect(q.tasks.job(3).review!.stage, ReviewStage.listed);
    await tap('带回草稿');
    f.intercept =
        null; // Resume full shop lookups after the review-only responses.
    expect(find.byType(FDialog), findsOneWidget);
    await tap('取消');
    expect(find.byType(FDialog), findsNothing);
    await tap('带回草稿');
    await tap('确认带回草稿');
    await waitForVerification(tester);
    expect(find.textContaining('修复任务 #2'), findsOneWidget);
    expect(f.repo.read(1).rows.single.origin, 2);
    await tester.pumpWidget(const SizedBox());
  });
}
