import 'dart:convert';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/review.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/data/services/stores/store_client.dart'
    show StoreFailure;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../wait_for_verification.dart';
import '../../../data/fixtures/account_fixtures.dart';
import '../../../data/fixtures/package_fixtures.dart';
import '../../../data/fixtures/live_fixture.dart';

void main() {
  for (final apple in [false, true]) {
    testWidgets('去修复聚焦错误摘要且不误跳选包 apple=$apple', (t) async {
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.binding.setSurfaceSize(const Size(720, 640));
      final f = LiveFixture()..open();
      addTearDown(f.dispose);
      await t.runAsync(() async {
        final file = apple
            ? await f.add('demo.ipa', ipa())
            : await f.add('demo.apk', apk());
        await f.bindOnline(apple ? Market.apple : Market.oppo, file);
      });
      final c = ProviderContainer.test(
        overrides: [localRepositories.overrideWith((_) => f.local)],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const AppPublisher()),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label).first;
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap('继续草稿');
      await waitForVerification(t);
      await tap('下一步：准备发布');
      final vm = c.read(publishProvider(1));
      if (!apple) {
        vm.edit(() => vm.draft.rows.single.extras.remove('test_desc'));
      } else {
        f.intercept = (_) async =>
            throw const StoreFailure('Apple 请求签名失败，请检查私钥');
      }
      await t.runAsync(vm.check);
      final target = vm.report!.results.single;
      await t.pumpAndSettle();
      final issue = target.errors.first;
      expect(issue, contains(apple ? '签名失败' : '测试说明'));
      await tap('去修复');
      expect(t.takeException(), isNull);
      expect(find.text('下一步：准备发布'), findsNothing);
      expect(Focus.of(t.element(find.text(issue).first)).hasFocus, isTrue);
      await t.pumpWidget(const SizedBox());
    });
  }
  group('真实发布', onlineTests);
  group('草稿与批量配置', draftTests);
}

