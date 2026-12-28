import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/packages.dart';
import '../data/repositories/accounts/account_repository.dart';
import '../data/repositories/packages/package_repository.dart';
import '../data/repositories/publishing/publish_repository.dart';
import '../data/repositories/releases/release_queue.dart';
import '../data/services/credentials/credential_vault.dart';
import '../data/services/packages/package_reader.dart';
import '../data/services/database/package_store.dart';
import '../data/services/stores/store_client.dart';

class LocalRepositories {
  LocalRepositories(
    this._store,
    CredentialVault vault, {
    Future<PackageInfo> Function(String, String) reader = readPackage,
  }) : accounts = AccountRepository(_store.accounts, vault, live: _store.live),
       packages = PackageRepository(_store, reader: reader),
       publishing = PublishRepository(_store, reader),
       queue = ReleaseQueue(_store);

  static Future<LocalRepositories> open(Directory dir) async {
    final store = PackageStore.open(dir);
    LocalRepositories? local;
    try {
      final vault = DeviceVault(dir);
      store.live = StoreAccess(store.accounts, vault);
      local = LocalRepositories(store, vault);
      if (store.accounts.cleanup.isNotEmpty) {
        await local.accounts.retryCleanup();
      }
      return local;
    } catch (_) {
      if (local == null) {
        store.close();
      } else {
        await local.close();
      }
      rethrow;
    }
  }

  final PackageStore _store;
  final AccountRepository accounts;
  final PackageRepository packages;
  final PublishRepository publishing;
  final ReleaseQueue queue;
  Future<void>? _closing;

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    queue.close();
    final pending = packages.stop();
    if (pending != null) await pending;
    _store.close();
  }
}

final localRepositories = FutureProvider<LocalRepositories>((ref) async {
  final dir = await libraryDirectory();
  if (!ref.mounted) throw StateError('Closed');
  final local = await LocalRepositories.open(dir);
  if (!ref.mounted) {
    await local.close();
    throw StateError('Closed');
  }
  ref.onDispose(local.close);
  return local;
}, retry: (_, _) => null);

final queueProvider = Provider<ReleaseQueue?>(
  (ref) => ref.watch(localRepositories).value?.queue,
);
