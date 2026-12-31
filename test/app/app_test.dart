import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/ui/features/guide/guide_page.dart';
import 'package:app_publisher/ui/features/home/home_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../demo_app.dart';

void main() {
  testWidgets('应用使用当前作用域注入的路由', (tester) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const Text('测试路由'))],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [routerProvider.overrideWithValue(router)],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('测试路由'), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);
  });

  testWidgets('切换系统主题保留指南路由和展开的说明', (tester) async {
    final dispatcher = tester.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(demoApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('使用帮助'));
    await tester.pumpAndSettle();
    final page = find.byType(GuidePage);
    final router = GoRouter.of(tester.element(page));
    expect(tester.element(page).theme.colors.brightness, Brightness.light);
    await tester.ensureVisible(find.text('App Store'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('App Store'));
    await tester.pumpAndSettle();
    final instructions = find.textContaining('核对 Bundle ID');
    await tester.ensureVisible(instructions);
    await tester.pumpAndSettle();
    final guide = instructions.hitTestable();
    expect(guide, findsOneWidget);

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    final context = tester.element(page);
    expect(context.theme.colors.brightness, Brightness.dark);
    expect(GoRouter.of(context), same(router));
    expect(GoRouterState.of(context).uri.path, '/guide');
    expect(guide, findsOneWidget);
  });
}