void draftTests() {
  late LiveFixture f;
  setUp(() async {
    f = LiveFixture()..open();
    final p = await f.add('pine-universal.apk', apk());
    await f.bind(Market.huawei, p);
    await f.bind(Market.xiaomi, p);
    await f.accounts.save(
      alias: '独立本地账号',
      market: Market.honor,

      fields: credentials(Market.honor),
    );
  });
  tearDown(() => f.dispose());

  test('调整范围后新增渠道继承共用包和统一方式，不自动授权其他账号', () async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    final links = f.accounts.state.links;
    vm.useVerified([links.first]);
    final file = f.repo.library.packages.single;
    vm.assign([file.hash]);
    vm.setAction(PublishAction.automatic);
    vm.useVerified(links);
    final rows = f.repo.read(1).rows;
    expect(rows.map((r) => r.first), [file.hash, file.hash]);
    expect(rows.map((r) => r.action), everyElement(PublishAction.automatic));
    final offline = f.accounts.state.accounts.singleWhere((a) => !a.online);
    final key = (identity: file.info.identity, market: offline.market);
    f.requests.clear();
    final result = await f.accounts.verify(1, {key: offline}, authorize: false);
    expect(result.errors.keys, [key]);
    expect(f.accounts.state.find(offline.id)!.online, isFalse);
    expect(f.requests, isEmpty);
  });

  test('两个应用独立自动保存，写入失败保留输入，离开后丢弃迟到的预检结果', () async {
    await f.add('other.apk', apk(id: 'cn.example.other'));
    final one = PublishViewModel(f.repo, 1, () {});
    final two = PublishViewModel(f.repo, 2, () {});
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await one.prepare();
    await two.prepare();
    one.edit(() => one.draft.notes = '第一款应用', typing: true);
    one.leave();
    two.edit(() => two.draft.notes = '第二款应用');
    await Future<void>.delayed(Duration.zero);
    expect(f.repo.read(1).notes, '第一款应用');
    expect(f.repo.read(2).notes, '第二款应用');
    final sql = sqlite3.open('${f.root.path}/library.sqlite');
    sql.execute(
      "CREATE TRIGGER failure BEFORE UPDATE ON drafts BEGIN SELECT RAISE(ABORT,'disk full'); END",
    );
    one.edit(() => one.draft.notes = '待恢复的输入');
    expect(one.unsaved, isTrue);
    expect(one.error, isNotNull);
    expect(f.repo.read(1).notes, '第一款应用');
    sql.execute('DROP TRIGGER failure');
    sql.close();
    one.save();
    expect(f.repo.read(1).notes, '待恢复的输入');
    final link = one.accounts.links.first;
    one.useVerified([link]);
    one.assign([one.library.forApp(1).first.hash]);
    final checking = one.check();
    one.leave();
    await checking;
    expect(one.report, isNull);
    await f.local.close();
    f.open();
    expect(f.repo.read(1).notes, '待恢复的输入');
    expect(f.repo.read(2).notes, '第二款应用');
  });

  test('移除、清空和更换范围释放旧渠道资料，未保存草稿仍在首页集合中', () async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    final links = f.accounts.state.links;
    vm.useVerified(links);
    final row = vm.draft.rows.first;
    await vm.loadMaterials(row);
    expect(vm.materials, contains(row));
    vm.remove(row);
    expect(vm.materials, isNot(contains(row)));
    await vm.loadMaterials(vm.draft.rows.single);
    vm.useVerified([links.first]);
    expect(vm.materials, isEmpty);
    await vm.loadMaterials(vm.draft.rows.single);
    vm.clear();
    expect(vm.materials, isEmpty);
    expect(f.repo.draftIds, isEmpty);
    vm.editNotes('待保存');
    expect(f.repo.draftIds, {1});
    vm.save();
    expect(f.repo.draftIds, isEmpty);
  });
  testWidgets('恢复共用设置并连续输入资料和说明，只在延迟结束后保存', (tester) async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    vm.useVerified(f.accounts.state.links);
    final row = vm.draft.rows.first;
    final hash = f.repo.library.packages.single.hash;
    vm.assign([hash]);
    vm.setAction(PublishAction.automatic);
    vm.setTargetAction(row, PublishAction.upload);
    vm.setPackageMode(row, false);
    expect(row.packageOverride, isTrue);
    vm.followPackage(row);
    vm.setTargetAction(row, null);
    expect(row.packageOverride || row.actionOverride, isFalse);
    expect(row.first, hash);
    expect(row.action, PublishAction.automatic);
    vm.acknowledge(signatureRisk: true, versionRisk: true);
    vm.setMaterial(row, 'intro', '  新资料 ', original: '原文', typing: true);
    vm.editNotes('新说明');
    expect(vm.signature || vm.versions, isFalse);
    await tester.pump(const Duration(milliseconds: 299));
    expect(vm.unsaved, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    final saved = f.repo.read(1);
    expect(saved.notes, '新说明');
    expect(saved.rows.first.extras['intro'], '新资料');
    vm.setMaterial(row, 'intro', ' 原文 ', original: '原文');
    expect(f.repo.read(1).rows.first.extras, isNot(contains('intro')));
  });

  test('只改通用说明不写目标，混合输入与失败重试保留全部资料', () async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    vm.useVerified([f.accounts.state.links.first]);
    final row = vm.draft.rows.single;
    final image = samplePng(128, 128);
    vm.edit(() => row.extras['icon'] = image);
    final rev = vm.draft.revision;
    final db = f.store.tasks.db;
    final writes = <String>[];
    final changes = db.updatesSync.listen((e) => writes.add(e.tableName));
    addTearDown(changes.cancel);
    vm.editNotes('通用说明');
    vm.editNotes('修改后的通用说明');
    vm.save();
    expect(writes, isNot(contains('draft_targets')));
    expect(f.store.drafts.revision(1), rev + 1);
    expect(f.repo.read(1).rows.single.extras['icon'], image);
    vm.editTargetNotes(row, '独立内容');
    vm.setMaterial(row, 'intro', '  资料  ', typing: true);
    vm.editNotes('再次编辑');
    db.execute(
      "CREATE TRIGGER fail BEFORE DELETE ON draft_targets BEGIN SELECT RAISE(ABORT,'full'); END",
    );
    vm.save();
    expect(vm.unsaved, isTrue);
    db.execute('DROP TRIGGER fail');
    vm.editNotes('重试');
    vm.save();
    expect(f.repo.read(1).rows.single.notes, '独立内容');
    expect(f.repo.read(1).rows.single.extras['intro'], '资料');
    expect(f.repo.read(1).notes, '重试');
    vm.editNotes('冲突');
    f.repo.save(f.repo.read(1)..notes = '其他窗口');
    vm.save();
    expect(vm.unsaved, isTrue);
    expect(f.repo.read(1).notes, '其他窗口');
  });

  test('保存失败的选包跨页仍受保护，重试后只保留当前引用', () async {
    final old = f.repo.library.packages.single;
    final newer = await f.add('next.apk', apk(version: '2.6', code: 26));
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    await vm.prepare();
    final link = vm.accounts.links.first;
    vm.useVerified([link]);
    vm.assign([vm.library.forApp(1).first.hash]);
    final row = vm.draft.rows.single;
    vm.edit(() => row.first = newer.hash);
    f.store.tasks.db.execute(
      "CREATE TRIGGER failure BEFORE UPDATE ON drafts BEGIN SELECT RAISE(ABORT,'disk full'); END",
    );
    vm.edit(() => row.first = old.hash);
    vm.leave();
    await Future<void>.delayed(Duration.zero);
    expect(vm.unsaved, isTrue);
    expect(f.repo.read(1).rows.single.first, newer.hash);
    expect(f.packages.preview((mode: CleanupMode.versions, limit: 1)), isEmpty);
    f.packages.clean({old.hash, newer.hash});
    expect(f.store.copy(old.hash).existsSync(), isTrue);
    expect(f.store.copy(newer.hash).existsSync(), isTrue);
    f.store.tasks.db.execute('DROP TRIGGER failure');
    vm.save();
    expect(f.packages.protected, {old.hash});
    vm.clear();
    expect(f.packages.protected, isEmpty);
  });

  test('重新绑定后单选不会重复写入同一渠道和标识或覆盖原有文案', () async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    await vm.prepare();
    final old = vm.accounts.links.first;
    final account = vm.accounts.find(old.accountId)!;
    vm.useVerified([old]);
    vm.edit(() => vm.draft.rows.single.notes = '独立说明');
    f.store.accounts.bind(
      account,
      old.target,
      old.remote,
      true,
      replace: old.id,
    );
    vm.refresh();
    final next = vm.accounts.forAccount(account.id).single;
    expect(next.id, isNot(old.id));
    vm.assign([vm.library.packages.first.hash]);
    expect(vm.message, contains('绑定已变化'));
    expect(vm.draft.rows.single.linkId, old.id);
    expect(vm.unsaved, isFalse);
    expect(f.repo.read(1).rows.single.notes, '独立说明');
    vm.remove(vm.draft.rows.single);
    vm.useVerified([next]);
    expect(f.repo.read(1).rows.single.linkId, next.id);
  });

  test('旧库升级保护已有选择，按字段恢复跟随，跨重启不混用双包', () async {
    final old = f.repo.library.packages.first;
    final a = await f.bind(Market.oppo, old);
    final b = await f.bind(Market.honor, old);
    a.notes = '保留文案';
    b.extras['key'] = '保留资料';
    final d = f.repo.read(1)..rows.addAll([a, b]);
    f.repo.save(d);
    f.store.tasks.db.execute(
      'ALTER TABLE draft_targets DROP COLUMN package_override; ALTER TABLE draft_targets DROP COLUMN action_override; PRAGMA user_version=7',
    );
    await f.local.close();
    f.open();
    expect(f.store.tasks.db.userVersion, 12);
    expect(
      f.repo.read(1).rows.every((r) => r.packageOverride && r.actionOverride),
      isTrue,
    );
    final next = await f.add('v26.apk', apk(version: '2.6', code: 26));
    var vm = PublishViewModel(f.repo, 1, () {});
    vm.edit(() {
      vm.draft.rows.first.packageOverride = false;
      vm.draft.rows.last.actionOverride = false;
    });
    vm.assign([next.hash]);
    expect(vm.message, contains('保留独立安装包'));
    vm.setAction(PublishAction.automatic);
    vm.dispose();
    await f.local.close();
    f.open();
    vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    final rows = vm.draft.rows;
    expect(rows.first.first, next.hash);
    expect(rows.first.action, PublishAction.upload);
    expect(rows.first.notes, '保留文案');
    expect(rows.last.first, old.hash);
    expect(rows.last.action, PublishAction.automatic);
    expect(rows.last.extras['key'], '保留资料');
    expect(f.packages.protected, containsAll([old.hash, next.hash]));
    final left = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/a.so': [1],
    });
    final right = await f.add('64.apk', {
      ...apk(),
      'lib/arm64-v8a/a.so': [2],
    });
    vm.assign([right.hash, left.hash]);
    expect(rows.first.hashes, [left.hash, right.hash]);
    expect(rows.first.action, PublishAction.upload);
    expect(rows.last.action, PublishAction.automatic);
    expect(rows.last.hashes, [old.hash]);
    vm.assign([left.hash]);
    expect(vm.message, contains('已保留双包'));
    expect(f.repo.read(1).rows.first.hashes, [left.hash, right.hash]);
    final invalid = await f.add('bad64.apk', {
      ...apk(version: '2.6', code: 26),
      'lib/arm64-v8a/a.so': [1],
    });
    vm.assign([left.hash, invalid.hash]);
    expect(vm.message, contains('不匹配'));
    expect(f.repo.read(1).rows.first.hashes, [left.hash, right.hash]);
    expect(f.packages.protected, containsAll([left.hash, right.hash]));
  });

  testWidgets('共用包直接生效，保留单独设置，临时移出不解绑，重开保留本次范围', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 420));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final finder = find.text(label).first;
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('发布新版本');
    await waitForVerification(tester);
    expect(find.text('应用到所选渠道'), findsNothing);
    await tap('设为共用');
    final rows = f.repo.read(1).rows;
    expect(rows, hasLength(2));
    expect(
      rows.map((r) => r.first),
      everyElement(f.repo.library.packages.single.hash),
    );
    await tap('下一步：准备发布');
    await tap('统一提审 · 审核通过后自动上架');
    expect(
      f.repo.read(1).rows.map((r) => r.action),
      everyElement(PublishAction.automatic),
    );
    await tap('华为  ·  test-huawei · #1');
    await tap('仅上传');
    await tap('统一提审 · 审核通过后自动上架');
    expect(f.repo.read(1).rows.first.action, PublishAction.upload);
    await tap('恢复跟随统一方式');
    expect(f.repo.read(1).rows.first.action, PublishAction.automatic);
    await tap('上一步');
    await tap('调整渠道');
    await tap('小米 · test-xiaomi · #2');
    await tap('确认并核验');
    await waitForVerification(tester);
    expect(f.repo.read(1).rows.single.market, Market.huawei);
    expect(f.accounts.state.links, hasLength(2));
    await tap('返回');
    await tap('继续草稿');
    await waitForVerification(tester);
    expect(f.repo.read(1).rows, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  test('同一商店不同标识分开应用，错误标识、已清理包和失效绑定不写入', () async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    final primary = f.repo.library.packages.single;
    final other = await f.add(
      'secondary.apk',
      apk(id: 'cn.example.secondary'),
      appId: 1,
    );
    final target = await f.bind(Market.huawei, other);
    final link = f.repo.accounts.links.firstWhere(
      (l) =>
          l.target.identity == primary.info.identity &&
          f.repo.accounts.find(l.accountId)!.market == Market.huawei,
    );
    vm.useVerified([link]);
    final before = vm.draft.revision;
    vm.assign([other.hash]);
    expect(vm.draft.revision, before);
    final next = f.repo.accounts.links.singleWhere(
      (l) => l.id == target.linkId,
    );
    vm.useVerified([link, next]);
    final rev = vm.draft.revision;
    vm.assign([other.hash, primary.hash]);
    expect(vm.draft.revision, rev + 1);
    expect(vm.draft.rows.map((r) => r.first), [primary.hash, other.hash]);
    final stale = await f.add('stale.apk', apk(version: '2.7', code: 27));
    f.packages.clean({stale.hash});
    vm.assign([stale.hash]);
    expect(f.repo.read(1).revision, rev + 1);
  });

  testWidgets('键盘批量选包和渠道，更新说明未填写时从预检定位并获得输入焦点', (tester) async {
    final container = ProviderContainer(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> activate(String text) async {
      final target = find.text(text).first;
      for (
        var n = 0;
        n < 65 && !Focus.of(tester.element(target)).hasFocus;
        n++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(Focus.of(tester.element(target)).hasFocus, isTrue, reason: text);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await activate('发布新版本');
    await waitForVerification(tester);
    await activate('设为共用');
    await activate('下一步：准备发布');
    await activate('统一提审 · 审核通过后自动上架');
    final vm = container.read(publishProvider(1));
    expect(vm.draft.rows, hasLength(2));
    await tester.runAsync(vm.check);
    await tester.pumpAndSettle();
    expect(find.text('没有可发布的目标，请修复后重新预检。'), findsOneWidget);
    await activate('去修复');
    final field = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(EditableText).first, '优化登录和同步体验');
    await tester.pump(const Duration(milliseconds: 400));
    expect(vm.report, isNull);
    expect(f.repo.read(1).notes, '优化登录和同步体验');
    await tester.pumpWidget(const SizedBox());
  });

  test('连续确认只交接一次，刷新后不重复选中已确认目标', () async {
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    await vm.prepare();
    final link = vm.accounts.links.first;
    vm.useVerified([link]);
    vm.assign([vm.library.forApp(1).first.hash]);
    await vm.check();
    final checked = vm.report!.included.single;
    checked.extras['icon'] = samplePng(64, 64);
    final digest = checked.imageDigest('icon');
    expect(checked.imageDigest('icon'), same(digest));
    checked.extras['icon'] = samplePng(32, 32);
    expect(checked.imageDigest('icon'), isNot(digest));
    checked.extras['icon'] = '!!';
    expect(checked.imageDigest('icon'), contains('损坏'));
    await vm.check();
    vm.acknowledge(signatureRisk: true);
    await Future.wait([vm.confirm(), vm.confirm()]);
    expect(vm.message, contains('真实发布 #1'));
    expect(vm.draft.rows, isEmpty);
    final sql = sqlite3.open('${f.root.path}/library.sqlite');
    expect(sql.select('SELECT * FROM mock_confirmations'), hasLength(1));
    sql.close();
  });
}

void onlineTests() {
  late LiveFixture fixture;
  setUp(() async {
    fixture = LiveFixture()..open();
    await fixture.bindOnline(
      Market.huawei,
      await fixture.add('pine.apk', apk()),
    );
    fixture.requests.clear();
  });
  tearDown(() => fixture.dispose());
  testWidgets('预约编辑和直链输入支持窄窗切换主题，修改时间需重新核实', (t) async {
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => fixture.local)],
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await t.binding.setSurfaceSize(const Size(720, 640));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await t.ensureVisible(finder.first);
      await t.pumpAndSettle();
      await t.tap(finder.first);
      await t.pumpAndSettle();
    }

    await tap(find.text('继续草稿'));
    await waitForVerification(t);
    await tap(find.text('从链接导入'));
    expect(find.textContaining('APK 下载直链'), findsOneWidget);
    await tap(find.text('收起链接'));
    await tap(find.text('下一步：准备发布'));
    await tap(find.text('商店预约上架'));
    final field = find.widgetWithText(FTextField, '预约上架 · 北京时间 UTC+08:00');
    final input = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    expect(
      t.widget<FRadio>(find.widgetWithText(FRadio, '商店预约上架')).value,
      isTrue,
    );
    final verify = find.widgetWithText(FCheckbox, '我已核实此应用和时间支持预约');
    await t.enterText(input, '2099-02-30 10:30');
    await t.pumpAndSettle();
    expect(find.textContaining('请输入有效的北京时间'), findsOneWidget);
    expect(t.widget<FCheckbox>(verify).enabled, isFalse);
    await t.enterText(input, '2099-06-01 10:30');
    await t.pumpAndSettle();
    expect(find.textContaining('请输入有效的北京时间'), findsNothing);
    expect(t.widget<FCheckbox>(verify).enabled, isTrue);
    await tap(find.text('我已核实此应用和时间支持预约'));
    final row = container.read(publishProvider(1)).draft.rows.single;
    expect(row.extras[scheduleVerifiedKey], '2099-06-01 10:30');
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await t.binding.setSurfaceSize(const Size(320, 420));
    await t.pumpAndSettle();
    await t.enterText(input, '2099-06-01 11:30');
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(row.extras.containsKey(scheduleVerifiedKey), isFalse);
    await tap(find.text('审核通过后自动上架'));
    expect(row.extras.containsKey(releaseTimeKey), isFalse);
    expect(fixture.calls('file'), isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('双平台同屏核对，历史包按需展开，换包只影响当前平台', (t) async {
    await t.runAsync(() async {
      final ios = await fixture.add('pine.ipa', ipa(), appId: 1);
      await fixture.bindOnline(Market.apple, ios);
      await fixture.add('next.apk', apk(version: '2.6', code: 26));
    });
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => fixture.local)],
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.binding.setSurfaceSize(const Size(1264, 681));
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('继续草稿'));
    await waitForVerification(t);

    final android = find.text('更换 APK');
    final ios = find.text('更换 IPA');
    final next = find.text('下一步：准备发布');
    expect(
      t.getTopLeft(find.text('Android')).dy,
      t.getTopLeft(find.text('iOS')).dy,
    );
    expect(t.getTopLeft(android).dx, lessThan(t.getTopLeft(ios).dx));
    expect(t.getBottomLeft(ios).dy, lessThan(t.getTopLeft(next).dy));
    expect(find.text('pine.apk'), findsOneWidget);
    expect(find.text('pine.ipa'), findsOneWidget);
    expect(find.text('next.apk'), findsNothing);
    expect(find.text('设为共用'), findsNothing);
    final vm = container.read(publishProvider(1));
    final apple = vm.draft.rows.singleWhere((r) => r.market == Market.apple);
    final original = apple.first;
    final huawei = vm.draft.rows.singleWhere((r) => r.market == Market.huawei);
    vm.edit(() => huawei.packageOverride = true);
    await t.pumpAndSettle();
    await t.tap(
      find.byWidgetPredicate(
        (w) => w is FButton && w.semanticsLabel == '更多安装包操作 · APK',
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FItem, '从链接导入'));
    await t.pumpAndSettle();
    expect(find.textContaining('APK 下载直链'), findsOneWidget);
    expect(find.text('历史包（1）'), findsNothing);
    await t.tap(find.text('收起链接'));
    await t.pumpAndSettle();
    await t.tap(find.text('历史包（1）'));
    await t.pumpAndSettle();
    await t.tap(find.text('使用此包'));
    await t.pumpAndSettle();
    expect(find.text('pine.apk'), findsNothing);
    expect(find.text('next.apk'), findsOneWidget);
    expect(vm.library.find(huawei.first!)?.filename, 'next.apk');
    expect(apple.first, original);

    vm.edit(() => apple.first = null);
    await t.pumpAndSettle();
    expect(find.text('待选包'), findsOneWidget);
    await t.tap(next);
    await t.pumpAndSettle();
    expect(find.text('选择 IPA'), findsOneWidget);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await t.binding.setSurfaceSize(const Size(320, 420));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(android).dy,
      lessThan(t.getTopLeft(find.text('选择 IPA')).dy),
    );
    final use = find.text('使用此包');
    await t.ensureVisible(use);
    await t.pumpAndSettle();
    await t.tap(use);
    await t.pumpAndSettle();
    expect(apple.first, original);
    expect(ios, findsOneWidget);

    await t.binding.setSurfaceSize(const Size(1264, 681));
    await t.pumpAndSettle();
    await t.tap(next);
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(find.text('Android')).dy,
      t.getTopLeft(find.text('iOS')).dy,
    );
    await t.runAsync(vm.check);
    await t.pumpAndSettle();
    expect(find.text('预检通过 · 2'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('华为')).dy,
      t.getTopLeft(find.text('Apple')).dy,
    );
    expect(
      find.textContaining(RegExp(r'^SHA-256 [a-f0-9]{64}$')),
      findsNWidgets(2),
    );
    expect(vm.canConfirm, isFalse);
    await t.binding.setSurfaceSize(const Size(490, 681));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(find.text('华为')).dy,
      lessThan(t.getTopLeft(find.text('Apple')).dy),
    );
  });

  testWidgets('单渠道先核对安装包和发布方式，窄窗滚动仍可预检，取消清空保留草稿', (tester) async {
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => fixture.local)],
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1264, 681));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续草稿'));
    await tester.pumpAndSettle();

    await waitForVerification(tester);
    expect(find.text('pine.apk'), findsOneWidget);
    final next = find.text('下一步：准备发布');
    await tester.tap(next);
    await tester.pumpAndSettle();
    final upload = find.text('统一仅上传');
    final check = find.text('开始预检（1）');
    expect(upload.hitTestable(), findsOneWidget);
    expect(check.hitTestable(), findsOneWidget);
    await tester.tap(upload);
    await tester.pumpAndSettle();
    final draft = container.read(publishProvider(1)).draft;
    expect(draft.rows.single.action, PublishAction.upload);
    await tester.binding.setSurfaceSize(const Size(320, 420));
    await tester.pumpAndSettle();
    expect(find.textContaining('· 仅上传'), findsOneWidget);
    final position = tester.getCenter(check);
    await tester.ensureVisible(find.text('通用更新说明'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(check), position);
    expect(check.hitTestable(), findsOneWidget);
    await tester.tap(find.text('清空草稿'));
    await tester.pumpAndSettle();
    expect(find.text('确定清空').hitTestable(), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(draft.rows.single.action, PublishAction.upload);
    expect(draft.notes, '修复已知问题');
    expect(fixture.calls('file'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('荣耀多语言可在 320×380 放大文字下选择并在预检核对', (t) async {
    await t.runAsync(() async {
      final file = fixture.repo.library.packages.single;
      final row = await fixture.bind(Market.honor, file)
        ..action = PublishAction.automatic;
      final draft = fixture.repo.read(1);
      draft.rows
        ..clear()
        ..add(row);
      fixture.repo.save(draft);
    });
    fixture.intercept = (r) async {
      if (!r.url.path.endsWith('/get-app-detail')) return null;
      final result =
          jsonDecode(jsonEncode(fixture.respond(r))) as Map<String, dynamic>;
      result['data']['languageInfo'] = [
        for (final code in ['ja-JP', 'en-US'])
          {'languageId': code, 'appName': name, 'intro': '介绍 $code'},
      ];
      return reply(result);
    };
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => fixture.local)],
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.binding.setSurfaceSize(const Size(320, 380));
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).first;
      await Scrollable.ensureVisible(t.element(target), alignment: 0.5);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pump();
    }

    await tap('继续草稿');
    await waitForVerification(t);
    await tap('下一步：准备发布');
    await t.pumpAndSettle();
    final vm = container.read(publishProvider(1));
    expect(find.text('ja-JP'), findsOneWidget);
    final row = vm.draft.rows.single;
    vm.edit(() => row.extras['intro'] = '旧简介');
    await t.pumpAndSettle();
    await tap('en-US');
    expect(row.extras['languageId'], isNull);
    expect(row.extras['intro'], '旧简介');
    expect(find.textContaining('清空手填'), findsOneWidget);
    vm.edit(() => row.extras.remove('intro'));
    await t.pumpAndSettle();
    await tap('en-US');
    for (var i = 0; i < 100 && vm.busy; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
    await t.pumpAndSettle();
    expect(vm.error, isNull);
    for (final key in ['intro', 'briefIntro']) {
      vm.edit(() => row.extras[key] = 'Manual');
      await t.pumpAndSettle();
      await tap('ja-JP');
      expect(row.extras['languageId'], 'en-US');
      expect(row.extras[key], 'Manual');
      vm.edit(() => row.extras.remove(key));
      await t.pumpAndSettle();
    }
    expect(vm.draft.rows.single.extras['languageId'], 'en-US');
    await t.runAsync(vm.check);
    await t.pumpAndSettle();
    expect(find.text('荣耀更新语言 · en-US'), findsOneWidget);
    expect(fixture.calls('submit-audit'), isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('小米自动提取预览可在窄窗核对，刷新资料保留手填网址', (t) async {
    await t.runAsync(() async {
      const path = 'res/launcher.png';
      final file = await fixture.add('next.apk', {
        ...apk(code: 26, icons: [path]),
        path: base64Decode(samplePng(96, 96)),
      });
      final row = await fixture.bind(Market.xiaomi, file)
        ..first = file.hash
        ..action = PublishAction.automatic
        ..extras.remove('icon');
      final draft = fixture.repo.read(1);
      draft.rows
        ..clear()
        ..add(row);
      fixture.repo.save(draft);
    });
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => fixture.local)],
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await t.binding.setSurfaceSize(const Size(720, 640));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).first;
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('继续草稿');
    await waitForVerification(t);
    await tap('下一步：准备发布');
    expect(find.textContaining('商店回显（在架待核实）'), findsWidgets);
    expect(find.text('隐私政策网址 · 必填'), findsNothing);
    expect(find.text('图标与截图'), findsOneWidget);
    expect(find.text('隐私政策网址（选填）'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    final refresh = find.text('刷新商店资料').first;
    await t.ensureVisible(refresh);
    await t.pumpAndSettle();
    await t.tap(refresh);
    await t.pump();
    final vm = container.read(publishProvider(1));
    for (var i = 0; i < 100 && vm.busy; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(vm.busy, isFalse);
    final row = vm.draft.rows.single;
    final defaults = vm.materials[row]!.store;
    defaults['suitableType'] = '1';
    vm.edit(() => row.extras['screenshot_1'] = samplePng(1080, 1920));
    await t.pumpAndSettle();
    final pick = find.widgetWithText(FButton, '选择 PNG 截图 2');
    expect(t.widget<FButton>(pick).onPress, isNull);
    await tap('移除截图 1');
    defaults['suitableType'] = '0';
    await t.pumpAndSettle();
    expect(vm.draft.rows.single.extras, {'privacyUrl': art});
    await tap('修改');
    expect(find.text('修改隐私政策网址（选填）'), findsOneWidget);
    final input = find.descendant(
      of: find.byType(FDialog),
      matching: find.byType(EditableText),
    );
    expect(t.widget<EditableText>(input).controller.text, art);
    expect(t.widget<EditableText>(input).readOnly, isFalse);
    await Scrollable.ensureVisible(t.element(input), alignment: 0.5);
    await t.pumpAndSettle();
    expect(vm.error, isNull);
    await t.tap(input);
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(input).focusNode.hasFocus, isTrue);
    await t.enterText(input, '');
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(input).controller.text, isEmpty);
    expect(row.extras['privacyUrl'], art);
    await tap('保存');
    expect(vm.draft.rows.single.extras, isEmpty);
    await t.runAsync(vm.check);
    await t.pumpAndSettle();
    expect(vm.report?.results.single.errors, isEmpty, reason: vm.error);
    expect(vm.report?.usesApkIcon, isTrue);
    expect(find.text('小米设备范围 · 手机'), findsOneWidget);
    expect(find.textContaining('小米文档将此项列为必填，更新可能被拒'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Image && w.semanticLabel == '小米图标预览'),
      findsOneWidget,
    );
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await t.binding.setSurfaceSize(const Size(320, 440));
    await t.pumpAndSettle();
    await tap('我已了解签名未验证的风险');
    expect(vm.canConfirm, isFalse);
    await tap('确认用预览中的 APK 图标替换小米商店图标');
    expect(vm.canConfirm, isTrue);
    expect(fixture.calls('push'), isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('驳回重提显示原包风险，深色窄窗可用键盘确认签名，返回保留草稿', (tester) async {
    await tester.runAsync(() async {
      final repo = fixture.repo;
      await repo.confirm(
        await repo.check(1),
        acceptSignature: true,
        acceptVersion: true,
      );
      final queue = fixture.local.queue;
      for (var i = 0; i < 3; i++) {
        queue.tasks.db.execute('UPDATE release_jobs SET due=0');
        await queue.tick();
      }
      final job = queue.tasks.job(1);
      queue.recordReview(
        1,
        revision: job.review!.revision,
        identifier: pkg,
        version: job.version,
        builds: job.builds,
        stage: ReviewStage.rejected,
      );
      fixture.requests.clear();
      repo.repair(
        1,
        revision: repo.read(1).revision,
        reviewRevision: queue.tasks.job(1).review!.revision,
        replace: false,
      );
    });
    final container = ProviderContainer(
      overrides: [localRepositories.overrideWith((_) => fixture.local)],
    );
    addTearDown(container.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.binding.setSurfaceSize(const Size(960, 760));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label, {bool io = false}) async {
      final target = find.text(label).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      if (io) {
        await tester.runAsync(() async {
          await tester.tap(target);
          for (
            int i = 0;
            i < 200 && container.read(publishProvider(1)).busy;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        });
      } else {
        await tester.tap(target);
      }
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('模拟'), findsNothing);
    await tap('继续草稿');
    await waitForVerification(tester);
    expect(find.text('真实发布'), findsNothing);
    expect(fixture.calls('file'), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tap('下一步：准备发布');
    await tap('开始预检（1）', io: true);
    expect(find.textContaining('线上版本'), findsOneWidget);
    expect(find.textContaining('任务 #1 曾被驳回'), findsOneWidget);
    const submit = '确认真实上传并提审';
    final button = find.widgetWithText(FButton, submit);
    expect(tester.widget<FButton>(button).onPress, isNull);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.binding.setSurfaceSize(const Size(320, 340));
    await tester.pumpAndSettle();
    final risk = find.text('我已了解签名未验证的风险');
    await tester.ensureVisible(risk);
    Focus.of(tester.element(risk)).requestFocus();
    await tester.pumpAndSettle();
    for (final checked in [true, false, true]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FCheckbox>(find.widgetWithText(FCheckbox, '我已了解签名未验证的风险'))
            .value,
        checked,
      );
      expect(tester.widget<FButton>(button).onPress != null, checked);
    }
    expect(fixture.calls('file'), isEmpty);
    expect(fixture.local.queue.tasks.batches(), hasLength(1));
    await tap('取消确认');
    await tap('上一步');
    await tap('返回');
    await tap('继续草稿');
    await waitForVerification(tester);
    expect(find.text('下一步：准备发布'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
