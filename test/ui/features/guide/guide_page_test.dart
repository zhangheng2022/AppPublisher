import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show SelectableText;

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

    expect(find.textContaining('已签名的 APK 或 IPA'), findsOneWidget);
    await tester.ensureVisible(find.text('App Store'));
    await tester.pumpAndSettle();
    expect(find.text('模拟发布'), findsNothing);
    for (final format in ['IPA', 'APK', 'AAB', 'APP']) {
      expect(find.text(format), findsOneWidget);
    }

    final guide = find.ancestor(
      of: find.text('App Store'),
      matching: find.byType(FAccordion),
    );
    final height = tester.getSize(guide).height;
    await tester.tap(find.text('App Store'));
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, greaterThan(height));
    expect(find.textContaining('核对 Bundle ID'), findsOneWidget);

    await tester.tap(find.text('App Store'));
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, height);
  });

  testWidgets('Tab 聚焦首项，回车展开和收起指南', (tester) async {
    await openGuide(tester);
    final guide = find.byType(FAccordion).first;
    final height = tester.getSize(guide).height;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, greaterThan(height));
    expect(find.textContaining('创建并选择渠道').hitTestable(), findsOneWidget);
    expect(find.textContaining('授权所选账号查询商店，不会上传或提审'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, height);
  });

  testWidgets('离线查看未知结果的处理步骤，浏览器不可用时保留渠道网址', (tester) async {
    await openGuide(tester);
    Future<void> open(String label) async {
      final item = find.text(label);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await open('提交结果不明，能否重试？');
    expect(find.textContaining('「查询提交结果」，不要重发'), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (_) async => false,
    );
    await open('小米');
    expect(find.text('无法打开浏览器'), findsOneWidget);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      'https://zhangheng2022.github.io/AppPublisher/channels/xiaomi.html',
    );
    await open('关闭');
    expect(find.text('无法打开浏览器'), findsNothing);
  });

  testWidgets('深色小窗口可滚动到最后一项', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.binding.setSurfaceSize(const Size(320, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await openGuide(tester, label: '指南');
    final context = tester.element(find.byType(FScaffold));
    expect(context.theme.colors.brightness, Brightness.dark);
    await tester.ensureVisible(find.text('应用宝'));
    await tester.pumpAndSettle();
    expect(find.text('应用宝').hitTestable(), findsOneWidget);
  });
}
