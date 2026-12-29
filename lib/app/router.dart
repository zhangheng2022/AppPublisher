import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/models/accounts.dart';
import '../ui/features/accounts/account_form.dart';
import '../ui/features/accounts/backup_page.dart';
import '../ui/features/accounts/accounts_page.dart';
import '../ui/features/accounts/bindings_page.dart';
import '../ui/features/accounts/remove_account_page.dart';
import '../ui/features/guide/guide_page.dart';
import '../ui/features/home/home_page.dart';
import '../ui/features/packages/apps_page.dart';
import '../ui/features/packages/manage_app_page.dart';
import '../ui/features/packages/cache_page.dart';
import '../ui/features/publish/publish_page.dart';
import '../ui/features/releases/releases_page.dart';
import '../ui/features/releases/batch_page.dart';
import '../ui/features/releases/queue_settings_page.dart';
import '../ui/publisher_shell.dart';
import '../ui/features/updates/update_page.dart';

// Editors, dialogs and nested routes can hold input outside a repository.
bool canInstallUpdate(GoRouter router) =>
    router.routerDelegate.navigatorKey.currentState != null &&
    !router.canPop() &&
    const {
      '/',
      '/updates',
      '/guide',
      '/releases',
      '/apps',
      '/accounts',
    }.contains(router.routerDelegate.currentConfiguration.uri.path);

final routerProvider = Provider<GoRouter>((ref) {
  int id(GoRouterState state) =>
      int.tryParse(state.pathParameters['id']!) ?? -1;
  final router = GoRouter(
    routes: [
      ShellRoute(
        builder: (_, state, child) =>
            PublisherShell(path: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/updates', builder: (_, _) => const UpdatePage()),
          GoRoute(
            path: Destination.apps.path,
            builder: (_, _) => const HomePage(),
          ),
          GoRoute(path: '/apps', redirect: (_, _) => '/'),
          GoRoute(path: '/apps/new', builder: (_, _) => const AppForm()),
          GoRoute(
            path: '/apps/:id/edit',
            builder: (_, state) => AppForm(appId: id(state)),
          ),
          GoRoute(
            path: '/apps/package/:hash',
            builder: (_, state) => PackagePage(state.pathParameters['hash']!),
          ),
          GoRoute(
            path: '/apps/:id/cache',
            builder: (_, state) => CachePage(id(state)),
          ),
          for (final action in ['merge', 'delete'])
            GoRoute(
              path: '/apps/:id/$action',
              builder: (_, state) =>
                  ManageAppPage(id(state), merging: action == 'merge'),
            ),
          GoRoute(path: '/apps/:id', builder: (_, state) => AppPage(id(state))),
          GoRoute(
            path: '/publish/:id',
            builder: (_, state) =>
                PublishPage(id(state), repair: state.extra == true),
          ),
          GoRoute(
            path: Destination.releases.path,
            builder: (_, _) => const ReleasesPage(),
          ),
          GoRoute(
            path: Destination.accounts.path,
            builder: (_, _) => const AccountsPage(),
          ),
          GoRoute(
            path: '/apps/:id/channels',
            builder: (_, state) => BindingsPage(id(state)),
          ),
          GoRoute(
            path: '/accounts/new/:market',
            builder: (_, state) => AccountForm(
              channel: Market.values
                  .asNameMap()[state.pathParameters['market']],
            ),
          ),
          GoRoute(
            path: '/accounts/import',
            builder: (_, _) => const BackupPage(exporting: false),
          ),
          GoRoute(
            path: '/accounts/export',
            builder: (_, _) => const BackupPage(exporting: true),
          ),
          GoRoute(
            path: '/accounts/:id',
            builder: (_, state) => AccountDetailsPage(id(state)),
          ),
          GoRoute(
            path: '/accounts/:id/edit',
            builder: (_, state) => AccountForm(id: id(state)),
          ),
          GoRoute(
            path: '/accounts/:id/remove',
            builder: (_, state) => RemoveAccountPage(id(state)),
          ),
          GoRoute(
            path: Destination.guide.path,
            builder: (_, _) => const GuidePage(),
          ),
          GoRoute(
            path: '/releases/settings',
            builder: (_, _) => const QueueSettingsPage(),
          ),
          GoRoute(
            path: '/releases/batch/:id',
            builder: (_, state) => BatchPage(id(state)),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
