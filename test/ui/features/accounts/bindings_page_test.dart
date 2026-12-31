import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../data/fixtures/live_fixture.dart';
import '../../../data/fixtures/package_fixtures.dart';

void main() {
  late LiveFixture f;
  setUp(() async {
    f = LiveFixture()..open();
    await f.add('app.apk', apk());
    await f.account(Market.xiaomi);
  });
  tearDown(() => f.dispose());

  testWidgets('撤销授权必须明确确认，取消不影响联网权限', (t) async {
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    container.read(routerProvider).go('/accounts/1');
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('撤销授权');
    expect(find.byType(FDialog), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(f.accounts.state.accounts.single.online, isTrue);
    await tap('撤销授权');
    await tap('确认撤销授权');
    expect(f.accounts.state.accounts.single.online, isFalse);
    expect(find.text('已撤销商店查询授权'), findsOneWidget);
    expect(f.requests, isEmpty);
  });

  testWidgets('发布选账号只列出已有账号，双平台同屏，添加后返回保留勾选', (t) async {
    await t.runAsync(() async {
      await f.add('pine.ipa', ipa(), appId: 1);
      await f.account(Market.apple);
    });
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    await t.binding.setSurfaceSize(const Size(1264, 681));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    container.read(routerProvider).go('/publish/1');
    await t.pumpAndSettle();

    final android = find.text('小米 · test-xiaomi · #1');
    final ios = find.text('Apple · test-apple · #2');
    expect(t.getTopLeft(android).dy, t.getTopLeft(ios).dy);
    expect(t.getTopLeft(android).dx, lessThan(t.getTopLeft(ios).dx));
    expect(find.text('添加渠道账号'), findsNothing);
    expect(find.text('华为'), findsNothing);
    expect(find.text('添加账号'), findsOneWidget);
    await t.tap(android);
    await t.pumpAndSettle();
    await t.tap(find.text('添加账号'));
    await t.pumpAndSettle();
    await t.tap(find.text('华为'));
    await t.pumpAndSettle();
    expect(find.text('Client ID'), findsOneWidget);
    await t.tap(find.text('返回'));
    await t.pumpAndSettle();
    expect(find.text('华为'), findsNothing);
    expect(find.text('已选 1 个渠道'), findsOneWidget);
    await t.tap(ios);
    await t.pumpAndSettle();
    expect(find.text('已选 2 个渠道'), findsOneWidget);
    expect(find.text('确认并核验').hitTestable(), findsOneWidget);
    expect(f.requests, isEmpty);
    await t.binding.setSurfaceSize(const Size(320, 420));
    await t.pumpAndSettle();
    expect(t.getTopLeft(android).dy, lessThan(t.getTopLeft(ios).dy));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('平台无可用账号时直接展示适用渠道入口', (t) async {
    final id = f.packages.saveApp('仅 iOS', [
      (platform: 'iOS', identifier: pkg),
    ]);
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    container.read(routerProvider).go('/publish/$id');
    await t.pumpAndSettle();
    expect(find.text('Apple'), findsOneWidget);
    expect(find.text('小米'), findsNothing);
    expect(find.text('确认并核验'), findsNothing);
    await t.tap(find.text('Apple'));
    await t.pumpAndSettle();
    expect(find.text('选择 .p8 私钥'), findsOneWidget);
    expect(f.requests, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('小米按包标识查询，显示错误码，重新查询成功后才能确认绑定', (t) async {
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    container.read(routerProvider).go('/apps/1/channels');
    await t.pumpAndSettle();
    await t.tap(find.text('添加账号'));
    await t.pumpAndSettle();
    expect(find.text('华为').hitTestable(), findsOneWidget);
    expect(find.text('Apple'), findsNothing);
    await t.tapAt(const Offset(8, 8));
    await t.pumpAndSettle();
    expect(find.text('华为'), findsNothing);
    await t.tap(find.text('小米 · test-xiaomi · #1'));
    await t.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(find.textContaining('按包标识查询'), findsOneWidget);
    f.intercept = (_) async => reply({'result': -20014, 'message': key});
    final query = find.text('确认并核验');
    await t.ensureVisible(query);
    Focus.of(t.element(query)).requestFocus();
    await t.pump();
    await t.pump(const Duration(milliseconds: 550));
    await t.pumpAndSettle();
    expect(find.textContaining('核验通过后保存渠道配置'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await Future<void>.delayed(Duration.zero);
    });
    await t.pumpAndSettle();
    expect(find.textContaining('错误码 -20014'), findsOneWidget);
    expect(find.textContaining('最新私钥'), findsOneWidget);
    expect(find.textContaining(key), findsNothing);
    expect(find.text('确认绑定'), findsNothing);
    expect(f.accounts.state.links, isEmpty);
    expect(body(f.calls('query').single), contains('"packageName":"$pkg"'));
    f.intercept = (r) async => reply({
      'result': 0,
      'updateVersion': false,
      'packageInfo': {
        'packageName': pkg,
        'appName': name,
        'versionCode': 10,
        'versionName': '1.0',
        'onlineVersionCode': 10,
      },
    });
    await t.runAsync(() async {
      await t.tap(find.text('重新核验'));
      await Future<void>.delayed(Duration.zero);
    });
    await t.pumpAndSettle();
    expect(find.textContaining('错误码'), findsNothing);
    expect(find.text('已保存渠道配置'), findsOneWidget);
    expect(find.textContaining('不允许更新版本'), findsOneWidget);
    final link = f.accounts.state.links.single;
    expect(link.matched, isTrue);
    expect(link.remote.remoteId, pkg);
    container.read(routerProvider).go('/accounts/1');
    await t.pumpAndSettle();
    final diagnose = find.text('只读诊断');
    await t.ensureVisible(diagnose);
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(diagnose);
      await Future<void>.delayed(Duration.zero);
    });
    await t.pumpAndSettle();
    expect(find.byType(FDialog), findsOneWidget);
    expect(find.textContaining('应用读取通过 · ID $pkg'), findsOneWidget);
    expect(find.textContaining('构建 10'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(FDialog), findsNothing);
    expect(f.calls('push'), isEmpty);
  });
}
