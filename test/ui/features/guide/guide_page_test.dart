import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../demo_app.dart';

void main() {
  Future<void> openGuide(WidgetTester tester, {String label = '使用帮助'}) async {
    await tester.pumpWidget(demoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('指南列出四类安装包，点击可展开和收起说明', (tester) async {
    await openGuide(tester);

    expect(find.textContaining('只支持导入已签名的 IPA 和 APK'), findsOneWidget);
    expect(find.text('模拟发布'), findsNothing);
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

  testWidgets('Tab 聚焦首项，回车展开和收起指南', (tester) async {
    await openGuide(tester);
    final guide = find.byType(FAccordion);
    final height = tester.getSize(guide).height;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, greaterThan(height));
    expect(find.textContaining('Bundle ID').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, height);
  });

  testWidgets('深色小窗口可滚动到最后一项', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.binding.setSurfaceSize(const Size(320, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await openGuide(tester, label: '指南');
    final context = tester.element(find.byType(FScaffold));
    expect(context.theme.colors.brightness, Brightness.dark);
    await tester.ensureVisible(find.text('华为鸿蒙'));
    await tester.pumpAndSettle();
    expect(find.text('华为鸿蒙').hitTestable(), findsOneWidget);
  });
}
