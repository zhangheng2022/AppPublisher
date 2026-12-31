import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../wait_for_verification.dart';
import '../../../data/fixtures/live_fixture.dart';
import '../../../data/fixtures/package_fixtures.dart';

void main() {
  late LiveFixture f;
  late ProviderContainer container;
  setUp(() {
    f = LiveFixture()..open();
    container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
  });
  tearDown(() => f.dispose());
  Future<void> start(WidgetTester t, Size size) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester t,
    String label, {
    bool keyboard = false,
  }) async {
    final button = find.text(label).first;
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    if (keyboard) {
      Focus.of(t.element(button)).requestFocus();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
    } else {
      await t.tap(button);
    }
    await t.pumpAndSettle();
  }

  testWidgets('删除应用前显示批次数并在任务结束后允许确认', (t) async {
    await t.runAsync(() async {
      final file = await f.add('demo.apk', apk());
      await f.bindOnline(Market.huawei, file);
      await f.repo.confirm(
        await f.repo.check(1),
        acceptSignature: true,
        acceptVersion: true,
      );
    });
    container.read(routerProvider).go('/apps/1');
    await start(t, const Size(360, 540));
    await tap(t, '删除应用');
    expect(find.textContaining('1 个发布批次'), findsOneWidget);
    final confirm = find.widgetWithText(FButton, '确认删除');
    expect(t.widget<FButton>(confirm).onPress, isNull);
    f.local.queue.cancel(1);
    await t.pumpAndSettle();
    await tap(t, '确认删除');
    expect(f.repo.library.apps, isEmpty);
    expect(f.local.queue.historyPage().total, 0);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('应用列表合并相同包标识，保留不同标识，宽窗操作同行', (t) async {
    f.packages.saveApp('松林', [
      (platform: 'Android', identifier: pkg),
      (platform: 'iOS', identifier: pkg),
    ]);
    f.packages.saveApp('山谷', [
      (platform: 'Android', identifier: 'cn.example.valley'),
      (platform: 'iOS', identifier: 'cn.example.valley.ios'),
    ]);
    await start(t, const Size(1264, 681));
    expect(find.text('Android / iOS · $pkg'), findsOneWidget);
    expect(
      find.textContaining(
        'Android · cn.example.valley\niOS · cn.example.valley.ios',
      ),
      findsOneWidget,
    );
    final card = find.ancestor(
      of: find.text('松林'),
      matching: find.byType(FCard),
    );
    final details = find.descendant(of: card, matching: find.text('应用详情'));
    final configure = find.descendant(of: card, matching: find.text('配置渠道'));
    expect(t.getCenter(details).dy, t.getCenter(configure).dy);
    expect(t.getSize(card).height, lessThan(110));
    await t.binding.setSurfaceSize(const Size(320, 420));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(details).dy,
      greaterThan(t.getTopLeft(find.text('松林')).dy),
    );
    expect(find.textContaining('已配置 0 个渠道'), findsNWidgets(2));
  });

  testWidgets('窄窗同名跨平台提醒，关联后不会创建第二个应用，同平台冲突无法强行创建', (t) async {
    f.packages.saveApp('松林', [(platform: 'iOS', identifier: pkg)]);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await start(t, const Size(340, 460));
    await tap(t, '创建应用');
    await t.enterText(find.byType(EditableText).first, '松林');
    await t.enterText(find.byType(EditableText).at(1), pkg);
    await tap(t, '创建并选择渠道');
    expect(find.text('发现同名应用或相同包标识'), findsOneWidget);
    expect(find.text('仍然单独创建'), findsOneWidget);
    expect(f.repo.library.identities(1), hasLength(1));
    await tap(t, '关联已有应用');
    expect(f.repo.library.apps.keys, [1]);
    expect(f.repo.library.identities(1), hasLength(2));
    await tap(t, '返回');
    await tap(t, '创建应用');
    await t.enterText(find.byType(EditableText).first, '另一个名字');
    await t.enterText(find.byType(EditableText).at(1), pkg);
    await tap(t, '创建并选择渠道');
    expect(find.text('仍然单独创建'), findsNothing);
    expect(find.text('查看应用'), findsOneWidget);
    expect(find.textContaining('合并'), findsNothing);
    expect(f.repo.library.apps.keys, [1]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('同名应用没有合并入口，取消或键盘确认删除均不影响另一应用的草稿', (t) async {
    await t.runAsync(() async {
      await f.add('demo.apk', apk());
      final ios = await f.add('demo.ipa', ipa());
      await f.bindOnline(Market.apple, ios);
    });
    await start(t, const Size(380, 520));
    final router = container.read(routerProvider);
    expect(
      router.configuration.findMatch(Uri.parse('/apps/1/merge')).isError,
      isTrue,
    );
    router.go('/apps/1');
    await t.pumpAndSettle();
    expect(find.text('合并应用'), findsNothing);
    await tap(t, '删除应用');
    expect(find.textContaining('0 个发布批次'), findsOneWidget);
    expect(find.textContaining('永久删除草稿'), findsOneWidget);
    await tap(t, '取消');
    expect(f.repo.library.apps.keys, unorderedEquals([1, 2]));
    await tap(t, '删除应用');
    await tap(t, '确认删除', keyboard: true);
    expect(f.repo.library.apps.keys, [2]);
    expect(
      container.read(publishProvider(2)).draft.rows.single.market,
      Market.apple,
    );
    expect(find.text('继续草稿'), findsOneWidget);
    expect(f.accounts.state.accounts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('渠道核验失效可直接删除草稿，安装包详情单独删除不影响账号', (t) async {
    await t.runAsync(() async {
      final file = await f.add('demo.apk', apk());
      await f.bindOnline(Market.huawei, file);
      f.accounts.connect(f.accounts.state.accounts.single, false);
    });
    f.requests.clear();
    await start(t, const Size(420, 520));
    await tap(t, '继续草稿');
    expect(
      t.getCenter(find.text('删除草稿')).dy,
      closeTo(t.getCenter(find.text('重新核验')).dy, 1),
    );
    expect(
      t.getTopLeft(find.text('重新核验')).dx - t.getTopRight(find.text('删除草稿')).dx,
      greaterThan(80),
    );
    await tap(t, '删除草稿');
    await tap(t, '取消');
    expect(f.repo.has(1), isTrue);
    await tap(t, '删除草稿');
    await tap(t, '确认删除草稿');
    expect(f.repo.has(1), isFalse);
    expect(f.requests, isEmpty);
    expect(f.accounts.state.links, hasLength(1));
    await tap(t, '应用详情');
    await tap(t, 'demo.apk');
    await tap(t, 'SHA-256 与签名身份');
    expect(find.text(f.repo.library.packages.single.hash), findsOneWidget);
    await tap(t, '关闭');
    await tap(t, '删除安装包', keyboard: true);
    expect(find.byType(FDialog), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(FDialog), findsNothing);
    expect(f.repo.library.packages, hasLength(1));
    expect(Focus.of(t.element(find.text('删除安装包'))).hasFocus, isTrue);
    await tap(t, '删除安装包');
    await tap(t, '确认删除安装包');
    expect(f.repo.library.packages, isEmpty);
    expect(f.repo.library.apps, hasLength(1));
    expect(f.accounts.state.accounts, hasLength(1));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('可移除单个待恢复绑定、平台和自选图标', (t) async {
    await t.runAsync(() async {
      final file = await f.add('demo.apk', apk());
      final ios = await f.add('demo.ipa', ipa(), appId: 1);
      await f.bindOnline(Market.xiaomi, file);
      final a = await f.account(Market.apple);
      f.store.accounts.deferBinding(a.id, ios.info.identity, (
        identifier: pkg,
        remoteId: '123',
        name: 'Pine',
      ));
    });
    await start(t, const Size(900, 700));
    await tap(t, '继续草稿');
    await waitForVerification(t);
    await tap(t, '下一步：准备发布');
    expect(find.text('商店资料'), findsOneWidget);
    await tap(t, '移除图标');
    expect(f.repo.read(1).rows.single.extras.containsKey('icon'), isFalse);
    expect(f.repo.read(1).rows.single.extras['privacyUrl'], art);
    await tap(t, '应用管理');
    await tap(t, '应用详情');
    await tap(t, '渠道配置');
    await tap(t, '移除待恢复绑定');
    await tap(t, '确认移除待恢复绑定');
    expect(f.accounts.state.waiting, isEmpty);
    expect(f.accounts.state.links, hasLength(1));
    await tap(t, '返回');
    await tap(t, '移除平台');
    await tap(t, '确认移除平台');
    expect(f.repo.library.identities(1).single.platform, 'iOS');
    expect(f.accounts.state.accounts, hasLength(2));
    await t.pumpWidget(const SizedBox());
  });
}
