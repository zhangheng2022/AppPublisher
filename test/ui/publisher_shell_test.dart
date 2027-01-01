import 'dart:async';
import 'dart:io';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/services/updates/update_service.dart';
import 'package:app_publisher/ui/features/updates/update_controller.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/main.dart';
import 'package:app_publisher/ui/publisher_shell.dart';
import 'package:app_publisher/ui/shared/feedback.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/testing.dart';

import '../data/fixtures/package_fixtures.dart';
import '../data/fixtures/live_fixture.dart';
import 'features/wait_for_verification.dart';

void main() {
  late LiveFixture f;
  late String hash;

  setUp(() async {
    f = LiveFixture()..open();
    final file = await f.add('pine.apk', apk());
    hash = file.hash;
    final draft = f.repo.read(1);
    draft.rows.add(await f.bind(Market.huawei, file));
    f.repo.save(draft);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
  });
  tearDown(() => f.dispose());

  testWidgets('本地库读取中不误报缺失，打开失败可从发布记录重试', (tester) async {
    final pending = Completer<LocalRepositories>();
    var attempts = 0;
    final container = ProviderContainer.test(
      overrides: [
        localRepositories.overrideWith((_) async {
          if (++attempts == 1) return pending.future;
          return f.local;
        }),
      ],
    );
    final router = container.read(routerProvider)..go('/apps/1/cache');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FCircularProgress), findsOneWidget);
    expect(find.text('未找到应用'), findsNothing);
    pending.completeError(const FileSystemException());
    await tester.pumpAndSettle();
    expect(find.byType(FCircularProgress), findsNothing);
    router.go('/releases');
    await tester.pumpAndSettle();
    await tester.tap(find.text('无法打开本地数据，点击重试'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('发布队列 · 1 批'), findsOneWidget);
    expect(find.text('无法打开本地数据，点击重试'), findsNothing);
  });

  testWidgets('隐藏窗口时已确认的任务继续执行，恢复后不重复上传', (tester) async {
    final queue = f.local.queue;
    queue.pause(1, true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const DesktopSession(),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.runAsync(() async {
      queue.pause(1, false);
      final done = queue.updates.firstWhere(
        (_) => queue.tasks.job(1).phase == TaskPhase.staged,
      );
      await queue.tick();
      await done.timeout(const Duration(seconds: 5));
    });
    expect(f.calls('file'), hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(f.calls('file'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    queue.close();
  });

  testWidgets('应用首页同时展示待办和草稿，队列刷新保留键盘焦点', (tester) async {
    final link = f.accounts.state.links.single;
    final draft = f.repo.read(1);
    draft.rows.add(
      sampleTarget(link, f.accounts.state.accounts.single, f.repo.library),
    );
    f.repo.save(draft);
    f.requests.clear();
    await tester.binding.setSurfaceSize(const Size(1264, 681));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    final resume = find.text('继续草稿');
    expect(find.text('查看进度').hitTestable(), findsOneWidget);
    expect(find.text('创建应用').hitTestable(), findsOneWidget);
    Focus.of(tester.element(resume)).requestFocus();
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(resume)).hasFocus, isTrue);
    f.local.queue.pause(1, true);
    await tester.pumpAndSettle();
    final notice = find.textContaining('批次 #1 · 批次暂停中');
    expect(notice, findsOneWidget);
    f.local.queue.pause(1, true);
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    final todo = find.text('查看待办');
    expect(tester.getTopLeft(todo).dx, lessThan(tester.getTopLeft(resume).dx));
    expect(Focus.of(tester.element(resume)).hasFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(todo)).hasFocus, isTrue);
    expect(f.requests, isEmpty);
    expect(f.repo.read(1).rows.single.first, hash);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('批次通知随窗口缩窄移到导航下方，账号仍可点击', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    f.local.queue.pause(1, true);
    await tester.pumpAndSettle();
    final notice = find.textContaining('批次 #1 · 批次暂停中');
    expect(notice, findsOneWidget);
    final toast = find.byType(FToast);
    expect(
      tester.getCenter(toast).dx,
      tester.getCenter(find.byType(FScaffold)).dx,
    );

    await tester.binding.setSurfaceSize(const Size(320, 600));
    await tester.pumpAndSettle();
    final header = tester.widget<FScaffold>(find.byType(FScaffold)).header!;
    expect(
      tester.getTopLeft(toast).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byWidget(header)).dy),
    );
    await tester.tap(find.text('账号'));
    await tester.pumpAndSettle();
    final router = container.read(routerProvider);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/accounts');
    expect(notice, findsOneWidget);
    final top = tester.getTopLeft(find.byType(PublisherPage));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(toast, findsNothing);
    expect(tester.getTopLeft(find.byType(PublisherPage)), top);
  });

  testWidgets('窄窗通知出现、连续到达和消失时队列设置保持原位可点', (tester) async {
    await tester.binding.setSurfaceSize(const Size(470, 713));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('记录'));
    await tester.pumpAndSettle();
    final settings = find.text('队列设置');
    final rect = tester.getRect(settings);
    for (final message in ['队列设置已保存', '批次 #1 · 批次暂停中']) {
      showNotice(tester.element(settings), message);
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(tester.getRect(settings.hitTestable()), rect);
    }
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    expect(find.text('保存设置'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(FToast), findsNothing);
    expect(tester.getRect(settings.hitTestable()), rect);
  });

  for (final narrow in [true, false]) {
    testWidgets('${narrow ? "深色窄窗" : "浅色宽窗"}下导航和各页标题可见', (tester) async {
      final dispatcher = tester.platformDispatcher;
      dispatcher.platformBrightnessTestValue = narrow
          ? Brightness.dark
          : Brightness.light;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      await tester.binding.setSurfaceSize(
        narrow ? const Size(320, 380) : const Size(1200, 720),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer.test(
        overrides: [localRepositories.overrideWith((_) => f.local)],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const AppPublisher(),
        ),
      );
      await tester.pumpAndSettle();
      final logo = find.image(const AssetImage('assets/logo.png'));
      expect(logo, narrow ? findsNothing : findsOneWidget);
      if (!narrow) {
        expect(tester.getSize(logo), const Size.square(32));
      }
      final router = container.read(routerProvider);
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final api = UpdateService(
        dir,
        '0.1.0-beta.1+1',
        MockClient((_) async => throw const HandshakeException()),
      );
      api.save(false, null);
      container.read(updatesProvider).start(api);
      for (final path in [
        '/',
        '/apps',
        '/apps/new',
        '/apps/1/edit',
        '/apps/1',
        '/apps/package/$hash',
        '/apps/1/cache',
        '/apps/1/channels',
        '/accounts',
        '/accounts/new/apple',
        '/accounts/import',
        '/accounts/export',
        '/accounts/1',
        '/accounts/1/edit',
        '/accounts/1/remove',
        '/guide',
        '/updates',
        '/releases',
        '/releases/batch/1',
        '/publish/1',
      ]) {
        router.go(path);
        if (path == '/publish/1') await waitForVerification(tester);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        expect(
          canInstallUpdate(router),
          const {
            '/',
            '/apps',
            '/updates',
            '/guide',
            '/releases',
            '/accounts',
          }.contains(path),
          reason: path,
        );
        final page = find.byType(PublisherPage);
        final title = tester.widget<PublisherPage>(page).title;
        expect(
          find
              .descendant(of: page, matching: find.text(title))
              .first
              .hitTestable(),
          findsOneWidget,
          reason: path,
        );
        final nav = [
          for (final d in Destination.values)
            tester.getCenter(
              find.text(narrow ? d.shortLabel : d.label).first.hitTestable(),
            ),
        ];
        if (narrow) {
          expect(nav.map((p) => p.dy).toSet(), hasLength(1), reason: path);
        }
        if (path == '/apps/1') {
          final file = find.text('pine.apk');
          final signature = find.text('检测到签名，尚未验证');
          final queue = find.text('发布队列 · 1 批');
          expect(find.text('发布新版本').hitTestable(), findsOneWidget);
          expect(
            tester.getTopLeft(file).dy,
            lessThan(tester.getTopLeft(queue).dy),
          );
          if (narrow) {
            expect(
              find.textContaining('#1  执行中').hitTestable(),
              findsOneWidget,
            );
            expect(
              tester.getTopLeft(signature).dy,
              greaterThan(tester.getBottomLeft(file).dy),
            );
          } else {
            expect(
              tester.getTopLeft(signature).dx,
              greaterThan(tester.getTopRight(file).dx),
            );
            Focus.of(tester.element(find.text('渠道配置'))).requestFocus();
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            expect(
              Focus.of(tester.element(find.text('发布新版本'))).hasFocus,
              isTrue,
            );
          }
        }
        if (path == '/apps/package/$hash') {
          expect(find.text('所属应用'), findsOneWidget);
        }
        if (path == '/releases/batch/1') expect(title, contains('#1'));
        if (path == '/updates') {
          expect(find.text('检查更新'), findsOneWidget);
          await tester.tap(find.text('检查更新'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
          expect(find.text('重新检查'), findsOneWidget);
          expect(find.byType(FAlert), findsOneWidget);
          final releases = find.text('打开 GitHub 发布页');
          await tester.ensureVisible(releases);
          await tester.pumpAndSettle();
          expect(releases.hitTestable(), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          expect(FocusManager.instance.primaryFocus, isNotNull);
          final label = find.text('自动更新');
          await tester.ensureVisible(label);
          await tester.pumpAndSettle();
          expect(label.hitTestable(), findsOneWidget);
        }
      }
    });
  }
}
