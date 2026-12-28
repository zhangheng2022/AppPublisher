import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/account_repository.dart';
import '../data/repositories/package_repository.dart';
import '../data/repositories/release_queue.dart';
import '../data/services/credential_vault.dart';
import '../data/services/package_store.dart';
import '../data/services/stores/store_client.dart';

typedef LocalRepositories = ({
  PackageRepository packages,
  AccountRepository accounts,
});

// Both repositories use the same exclusive library lock and SQLite connection.
final localRepositories = FutureProvider<LocalRepositories>((ref) async {
  final dir = await libraryDirectory();
  if (!ref.mounted) throw StateError('Closed');
  final store = PackageStore.open(dir);
  try {
    final packages = PackageRepository(store);
    final vault = DeviceVault(dir);
    store.live = StoreAccess(store.accounts, vault);
    final accounts = AccountRepository(store.accounts, vault, live: store.live);
    if (store.accounts.cleanup.isNotEmpty) await accounts.retryCleanup();
    if (!ref.mounted) throw StateError('Closed');
    ref.onDispose(packages.close);
    return (packages: packages, accounts: accounts);
  } catch (_) {
    store.close();
    rethrow;
  }
}, retry: (_, _) => null);

final queueProvider = Provider<ReleaseQueue?>(
  (ref) => ref.watch(localRepositories).value?.packages.queue,
);
