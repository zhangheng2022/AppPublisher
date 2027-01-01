import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/repositories/accounts/account_repository.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/ui/features/accounts/accounts_view_model.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../data/fixtures/account_fixtures.dart';
import '../../../data/fixtures/live_fixture.dart' show rsaCertificate;

class _KeyViewModel extends AccountsViewModel {
  XFile? file;
  @override
  Future<XFile?> pickKeyFile(Market market) async {
    expect(market, anyOf(Market.xiaomi, Market.apple));
    return file;
  }
}

class _BackupViewModel extends AccountsViewModel {
  _BackupViewModel(this.plan);
  final AccountImport plan;
  @override
  Future<XFile?> selectBackup() async => XFile('test.apbackup');
  @override
  Future<AccountImport> previewBackup(String path, String password) async =>
      plan;
}

void main() {
  late Directory root;
  late PackageStore store;
  late AccountRepository repo;
  late LocalRepositories local;
  late MemoryVault vault;
  setUp(() {
    root = Directory.systemTemp.createTempSync();
    store = PackageStore.open(root);
    addApp(store, 1);
    addApp(store, 2, appId: 1, platform: 'iOS');
    vault = MemoryVault();
    local = LocalRepositories(store, vault);
    repo = local.accounts;
  });
  tearDown(() async {
    await local.close();
    root.deleteSync(recursive: true);
  });
  Future<void> launch(WidgetTester tester, {AccountsViewModel? vm}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (vm != null) accountsProvider.overrideWith(() => vm),
          localRepositories.overrideWith((_) => local),
        ],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('账号详情定位绑定的包标识，多平台同页可管理账号并返回', (t) async {
    await repo.save(
      alias: '松林科技',
      market: Market.huawei,
      fields: credentials(Market.huawei),
    );
    final identity = local.packages.state.library.forApp(1).last.info.identity;
    repo.confirm(
      repo.state.accounts.single,
      (appId: 1, identity: identity),
      (identifier: identity.identifier, remoteId: '123', name: '松林笔记'),
    );
    await launch(t);
    await tap(t, '渠道账号');
    expect(find.text('华为'), findsOneWidget);
    expect(find.text('小米'), findsNothing);
    expect(find.text('1 个绑定'), findsOneWidget);
    expect(find.text('待选择应用并核验'), findsOneWidget);
    final row = find.text('松林科技 · #1');
    final position = t.getTopLeft(row);
    final add = Focus.of(t.element(find.text('添加账号')));
    add.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(t.getTopLeft(row), position);
    expect(find.text('添加账号'), findsOneWidget);
    expect(find.text('小米'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(add.hasFocus, isTrue);
    expect(find.text('小米'), findsNothing);
    await tap(t, '松林科技 · #1');
    expect(find.text('等待核验应用'), findsOneWidget);
    await tap(t, '松林笔记1');
    expect(find.text('华为 · 松林科技 · #1'), findsOneWidget);
    expect(find.textContaining('cn.example.pine2'), findsOneWidget);
    expect(find.text('iOS'), findsOneWidget);
    expect(find.text('Apple'), findsNothing);
    expect(find.text('选择渠道账号'), findsNothing);
    final manage = Focus.of(t.element(find.text('管理渠道账号')));
    for (var i = 0; i < 4 && !manage.hasFocus; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
    }
    expect(manage.hasFocus, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    final trigger = find.byIcon(FLucideIcons.ellipsis);
    expect(find.text('导入备份'), findsNothing);
    final focus = Focus.of(t.element(trigger));
    focus.requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('检查本地凭证').hitTestable(), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('导入备份'), findsNothing);
    expect(focus.hasFocus, isTrue);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('更多账号操作'), findsNothing);
    await tap(t, '返回');
    expect(find.text('暂无可用账号'), findsOneWidget);
    await tap(t, '添加账号');
    expect(find.text('Apple'), findsOneWidget);
    await tap(t, '返回');
    await tap(t, '停用账号');
    expect(repo.state.accounts.single.enabled, isTrue);
    await tap(t, '确认停用');
    expect(find.text('重新启用'), findsOneWidget);
    expect(find.text('允许真实连接'), findsNothing);
    expect(repo.state.links, hasLength(1));
  });

  testWidgets('删除本机账号先预览，返回修改或取消都保留绑定', (t) async {
    await repo.save(
      alias: '示例',
      market: Market.huawei,
      fields: credentials(Market.huawei),
    );
    final identity = local.packages.state.library.forApp(1).last.info.identity;
    repo.confirm(
      repo.state.accounts.single,
      (appId: 1, identity: identity),
      (identifier: identity.identifier, remoteId: '123', name: '示例应用'),
    );
    await launch(t);
    await tap(t, '渠道账号');
    await tap(t, '示例 · #1');
    await tap(t, '删除本机账号');
    await tap(t, '解除绑定');
    await tap(t, '预览变更');
    expect(find.byType(FDialog), findsOneWidget);
    expect(find.textContaining('核对绑定变更 · 1 个绑定'), findsOneWidget);
    await tap(t, '返回修改');
    expect(repo.state.links, hasLength(1));
    expect(repo.state.accounts, hasLength(1));
    await tap(t, '预览变更');
    await tap(t, '确认删除本机账号');
    expect(repo.state.accounts, isEmpty);
    expect(repo.state.links, isEmpty);
    expect(find.text('已移除本机账号'), findsOneWidget);
  });

  testWidgets('账号读取失败只重试账号，不销毁已打开的本地会话', (t) async {
    var opens = 0;
    final db = store.tasks.db;
    db.execute('ALTER TABLE credential_cleanup RENAME TO unavailable');

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith((_) {
            opens++;
            return local;
          }),
        ],
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, '渠道账号');
    expect(find.text('重试'), findsOneWidget);
    db.execute('ALTER TABLE unavailable RENAME TO credential_cleanup');
    await tap(t, '重试');
    expect(find.text('重试'), findsNothing);
    expect(opens, 1);
  });

  testWidgets('备份预览手动选定多个匹配项，确认后才写入', (tester) async {
    final plan = await tester.runAsync(() async {
      final source = PackageStore.open(Directory('${root.path}/source'));
      final r = AccountRepository(source.accounts, MemoryVault());
      final target = addApp(source, 1);
      await r.save(
        alias: '公司',
        market: Market.huawei,
        fields: credentials(Market.huawei),
      );
      r.confirm(r.state.accounts.single, target, (
        identifier: target.identity.identifier,
        remoteId: '123',
        name: '松林笔记',
      ));
      final path = '${root.path}/test.apbackup';
      await r.exportBackup(path, 'synthetic');
      source.close();
      for (final alias in ['公司', '分部']) {
        await repo.save(
          alias: alias,
          market: Market.huawei,
          fields: credentials(Market.huawei),
        );
      }
      return repo.previewBackup(path, 'synthetic');
    });
    await launch(tester, vm: _BackupViewModel(plan!));
    await tap(tester, '渠道账号');
    await tester.tap(find.byIcon(FLucideIcons.ellipsis));
    await tester.pumpAndSettle();
    await tap(tester, '导入备份');
    await tap(tester, '选择备份文件');
    await tester.enterText(find.byType(EditableText), 'synthetic');
    await tap(tester, '解密并预览');
    expect(find.text('导入预览'), findsOneWidget);
    await tap(tester, '分部 · #2');
    expect(repo.state.links, isEmpty);
    await tap(tester, '确认导入');
    expect(find.text('导入完成'), findsOneWidget);
    expect(repo.state.links.single.accountId, 2);
  });

  testWidgets('小米用键盘选择平台公钥，拒绝错误文件，取消更换保留已选公钥', (t) async {
    final vm = _KeyViewModel();
    await launch(t, vm: vm);
    await tap(t, '渠道账号');
    await tap(t, '小米');
    final inputs = find.byType(EditableText);
    expect(inputs, findsNWidgets(3));
    expect(t.widget<EditableText>(inputs.last).obscureText, isTrue);
    await t.enterText(inputs.first, '小米测试');
    await t.enterText(inputs.at(1), 'demo@example.org');
    await t.enterText(inputs.last, 'synthetic');
    await tap(t, '保存账号');
    expect(find.text('请选择小米平台公钥文件'), findsOneWidget);
    expect(Focus.of(t.element(find.text('选择平台公钥文件'))).hasFocus, isTrue);
    vm.file = XFile.fromData(utf8.encode('wrong file'));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.textContaining('无法读取公钥'), findsOneWidget);
    expect(vault.values, isEmpty);
    vm.file = XFile.fromData(base64Decode(rsaCertificate));
    await tap(t, '选择平台公钥文件');
    expect(find.textContaining('无法读取公钥'), findsNothing);
    vm.file = null;
    await tap(t, '已选公钥，点击更换');
    await tap(t, '保存账号');
    expect(repo.state.accounts.single.market, Market.xiaomi);
    expect(vault.values.values.single, contains(rsaCertificate));
  });

  testWidgets('编辑 Apple 时可更换密钥类型，取消更换还原原类型', (t) async {
    await repo.save(
      alias: '测试团队',
      market: Market.apple,
      fields: credentials(Market.apple),
    );
    final vm = _KeyViewModel();
    await launch(t, vm: vm);
    await tap(t, '渠道账号');
    await tap(t, '测试团队 · #1');
    await tap(t, '编辑账号');
    await tap(t, '更换凭证');
    expect(find.textContaining('用户和访问'), findsOneWidget);
    await tap(t, '个人密钥');
    expect(find.text('Issuer ID'), findsNothing);
    await tap(t, '保留原凭证');
    await tap(t, '更换凭证');
    expect(find.text('Issuer ID'), findsOneWidget);
    await tap(t, '个人密钥');
    await t.enterText(find.byType(EditableText).last, 'SYNTHETIC123');
    vm.file = XFile.fromData(utf8.encode(credentials(Market.apple)['私钥 .p8']!));
    await tap(t, '选择 .p8 私钥');
    await tap(t, '保存账号');
    expect(repo.state.accounts.single.personal, isTrue);
    expect(repo.state.accounts.single.id, 1);
  });

  testWidgets('深色窄窗、键盘、密钥遮蔽和本地账号编辑', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await launch(tester);
    await tap(tester, '渠道账号');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('导入备份'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('Apple'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('模拟账号'), findsNothing);
    expect(find.text('Issuer ID'), findsOneWidget);
    expect(find.text('选择 .p8 私钥'), findsOneWidget);
    await tap(tester, '个人密钥');
    expect(find.text('Issuer ID'), findsNothing);
    await tap(tester, '返回');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 240);
    await tester.pumpAndSettle();
    await tap(tester, '华为');
    await tap(tester, '保存账号');
    expect(find.text('请输入账号名称'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .focusNode
          .hasFocus,
      isTrue,
    );
    expect(repo.state.accounts, isEmpty);
    expect(
      tester
          .widgetList<EditableText>(find.byType(EditableText))
          .last
          .obscureText,
      isTrue,
    );
    for (final (i, value) in ['公司甲', 'synthetic-id', 'secret-test'].indexed) {
      await tester.enterText(find.byType(EditableText).at(i), value);
      await tester.pumpAndSettle();
    }
    await tap(tester, '保存账号');
    expect(find.text('账号已保存'), findsOneWidget);
    expect(repo.state.accounts.single.market, Market.huawei);
    expect(vault.values.length, 1);
    await tap(tester, '添加账号');
    await tester.ensureVisible(find.text('应用宝'));
    await tester.pumpAndSettle();
    expect(find.text('应用宝').hitTestable(), findsOneWidget);
    await tester.tap(find.text('应用宝'));
    await tester.pumpAndSettle();
    await tap(tester, '返回');
    expect(find.text('应用宝'), findsNothing);
    await tap(tester, '公司甲 · #1');
    await tap(tester, '编辑账号');
    expect(find.byType(FTextField), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '公司乙');
    await tester.pumpAndSettle();
    await tap(tester, '保存账号');
    expect(repo.state.accounts.single.alias, '公司乙');
    await tap(tester, '返回');
    final menu = find.byIcon(FLucideIcons.ellipsis);
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    expect(menu.hitTestable(), findsOneWidget);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tap(tester, '导出备份');
    expect(
      tester
          .widgetList<EditableText>(find.byType(EditableText))
          .every((f) => f.obscureText),
      isTrue,
    );
    await tester.enterText(find.byType(EditableText).first, 'synthetic');
    await tester.pumpAndSettle();
    await tap(tester, '选择保存位置');
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    expect(vault.values.length, 1);
  });
}
