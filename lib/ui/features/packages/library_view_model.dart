import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/packages.dart';
import '../../../data/repositories/packages/package_repository.dart';
import '../../../data/services/packages/package_reader.dart';
import '../../../app/local_repositories.dart';
import '../accounts/accounts_view_model.dart';
import '../publish/publish_view_model.dart';

final libraryProvider = AsyncNotifierProvider<LibraryViewModel, LibraryState>(
  LibraryViewModel.new,
  retry: (_, _) => null,
);

class LibraryViewModel extends AsyncNotifier<LibraryState> {
  late PackageRepository _repo;
  bool choosing = false;
  @override
  Future<LibraryState> build() async {
    final repo = (await ref.watch(localRepositories.future)).packages;
    if (!ref.mounted) {
      throw StateError('Closed');
    }
    _repo = repo;
    repo.changed = () => state = AsyncData(repo.state);
    ref.onDispose(() => repo.changed = null);
    return repo.state;
  }

  void _error(Object error) {
    if (!ref.mounted) return;
    final s = _repo.state;
    state = AsyncData((
      library: s.library,
      batch: s.batch,
      busy: s.busy,
      message: error is ImportFailure ? error.message : '操作失败，请检查文件访问权限和存储空间',
    ));
  }

  Future<void> choose(int preferred, Identity expected) async {
    if (choosing) return;
    choosing = true;
    try {
      final files = await openFiles(
        acceptedTypeGroups: [
          XTypeGroup(
            label: '安装包',
            extensions: [expected.platform == 'iOS' ? 'ipa' : 'apk'],
          ),
        ],
      );
      if (ref.mounted) {
        await _repo.importFiles(
          files.map((f) => f.path).toList(),
          preferred: preferred,
          expected: expected,
        );
      }
    } catch (e) {
      _error(e);
    } finally {
      choosing = false;
    }
  }

  Future<void> download(
    String url,
    String digest,
    int app,
    Identity target,
  ) async {
    try {
      await _repo.importUrl(url, app, target, digest: digest);
    } catch (e) {
      _error(e);
    }
  }

  Future<void> drop(
    List<DropItem> files,
    int preferred,
    Identity expected,
  ) async {
    final scopes = <Uint8List>[];
    try {
      for (final file in files) {
        final bookmark = file.extraAppleBookmark;
        if (bookmark != null &&
            await DesktopDrop.instance.startAccessingSecurityScopedResource(
              bookmark: bookmark,
            )) {
          scopes.add(bookmark);
        }
      }
      if (ref.mounted) {
        await _repo.importFiles(
          files.map((f) => f.path).toList(),
          preferred: preferred,
          expected: expected,
        );
      }
    } catch (e) {
      _error(e);
    } finally {
      for (final bookmark in scopes) {
        await DesktopDrop.instance.stopAccessingSecurityScopedResource(
          bookmark: bookmark,
        );
      }
    }
  }

  Future<void> retry(int i) async {
    try {
      await _repo.retry(i);
    } catch (e) {
      _error(e);
    }
  }

  void cancel() => _repo.cancel();
  Identity? get batchIdentity => _repo.batchIdentity;
  int? get batchTarget => _repo.batchTarget;
  int? suggested(String hash) => _repo.suggested(hash);
  int? owner(Identity id) => _repo.owner(id);
  void Function() retain(String hash) => _repo.retain(hash);
  Set<String> get protected => _repo.protected;
  Set<int> get draftIds =>
      ref.read(localRepositories).requireValue.publishing.draftIds;
  bool hasDraft(int id) =>
      ref.read(localRepositories).requireValue.publishing.has(id);
  List<LocalPackage> preview(Policy policy) => _repo.preview(policy);

  bool _apply(void Function() action) {
    try {
      action();
      return true;
    } catch (e) {
      _error(e);
      return false;
    }
  }

  int saveApp(String name, List<Identity> additions, {int? appId}) =>
      _repo.saveApp(name, additions, appId: appId);

  bool removeIdentity(int app, Identity id) =>
      _apply(() => retireApp(app, remove: id));

  bool deletePackage(String hash) => _apply(() => _repo.deletePackage(hash));

  void retireApp(int source, {Identity? remove}) {
    if (ref.read(accountsProvider).value?.busy != false ||
        ref
            .read(openDrafts)
            .any((vm) => vm.appId == source && (vm.busy || vm.unsaved))) {
      throw const ImportFailure('请等待账号核验、预检或草稿保存完成后重试');
    }
    _repo.retireApp(source, remove: remove);
    ref.invalidate(publishProvider(source));
    ref.invalidate(accountsProvider);
  }

  bool confirm(String hash, {int? appId, String? name}) =>
      _apply(() => _repo.confirm(hash, appId: appId, name: name));
  int? clean(Set<String> hashes, {Policy? policy}) {
    int? freed;
    _apply(() {
      freed = policy == null
          ? _repo.clean(hashes)
          : _repo.savePolicy(policy, hashes);
    });
    return freed;
  }
}
