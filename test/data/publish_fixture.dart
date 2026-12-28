import 'dart:io';
import 'dart:isolate';

import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/packages.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/repositories/account_repository.dart';
import 'package:app_publisher/data/repositories/package_repository.dart';
import 'package:app_publisher/data/repositories/publish_repository.dart';
import 'package:app_publisher/data/services/package_reader.dart';
import 'package:app_publisher/data/services/package_store.dart';

import 'account_fixtures.dart';
import 'fixtures.dart';

class PublishFixture {
  final root = Directory.systemTemp.createTempSync();
  late PackageStore store;
  late PackageRepository packages;
  late AccountRepository accounts;
  late PublishRepository repo;
  final vault = MemoryVault();
  int reads = 0;
  bool isolateReader = false;

  void open() {
    store = PackageStore.open(root);
    packages = PackageRepository(
      store,
      reader: (path, ext) async {
        reads++;
        if (isolateReader) {
          return _isolated(path, ext);
        }
        return inspectPackage(path, ext, useTools: false);
      },
    );
    accounts = AccountRepository(store.accounts, vault);
    repo = packages.publishing;
  }

  void dispose() {
    packages.close();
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

  Future<DraftTarget> bind(Market market, LocalPackage file) async {
    final id = await accounts.save(alias: '松林科技', market: market, demo: true);
    final account = accounts.state.find(id)!;
    final target = (appId: file.appId!, identity: file.info.identity);
    final response = await accounts.query(account, target, Scenario.unique);
    accounts.confirm(
      account,
      target,
      response.candidates.single,
      evidence: response,
    );
    return DraftTarget.select(
      accounts.state.forAccount(id).single,
      account,
      repo.library,
    );
  }
}

Future<PackageInfo> _isolated(String path, String ext) =>
    Isolate.run(() => inspectPackage(path, ext, useTools: false));
