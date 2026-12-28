import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/ui/local_repositories.dart';
import 'package:app_publisher/ui/publisher_shell.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/fixtures.dart';
import '../data/publish_fixture.dart';

void main() {
  late PublishFixture f;
  late String hash;

  setUp(() async {
    f = PublishFixture()..open();
    final file = await f.add('pine.apk', apk());
    hash = file.hash;
    final draft = f.repo.read(1);
    draft.rows.add(await f.bind(Market.huawei, file));
    f.repo.save(draft);
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptPartial: true,
      acceptVersion: true,
    );
  });
  tearDown(() => f.dispose());

  for (final narrow in [true, false]) {
    testWidgets('${narrow ? "深色窄窗" : "浅色宽窗"}下导航和各页标题可见', (tester) async {
      final dispatcher = tester.platformDispatcher;
      dispatcher.platformBrightnessTestValue = narrow
          ? Brightness.dark
          : Brightness.light;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      await tester.binding.setSurfaceSize(
        narrow ? const Size(320, 380) : const Size(1200, 720),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer.test(
        overrides: [
          localRepositories.overrideWith(
            (_) => (packages: f.packages, accounts: f.accounts),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const AppPublisher(),
        ),
      );
      await tester.pumpAndSettle();
      final logo = find.image(const AssetImage('assets/logo.png'));
      expect(logo, narrow ? findsNothing : findsOneWidget);
      if (!narrow) {
        expect(tester.getSize(logo), const Size.square(32));
      }
      final router = container.read(routerProvider);
      for (final path in [
        '/',
        '/apps',
        '/apps/1',
        '/apps/package/$hash',
        '/apps/1/cache',
        '/apps/1/channels',
        '/accounts',
        '/accounts/new/apple',
        '/accounts/1',
        '/accounts/1/edit',
        '/accounts/1/remove',
        '/guide',
        '/samples',
        '/releases/pine',
        '/releases',
        '/releases/settings',
        '/releases/batch/1',
        '/publish/1',
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
        final page = find.byType(PublisherPage);
        final title = tester.widget<PublisherPage>(page).title;
        expect(
          find
              .descendant(of: page, matching: find.text(title))
              .first
              .hitTestable(),
          findsOneWidget,
          reason: path,
        );
        final nav = [
          for (final d in Destination.values)
            tester.getCenter(
              find.text(narrow ? d.shortLabel : d.label).first.hitTestable(),
            ),
        ];
        if (narrow) {
          expect(nav.map((p) => p.dy).toSet(), hasLength(1), reason: path);
        }
        if (path == '/apps/package/$hash') {
          expect(find.text('所属应用'), findsOneWidget);
        }
        if (path == '/releases/batch/1') expect(title, contains('#1'));
      }
    });
  }
}
