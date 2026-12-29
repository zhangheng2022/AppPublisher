import 'dart:ui' show AppExitResponse;

import 'package:app_publisher/main.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/ui/features/updates/update_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'data/fixtures/package_fixtures.dart';
import 'data/fixtures/publish_fixture.dart';

void main() {
  testWidgets('切换导航后退出仍检查全部草稿，保存失败返回编辑器，重试后可退出', (t) async {
    final f = PublishFixture()..open();
    addTearDown(f.dispose);
    await t.runAsync(() async {
      await f.add('one.apk', apk());
      await f.add('two.apk', apk(id: 'cn.example.two'));
    });
    final c = ProviderContainer(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    addTearDown(c.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const DesktopSession()),
    );
    await t.pumpAndSettle();
    final router = c.read(routerProvider);
    final ready = c.read(updatesProvider).navigationReady!;
    expect(ready(), isTrue);
    final navigator = router.routerDelegate.navigatorKey.currentState!;
    navigator.push<void>(
      RawDialogRoute<void>(
        barrierDismissible: false,
        pageBuilder: (_, _, _) => const SizedBox(),
      ),
    );
    await t.pumpAndSettle();
    expect(ready(), isFalse);
    navigator.pop();
    await t.pumpAndSettle();
    expect(ready(), isTrue);
    router.push<void>('/guide');
    await t.pumpAndSettle();
    expect(ready(), isFalse);
    router.go('/publish/1');
    await t.pumpAndSettle();
    final one = c.read(publishProvider(1));
    f.store.tasks.db.execute(
      "CREATE TRIGGER failure BEFORE UPDATE ON drafts WHEN NEW.app=1 BEGIN SELECT RAISE(ABORT,'disk full'); END",
    );
    one.edit(() => one.draft.notes = '待恢复');
    await t.pumpAndSettle();
    expect(one.unsaved, isTrue);
    await t.tap(find.text('使用帮助').first);
    await t.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/guide');
    final two = c.read(publishProvider(2));
    two.edit(() => two.draft.notes = '同时编辑', typing: true);
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('app_publisher/window'),
      (call) async {
        calls.add(call.method);
        return null;
      },
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/guide');
    expect(one.draft.notes, '待恢复');
    expect(calls, isEmpty);
    expect(await t.binding.handleRequestAppExit(), AppExitResponse.cancel);
    expect(calls, ['restore']);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(f.repo.read(2).notes, '同时编辑');
    await t.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/publish/1');
    expect(find.text('重试保存'), findsOneWidget);
    expect(f.repo.read(1).notes, isEmpty);
    f.store.tasks.db.execute('DROP TRIGGER failure');
    expect(await t.binding.handleRequestAppExit(), AppExitResponse.exit);
    expect(calls, ['restore']);
    await t.pumpWidget(const SizedBox());
    await f.local.close();
    f.open();
    expect(f.repo.read(1).notes, '待恢复');
  });
}
