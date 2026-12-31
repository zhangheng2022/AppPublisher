import 'package:app_publisher/app/theme.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:app_publisher/ui/features/publish/store_materials.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp, Scaffold;

import '../../../data/fixtures/live_fixture.dart';
import '../../../data/fixtures/package_fixtures.dart';

void main() {
  late LiveFixture fixture;
  late PublishViewModel vm;
  setUp(() async {
    fixture = LiveFixture()..open();
    final file = await fixture.add('sample.apk', apk());
    await fixture.bindOnline(Market.oppo, file);
    vm = PublishViewModel(fixture.repo, 1, () {});
  });
  tearDown(() async {
    vm.dispose();
    await fixture.dispose();
  });

  Future<void> show(
    WidgetTester t,
    DraftTarget row,
    Brightness brightness,
  ) async {
    final theme = desktopTheme(brightness);
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: FLocalizations.localizationsDelegates,
        supportedLocales: FLocalizations.supportedLocales,
        theme: theme.toApproximateMaterialTheme(),
        home: FTheme(
          data: theme,
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ListenableBuilder(
                listenable: vm,
                builder: (_, _) => StoreMaterials(vm, row, key: ObjectKey(row)),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('七个渠道分组默认展开，未读取时不误报缺项，深色窄窗无溢出', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => t.binding.setSurfaceSize(null));
    for (final market in Market.values) {
      final row = DraftTarget(
        linkId: 1,
        market: market,
        identifier: 'com.example.demo',
        accountId: 1,
        accountRevision: 1,
        remoteId: '123',
        action: PublishAction.automatic,
      );
      await show(t, row, Brightness.dark);
      expect(find.textContaining('尚未读取商店资料'), findsOneWidget);
      expect(find.textContaining('待补充'), findsNothing);
      for (final field in market.fieldsForUpdate.entries) {
        if (!isListingImage(field.key)) {
          expect(find.widgetWithText(FTextField, field.value), findsOneWidget);
        }
      }
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('键盘修改原文，刷新保留本次填写，重开草稿后恢复最新原值', (t) async {
    final row = vm.draft.rows.single;
    final store = {'app_name': '示例应用'};
    vm.materials[row] = (
      store: store,
      history: {'app_name': '旧应用', 'summary': '历史简介'},
      translations: {},
    );
    await show(t, row, Brightness.light);
    expect(find.text('示例应用'), findsOneWidget);
    expect(find.text('沿用商店'), findsOneWidget);
    expect(find.text('历史简介'), findsOneWidget);
    expect(find.text('沿用本地历史'), findsOneWidget);
    expect(find.text('必填 · 待补充'), findsNWidgets(12));
    final edit = find.text('修改').first;
    Focus.of(t.element(edit)).requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    final input = find.widgetWithText(FTextField, '应用名称');
    final editor = t.widget<EditableText>(
      find.descendant(of: input, matching: find.byType(EditableText)),
    );
    expect(editor.focusNode.hasFocus, isTrue);
    expect(editor.controller.text, '示例应用');
    expect(row.extras.containsKey('app_name'), isFalse);
    vm.signature = true;
    await t.enterText(input, '本次名称');
    await t.pump(const Duration(milliseconds: 350));
    expect(vm.signature, isFalse);
    expect(fixture.repo.read(1).rows.single.extras['app_name'], '本次名称');
    store['app_name'] = '新原文';
    await show(t, row, Brightness.light);
    expect(editor.controller.text, '本次名称');
    expect(find.textContaining('商店原值  新原文'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    vm.dispose();
    vm = PublishViewModel(fixture.repo, 1, () {});
    final reopened = vm.draft.rows.single;
    vm.materials[reopened] = (store: store, history: {}, translations: {});
    await show(t, reopened, Brightness.dark);
    expect(find.text('本次名称'), findsOneWidget);
    await t.tap(find.text('恢复原值'));
    await t.pumpAndSettle();
    expect(find.text('新原文'), findsOneWidget);
    expect(fixture.repo.read(1).rows.single.extras, {'test_desc': '无需测试账号'});
    await t.tap(find.text('修改'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消修改'));
    await t.pumpAndSettle();
    expect(find.text('新原文'), findsOneWidget);
    expect(vm.unsaved, isFalse);
  });
}
