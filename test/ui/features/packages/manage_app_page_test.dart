import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../data/fixtures/live_fixture.dart';
import '../../../data/fixtures/package_fixtures.dart';

void main() {
  late LiveFixture f;
  late ProviderContainer container;
  setUp(() {
    f = LiveFixture()..open();
    container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
  });
  tearDown(() => f.dispose());
  Future<void> start(WidgetTester t, Size size) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester t,
    String label, {
    bool keyboard = false,
  }) async {
    final button = find.text(label).first;
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    if (keyboard) {
      Focus.of(t.element(button)).requestFocus();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
    } else {
      await t.tap(button);
    }
    await t.pumpAndSettle();
  }

  testWidgets('窄窗同名跨平台提醒，关联后不会创建第二个应用，同平台冲突无法强行创建', (t) async {
    f.packages.saveApp('松林', [(platform: 'iOS', identifier: pkg)]);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await start(t, const Size(340, 460));
    await tap(t, '创建应用');
    await t.enterText(find.byType(EditableText).first, '松林');
    await t.enterText(find.byType(EditableText).at(1), pkg);
    await tap(t, '创建并选择渠道');
    expect(find.text('发现同名应用或相同包标识'), findsOneWidget);
    expect(find.text('仍然单独创建'), findsOneWidget);
    expect(f.repo.library.identities(1), hasLength(1));
    await tap(t, '关联已有应用');
    expect(f.repo.library.apps.keys, [1]);
    expect(f.repo.library.identities(1), hasLength(2));
    await tap(t, '返回');
    await tap(t, '创建应用');
    await t.enterText(find.byType(EditableText).first, '另一个名字');
    await t.enterText(find.byType(EditableText).at(1), pkg);
    await tap(t, '创建并选择渠道');
    expect(find.text('仍然单独创建'), findsNothing);
    expect(find.text('查看应用'), findsOneWidget);
    expect(f.repo.library.apps.keys, [1]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('详情合并同名应用刷新草稿，删除需确认且可取消', (t) async {
    await t.runAsync(() async {
      await f.add('demo.apk', apk());
      final ios = await f.add('demo.ipa', ipa());
      await f.bindOnline(Market.apple, ios);
    });
    await start(t, const Size(800, 640));
    expect(container.read(publishProvider(1)).draft.rows, isEmpty);
    container.read(routerProvider).go('/apps/1');
    await t.pumpAndSettle();
    await tap(t, '合并应用');
    await tap(t, '松林笔记 · #2');
    expect(f.repo.library.apps, hasLength(2));
    await tap(t, '确认合并', keyboard: true);
    expect(f.repo.library.apps.keys, [1]);
    expect(
      container.read(publishProvider(1)).draft.rows.single.market,
      Market.apple,
    );
    expect(find.text('继续草稿'), findsOneWidget);
    await tap(t, '删除应用');
    await tap(t, '取消');
    expect(f.repo.library.apps.keys, [1]);
    await tap(t, '删除应用');
    await tap(t, '确认删除');
    expect(find.text('创建第一个应用'), findsOneWidget);
    expect(f.repo.library.apps, isEmpty);
    expect(f.accounts.state.accounts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });
}
