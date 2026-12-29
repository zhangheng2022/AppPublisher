import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

  testWidgets('小米按包名查询，显示错误码，重新查询成功后才能确认绑定', (t) async {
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
    await t.tap(find.text('查询商店并核验应用'));
    await t.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(find.textContaining('按包名查询'), findsOneWidget);
    f.intercept = (_) async => reply({'result': -20014, 'message': key});
    final query = find.text('查询真实商店');
    await t.ensureVisible(query);
    Focus.of(t.element(query)).requestFocus();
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
    f.intercept = null;
    await t.runAsync(() async {
      await t.tap(query);
      await Future<void>.delayed(Duration.zero);
    });
    await t.pumpAndSettle();
    expect(find.textContaining('错误码'), findsNothing);
    final confirm = find.text('确认绑定');
    await t.ensureVisible(confirm);
    await t.pumpAndSettle();
    await t.tap(confirm);
    await t.pumpAndSettle();
    final link = f.accounts.state.links.single;
    expect(link.matched, isTrue);
    expect(link.remote.remoteId, pkg);
    expect(f.calls('push'), isEmpty);
  });
}
