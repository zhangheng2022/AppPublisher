import 'package:app_publisher/ui/features/home/home_page.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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

  testWidgets('工作台可切换空列表与示例任务，从空列表进入指南', (tester) async {
    await launch(tester);
    expect(find.text('荣耀上传中断'), findsNothing);
    await tapLabel(tester, '查看示例任务');
    expect(find.text('荣耀上传中断'), findsOneWidget);
    expect(find.text('已暂存，待提审'), findsOneWidget);
    await tapLabel(tester, '收起示例任务');
    expect(find.text('荣耀上传中断'), findsNothing);
    await tapLabel(tester, '查看准备指南');
    expect(find.text('安装包准备指南'), findsOneWidget);
  });

  testWidgets('键盘打开示例包，重复文件仅列一次，查看详情后逐级返回', (tester) async {
    await launch(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('选择安装包'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('weather-1.7.2.apk'), findsOneWidget);
    await tapLabel(tester, 'pine-2.3.0.ipa');
    expect(find.text('构建处理完成'), findsOneWidget);
    expect(find.text('上传中断'), findsOneWidget);
    await tapLabel(tester, '返回列表');
    await tapLabel(tester, '返回工作台');
    expect(find.byType(HomePage), findsOneWidget);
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
    await tapLabel(tester, '查看示例应用');
    expect(find.text('松林笔记'), findsOneWidget);
    await tapLabel(tester, '松林笔记');
    await tapLabel(tester, '返回列表');
    expect(find.text('收起示例应用'), findsOneWidget);
  });

  testWidgets('窄窗任务文字完整，详情返回保留工作台滚动位置', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await launch(tester);
    await tapLabel(tester, '查看示例任务');
    final status = find.text('已暂存，待提审');
    await tester.ensureVisible(status);
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(status);
    expect(status.hitTestable(), findsOneWidget);
    expect(find.text('发布工作台').hitTestable(), findsOneWidget);
    for (final label in [find.textContaining('晴日天气'), status]) {
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
      );
    }
    await tester.tap(status);
    await tester.pumpAndSettle();
    expect(find.text('weather-1.7.2.apk'), findsNWidgets(2));
    await tapLabel(tester, '返回列表');
    expect(tester.getTopLeft(status), top);
    expect(status.hitTestable(), findsOneWidget);
  });

  testWidgets('缩放窗口保留当前页面，紧凑导航的五个入口均可访问', (tester) async {
    await launch(tester);
    expect(find.byType(FSidebar), findsOneWidget);
    await tapLabel(tester, '发布记录');
    expect(find.text('查看示例任务'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(320, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(find.byType(FSidebar), findsNothing);
    expect(find.text('查看示例任务'), findsOneWidget);
    await tapLabel(tester, '账号');
    for (final store in ['Apple', '华为', '荣耀', '小米', 'OPPO', 'vivo', '应用宝']) {
      expect(find.text(store), findsOneWidget);
    }
    await tapLabel(tester, '指南');
    expect(find.text('安装包准备指南'), findsOneWidget);
    await tapLabel(tester, '应用');
    await tapLabel(tester, '查看示例应用');
    expect(find.text('晴日天气'), findsOneWidget);
    await tapLabel(tester, '记录');
    expect(find.text('查看示例任务'), findsOneWidget);
    await tapLabel(tester, '工作台');
    expect(find.byType(HomePage), findsOneWidget);
  });
}
