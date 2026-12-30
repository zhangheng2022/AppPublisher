import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/ui/features/accounts/accounts_view_model.dart';
import 'package:app_publisher/data/repositories/packages/package_repository.dart';
import 'package:app_publisher/ui/features/packages/library_view_model.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// Keep navigation tests away from the user's persistent library.
ProviderScope demoApp() => ProviderScope(
  overrides: [
    localRepositories.overrideWith((_) => throw StateError('未连接本地库')),
    queueProvider.overrideWithValue(null),
    accountsProvider.overrideWithBuild(
      (_, _) => (data: const Accounts([], []), busy: false, error: null),
    ),
    libraryProvider.overrideWithBuild(
      (_, _) => (
        library: const Library({}, [], (mode: CleanupMode.manual, limit: 3)),
        batch: const <ImportItem>[],
        busy: false,
        message: null,
      ),
    ),
  ],
  child: const AppPublisher(),
);
