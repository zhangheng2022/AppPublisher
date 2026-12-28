import 'package:app_publisher/ui/features/home/home_page.dart';
import 'package:app_publisher/ui/features/releases/releases_page.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../demo_app.dart';

void main() {
  Future<void> launch(WidgetTester tester) async {
    await tester.pumpWidget(demoApp());
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.text('选择安装包'), findsOneWidget);
  }

  Future<void> tapLabel(WidgetTester tester, String label) async {
    final target = find.text(label).first;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('空工作台只显示真实入口和指南', (tester) async {
    await launch(tester);
    expect(find.textContaining('示例'), findsNothing);
    expect(find.textContaining('模拟'), findsNothing);
    await tapLabel(tester, '查看准备指南');
    expect(find.text('安装包准备指南'), findsOneWidget);
  });

  testWidgets('Tab 可从内容进入侧栏，回车选择应用列表，返回时仍在来源页面', (tester) async {
    await launch(tester);
    final nav = find.text('应用列表');
    for (var i = 0; i < 12 && !Focus.of(tester.element(nav)).hasFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(Focus.of(tester.element(nav)).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('松林笔记'), findsNothing);
    expect(find.textContaining('示例'), findsNothing);
  });

  testWidgets('缩放窗口保留当前页面，紧凑导航的五个入口均可访问', (tester) async {
    await launch(tester);
    expect(find.byType(FSidebar), findsOneWidget);
    await tapLabel(tester, '发布记录');
    expect(find.byType(ReleasesPage), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(320, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(find.byType(FSidebar), findsNothing);
    expect(find.byType(ReleasesPage), findsOneWidget);
    await tapLabel(tester, '账号');
    for (final store in ['Apple', '华为', '荣耀', '小米', 'OPPO', 'vivo', '应用宝']) {
      expect(find.text(store), findsOneWidget);
    }
    await tapLabel(tester, '指南');
    expect(find.text('安装包准备指南'), findsOneWidget);
    await tapLabel(tester, '应用');
    expect(find.textContaining('示例'), findsNothing);
    await tapLabel(tester, '记录');
    expect(find.byType(ReleasesPage), findsOneWidget);
    await tapLabel(tester, '工作台');
    expect(find.byType(HomePage), findsOneWidget);
  });
}
