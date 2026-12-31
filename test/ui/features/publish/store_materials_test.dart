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
        builder: (_, child) => FTheme(data: theme, child: child!),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ListenableBuilder(
              listenable: vm,
              builder: (_, _) => StoreMaterials(vm, row, key: ObjectKey(row)),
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
          expect(find.text(field.value), findsOneWidget);
        }
      }
      expect(find.byType(FTextField), findsNothing);
      expect(find.text('填写'), findsWidgets);
      expect(t.takeException(), isNull);
    }
  });

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).first;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('空字段弹窗仅在保存后写入，原样保存不重置确认', (t) async {
    final row = vm.draft.rows.single;
    await show(t, row, Brightness.light);
    await tap(t, '填写');
    expect(find.text('填写应用名称'), findsOneWidget);
    expect(find.text('恢复原值'), findsNothing);
    final input = find.byType(FTextField);
    await t.enterText(input, '  新名称  ');
    await t.pump(const Duration(milliseconds: 350));
    expect(row.extras['app_name'], isNull);
    await tap(t, '保存');
    expect(fixture.repo.read(1).rows.single.extras['app_name'], '新名称');
    vm.signature = true;
    final revision = vm.draft.revision;
    await tap(t, '修改');
    await t.enterText(input, ' 新名称 ');
    await tap(t, '保存');
    expect(vm.signature, isTrue);
    expect(vm.draft.revision, revision);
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
    final input = find.byType(EditableText);
    final editor = t.widget<EditableText>(input);
    expect(editor.focusNode.hasFocus, isTrue);
    expect(editor.controller.text, '示例应用');
    vm.signature = true;
    await t.enterText(input, '本次名称');
    await t.pump(const Duration(milliseconds: 350));
    expect(vm.signature, isTrue);
    expect(fixture.repo.read(1).rows.single.extras['app_name'], isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(FTextField), findsNothing);
    expect(Focus.of(t.element(edit)).hasFocus, isTrue);
    expect(vm.signature, isTrue);
    await tap(t, '修改');
    await t.enterText(input, '本次名称');
    await tap(t, '保存');
    expect(vm.signature, isFalse);
    expect(fixture.repo.read(1).rows.single.extras['app_name'], '本次名称');
    store['app_name'] = '新原文';
    await show(t, row, Brightness.light);
    expect(find.text('本次名称'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    vm.dispose();
    vm = PublishViewModel(fixture.repo, 1, () {});
    final reopened = vm.draft.rows.single;
    vm.materials[reopened] = (store: store, history: {}, translations: {});
    await show(t, reopened, Brightness.dark);
    await tap(t, '修改');
    expect(t.widget<EditableText>(input).controller.text, '本次名称');
    await tap(t, '查看商店原值');
    expect(find.text('新原文'), findsOneWidget);
    await tap(t, '恢复原值');
    expect(t.widget<EditableText>(input).controller.text, '新原文');
    await tap(t, '取消');
    expect(find.text('本次名称'), findsOneWidget);
    await tap(t, '修改');
    await tap(t, '恢复原值');
    await tap(t, '保存');
    expect(find.text('新原文'), findsOneWidget);
    expect(fixture.repo.read(1).rows.single.extras, {'test_desc': '无需测试账号'});
    expect(vm.unsaved, isFalse);
  });

  testWidgets('弹窗保存失败保留手填内容，可重试写入草稿', (t) async {
    final row = vm.draft.rows.single;
    final db = fixture.store.tasks.db;
    db.execute(
      "CREATE TRIGGER fail BEFORE DELETE ON draft_targets BEGIN SELECT RAISE(ABORT,'full'); END",
    );
    await show(t, row, Brightness.light);
    await tap(t, '填写');
    await t.enterText(find.byType(FTextField), '待重试名称');
    await tap(t, '保存');
    expect(vm.unsaved, isTrue);
    expect(vm.error, isNotNull);
    expect(find.text('待重试名称'), findsOneWidget);
    expect(fixture.repo.read(1).rows.single.extras['app_name'], isNull);
    db.execute('DROP TRIGGER fail');
    vm.save();
    expect(vm.unsaved, isFalse);
    expect(fixture.repo.read(1).rows.single.extras['app_name'], '待重试名称');
  });

  testWidgets('深色窄窗只显示两行摘要，展开长原文后仍可取消', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 440));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final row = vm.draft.rows.single;
    final long = '软件介绍示例。\n' * 35;
    vm.materials[row] = (
      store: {'detail_desc': long},
      history: {},
      translations: {},
    );
    await show(t, row, Brightness.dark);
    final summary = t.widget<Text>(find.textContaining('软件介绍示例'));
    expect(summary.maxLines, 2);
    expect(summary.overflow, TextOverflow.ellipsis);
    await tap(t, '修改');
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      long,
    );
    await tap(t, '查看商店原值');
    expect(find.text('保存').hitTestable(), findsOneWidget);
    await tap(t, '取消');
    expect(vm.unsaved, isFalse);
    expect(t.takeException(), isNull);
  });
}
