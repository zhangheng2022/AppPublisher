import 'package:app_publisher/main.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

void main() {
  testWidgets('首页列出四类安装包，点击可展开和收起说明', (tester) async {
    await tester.pumpWidget(const AppPublisher());
    expect(find.text('AppPublisher'), findsOneWidget);
    for (final format in ['IPA', 'APK', 'AAB', 'APP']) {
      expect(find.text(format), findsOneWidget);
    }

    final guide = find.byType(FAccordion);
    final height = tester.getSize(guide).height;
    await tester.tap(find.text('App Store'));
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, greaterThan(height));
    expect(find.textContaining('Bundle ID'), findsOneWidget);

    await tester.tap(find.text('App Store'));
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, height);
  });

  testWidgets('深色小窗口可滚动到最后一项', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.binding.setSurfaceSize(const Size(320, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const AppPublisher());
    final context = tester.element(find.byType(FScaffold));
    expect(context.theme.colors.brightness, Brightness.dark);
    await tester.ensureVisible(find.text('华为鸿蒙'));
    await tester.pumpAndSettle();
    expect(find.text('华为鸿蒙').hitTestable(), findsOneWidget);
  });
}
