import 'dart:io';
import 'dart:isolate';

import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/repositories/accounts/account_repository.dart';
import 'package:app_publisher/data/repositories/packages/package_repository.dart';
import 'package:app_publisher/data/repositories/publishing/publish_repository.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';

import 'account_fixtures.dart';
import 'package_fixtures.dart';

class PublishFixture {
  final root = Directory.systemTemp.createTempSync();
  late PackageStore store;
  late LocalRepositories local;
  PackageRepository get packages => local.packages;
  AccountRepository get accounts => local.accounts;
  PublishRepository get repo => local.publishing;
  final vault = MemoryVault();
  int reads = 0;
  bool isolateReader = false;

  StoreAccess? createAccess() => null;

  void open() {
    store = PackageStore.open(root);
    local = LocalRepositories(
      store,
      vault,
      live: createAccess(),
      reader: (path, ext) async {
        reads++;
        if (isolateReader) {
          return _isolated(path, ext);
        }
        return inspectPackage(path, ext, useTools: false);
      },
    );
  }

  Future<void> dispose() async {
    await local.close();
    root.deleteSync(recursive: true);
  }

  Future<LocalPackage> add(
    String file,
    Map<String, List<int>> entries, {
    int? appId,
  }) async {
    final source = zip('${root.path}/$file', entries);
    await packages.importFiles([source.path]);
    final hash = packages.state.batch.single.hash!;
    if (repo.library.find(hash)!.appId == null) {
      packages.confirm(hash, appId: appId, name: '松林笔记');
    }
    return repo.library.find(hash)!;
  }
}

Future<PackageInfo> _isolated(String path, String ext) =>
    Isolate.run(() => inspectPackage(path, ext, useTools: false));
