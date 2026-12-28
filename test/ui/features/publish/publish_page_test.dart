import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/services/credential_vault.dart';
import 'package:app_publisher/data/repositories/account_repository.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:app_publisher/ui/local_repositories.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../data/account_fixtures.dart';
import '../../../data/fixtures.dart';
import '../../../data/publish_fixture.dart';
import '../../../data/live_fixture.dart';

class _NoSecrets implements CredentialVault {
  int accesses = 0;
  @override
  Future<String?> read(String key) async {
    accesses++;
    throw StateError('secret read');
  }

  @override
  Future<void> write(String key, String value) async {
    accesses++;
  }

  @override
  Future<void> delete(String key) async {
    accesses++;
  }
}

void main() {
  group('真实发布', onlineTests);
  group('模拟发布', simulationTests);
}

void simulationTests() {
  late PublishFixture f;
  late _NoSecrets vault;
  setUp(() async {
    f = PublishFixture()..open();
    vault = _NoSecrets();
    final p = await f.add('pine-universal.apk', apk());
    await f.bind(Market.huawei, p);
    await f.bind(Market.xiaomi, p);
    await f.accounts.save(
      alias: '独立本地账号',
      market: Market.honor,
      demo: false,
      fields: credentials(Market.honor),
    );
  });
  tearDown(() => f.dispose());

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
    one.switchMode(true);
    expect(one.draft.live, isFalse);
    expect(one.unsaved, isTrue);
    expect(one.error, isNotNull);
    expect(f.repo.read(1).notes, '第一款应用');
    sql.execute('DROP TRIGGER failure');
    sql.close();
    one.save();
    expect(f.repo.read(1).notes, '待恢复的输入');
    final link = one.accounts.links.first;
    one.select(link, one.accounts.find(link.accountId)!);
    final checking = one.check();
    one.leave();
    await checking;
    expect(one.report, isNull);
    f.packages.close();
    f.open();
    expect(f.repo.read(1).notes, '待恢复的输入');
    expect(f.repo.read(2).notes, '第二款应用');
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
    f.packages.close();
    f.open();
    expect(f.store.tasks.db.userVersion, 8);
    expect(
      f.repo.read(1).rows.every((r) => r.packageOverride && r.actionOverride),
      isTrue,
    );
    final next = await f.add('v26.apk', apk(version: '2.6', code: 26));
    var vm = PublishViewModel(f.repo, 1, () {});
    final ids = {a.linkId, b.linkId};
    final result = vm.applyGroup(
      identity: a.identity,
      selected: ids,
      hashes: [next.hash],
      action: PublishAction.automatic,
      followPackage: {a.linkId},
      followAction: {b.linkId},
    );
    expect(result.first, contains('保留单独设置的发布方式'));
    expect(result.last, contains('保留独立安装包'));
    vm.dispose();
    f.packages.close();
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
    vm.applyGroup(
      identity: a.identity,
      selected: ids,
      hashes: [left.hash, right.hash],
      action: PublishAction.manual,
    );
    expect(rows.first.hashes, [left.hash, right.hash]);
    expect(rows.first.action, PublishAction.upload);
    expect(rows.last.action, PublishAction.manual);
    expect(rows.last.hashes, [old.hash]);
    final incomplete = vm.applyGroup(
      identity: a.identity,
      selected: {a.linkId},
      hashes: [left.hash],
      action: null,
    );
    expect(incomplete.single, contains('已保留双包'));
    expect(f.repo.read(1).rows.first.hashes, [left.hash, right.hash]);
    final invalid = await f.add('bad64.apk', {
      ...apk(version: '2.6', code: 26),
      'lib/arm64-v8a/a.so': [1],
    });
    expect(
      vm
          .applyGroup(
            identity: a.identity,
            selected: ids,
            hashes: [left.hash, invalid.hash],
            action: null,
          )
          .single,
      contains('不匹配'),
    );
    expect(f.repo.read(1).rows.first.hashes, [left.hash, right.hash]);
    expect(f.packages.protected, containsAll([left.hash, right.hash]));
    vm.switchMode(true);
    vm.applyGroup(
      identity: a.identity,
      selected: ids,
      hashes: [old.hash],
      action: null,
    );
    expect(vm.draft.rows, isEmpty);
  });

  testWidgets('带包进入仅预选，批量应用与清除勾选互不影响，单独设置可恢复跟随', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 420));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localRepositories.overrideWith(
            (_) => (packages: f.packages, accounts: f.accounts),
          ),
        ],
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

    await tap('用此包准备发布');
    expect(find.textContaining('已选 · pine-universal.apk'), findsOneWidget);
    await tap('全选渠道');
    await tap('返回');
    expect(f.repo.has(1), isFalse);
    await tap('用此包准备发布');
    final apply = find.widgetWithText(FButton, '应用到所选渠道');
    expect(tester.widget<FButton>(apply).onPress, isNull);
    await tap('全选渠道');
    await tap('提审 · 自动上架');
    await tap('应用到所选渠道');
    expect(
      f.repo.read(1).rows.map((r) => r.action),
      everyElement(PublishAction.automatic),
    );
    await tap('全选渠道');
    await tap('开始预检（2）');
    expect(find.textContaining('请先应用或放弃本次修改'), findsOneWidget);
    await tap('取消全选');
    expect(f.repo.read(1).rows, hasLength(2));
    await tap('cn.example.pine');
    final single = find.text('仅上传').last;
    await tester.ensureVisible(single);
    await tester.pumpAndSettle();
    await tester.tap(single);
    await tester.pumpAndSettle();
    await tap('全选渠道');
    await tap('应用到所选渠道');
    expect(f.repo.read(1).rows.where((r) => r.actionOverride), hasLength(1));
    await tap('全选渠道');
    await tap('发布方式 · 改用批量设置');
    expect(find.textContaining('应用后改为'), findsOneWidget);
    await tap('应用到所选渠道');
    expect(f.repo.read(1).rows.any((r) => r.actionOverride), isFalse);
    await tap('添加安装包');
    await tap('pine-universal.apk');
    await tap('用此包准备发布');
    expect(find.textContaining('已选 · pine-universal.apk'), findsOneWidget);
    await tap('返回');
    expect(find.text('继续模拟草稿'), findsOneWidget);
    expect(f.repo.read(1).rows, hasLength(2));
    expect(f.packages.queue.tasks.batches(), isEmpty);
    expect(tester.takeException(), isNull);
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
    final both = {link.id, target.linkId};
    vm.applyGroup(
      identity: primary.info.identity,
      selected: both,
      hashes: [primary.hash],
      action: PublishAction.upload,
    );
    expect(vm.draft.rows.single.linkId, link.id);
    vm.applyGroup(
      identity: target.identity,
      selected: both,
      hashes: [other.hash],
      action: PublishAction.automatic,
    );
    expect(vm.draft.rows.last.linkId, target.linkId);
    expect(vm.draft.rows.first.action, PublishAction.upload);
    final stale = await f.add('stale.apk', apk(version: '2.7', code: 27));
    f.packages.clean({stale.hash});
    final revision = vm.draft.revision;
    for (final hash in [stale.hash, other.hash]) {
      vm.applyGroup(
        identity: primary.info.identity,
        selected: both,
        hashes: [hash],
        action: PublishAction.manual,
      );
      expect(vm.draft.revision, revision);
    }
    vm.applyGroup(
      identity: target.identity,
      selected: {-1},
      hashes: [],
      action: PublishAction.upload,
    );
    expect(f.repo.read(1).revision, revision);
  });

  testWidgets('键盘批量选包和渠道，更新说明未填写时从预检定位并获得输入焦点', (tester) async {
    final container = ProviderContainer(
      overrides: [
        localRepositories.overrideWith(
          (_) => (packages: f.packages, accounts: f.accounts),
        ),
      ],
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

    await activate('用此包准备发布');
    await activate('提审 · 自动上架');
    await activate('全选渠道');
    await activate('应用到所选渠道');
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
    vm.select(link, vm.accounts.find(link.accountId)!);
    await vm.check();
    vm.acknowledge(signatureRisk: true);
    await Future.wait([vm.confirm(), vm.confirm()]);
    expect(vm.message, contains('模拟确认 #1'));
    expect(vm.draft.rows, isEmpty);
    final sql = sqlite3.open('${f.root.path}/library.sqlite');
    expect(sql.select('SELECT * FROM mock_confirmations'), hasLength(1));
    sql.close();
  });

  testWidgets('从工作台恢复草稿，窄窗独立文案、部分确认、取消与重入，模拟流程不访问密钥', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final container = ProviderContainer(
      overrides: [
        localRepositories.overrideWith(
          (_) => (
            packages: f.packages,
            accounts: AccountRepository(f.store.accounts, vault),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text, {int index = 0, bool io = false}) async {
      final target = find.text(text).at(index);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      if (io) {
        await tester.runAsync(() async {
          await tester.tap(target);
          final vm = container.read(publishProvider(1));
          for (var i = 0; i < 200 && vm.busy; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        });
      } else {
        await tester.tap(target);
      }
      await tester.pumpAndSettle();
    }

    await tap('选择渠道与安装包');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNotNull);
    await tester.enterText(find.byType(EditableText).first, '优化离线加载速度');
    await tester.pump(const Duration(milliseconds: 400));
    expect(f.repo.read(1).notes, '优化离线加载速度');
    await tap('真实环境');
    expect(find.textContaining('预检将查询商店'), findsOneWidget);
    expect(find.text('优化离线加载速度'), findsNothing);
    await tester.enterText(find.byType(EditableText).first, '线上独立文案');
    await tap('模拟环境');
    expect(f.repo.read(1, live: true).notes, '线上独立文案');
    expect(find.text('优化离线加载速度'), findsOneWidget);
    await tap('cn.example.pine');
    expect(f.repo.read(1).rows, hasLength(1));
    await tap('上传并提审');
    await tap('单独编辑');
    await tester.enterText(find.byType(EditableText).last, '华为版本独立说明');
    await tester.pump(const Duration(milliseconds: 400));
    await tap('返回');
    await tap('继续模拟草稿');
    expect(find.text('华为版本独立说明'), findsOneWidget);
    await tap('改用通用说明');
    await tap('cn.example.pine', index: 1);
    await tap('开始预检（2）', io: true);
    expect(find.text('发布预检'), findsOneWidget);
    expect(find.text('本次跳过 · 1'), findsOneWidget);
    await tap('去修复');
    expect(find.text('请核对发布方式'), findsOneWidget);
    expect(find.text('小米上传后会自动提审。选“仅上传”将跳过小米。'), findsOneWidget);
    expect(f.repo.read(1).notes, '优化离线加载速度');
    await tap('开始预检（2）', io: true);
    await tap('返回修复');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.binding.setSurfaceSize(const Size(320, 240));
    await tester.pumpAndSettle();
    await tap('开始预检（2）', io: true);
    final button = find.widgetWithText(FButton, '仅模拟通过的 1 个目标');
    expect(tester.widget<FButton>(button).onPress, isNull);
    await tap('我已了解签名未验证的风险');
    expect(tester.widget<FButton>(button).onPress, isNull);
    await tap('我同意只发布通过预检的 1 个目标，跳过 1 个');
    await tap('仅模拟通过的 1 个目标', io: true);
    expect(find.textContaining('模拟确认 #1'), findsOneWidget);
    expect(f.repo.read(1).rows.single.market, Market.xiaomi);
    await tap('查看任务进度');
    await tap('暂停目标');
    await tap('暂停批次');
    await tap('恢复批次');
    expect(f.packages.queue.tasks.job(1).paused, isTrue);
    await tap('恢复目标');
    await tap('操作记录');
    expect(find.textContaining('目标恢复'), findsOneWidget);
    await tap('队列设置');
    await tester.enterText(find.byType(EditableText).first, '2');
    await tester.pumpAndSettle();
    await tap('保存设置');
    expect(f.packages.queue.tasks.settings.parallel, 2);
    await tap('返回');
    await tap('清空草稿');
    await tap('确定清空');
    expect(f.repo.has(1), isFalse);
    expect(f.repo.has(1, live: true), isTrue);
    expect(f.repo.read(1, live: true).notes, '线上独立文案');
    expect(vault.accesses, 0);
    await tester.pumpWidget(const SizedBox());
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
  testWidgets('真实环境单独确认风险，深色窄窗显示目标与动作，返回默认模拟', (tester) async {
    final container = ProviderContainer(
      overrides: [
        localRepositories.overrideWith(
          (_) => (packages: fixture.packages, accounts: fixture.accounts),
        ),
      ],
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

    expect(find.text('新建模拟草稿'), findsOneWidget);
    await tap('继续真实草稿');
    expect(find.text('真实发布'), findsOneWidget);
    expect(fixture.requests, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tap('开始预检（1）', io: true);
    expect(find.textContaining('线上版本'), findsOneWidget);
    const submit = '确认真实上传并提审';
    final button = find.widgetWithText(FButton, submit);
    expect(tester.widget<FButton>(button).onPress, isNull);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.binding.setSurfaceSize(const Size(320, 340));
    await tester.pumpAndSettle();
    await tap('我已了解签名未验证的风险');
    expect(tester.widget<FButton>(button).onPress, isNotNull);
    expect(fixture.calls('file'), isEmpty);
    expect(fixture.packages.queue.tasks.batches(), isEmpty);
    await tap('取消确认');
    await tap('返回');
    await tap('新建模拟草稿');
    expect(find.textContaining('另有真实草稿'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
