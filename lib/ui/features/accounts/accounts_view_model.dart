import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/accounts.dart';
import '../../../data/repositories/accounts/account_repository.dart';
import '../../../app/local_repositories.dart';

typedef AccountState = ({Accounts data, bool busy, String? error});
final accountsProvider = AsyncNotifierProvider<AccountsViewModel, AccountState>(
  AccountsViewModel.new,
  retry: (_, _) => null,
);

class AccountsViewModel extends AsyncNotifier<AccountState> {
  late AccountRepository _repo;
  int _lookups = 0;
  bool get lookingUp => _lookups > 0;
  Future<T> _track<T>(Future<T> Function() action) async {
    _lookups++;
    try {
      return await action();
    } finally {
      _lookups--;
    }
  }

  @override
  Future<AccountState> build() async {
    _repo = (await ref.watch(localRepositories.future)).accounts;
    await _repo.initialize();
    return (data: _repo.state, busy: false, error: null);
  }

  Future<bool> _change(FutureOr<void> Function() action) async {
    final current = state.requireValue;
    if (current.busy) return false;
    state = AsyncData((data: current.data, busy: true, error: null));
    String? error;
    try {
      await action();
    } catch (e) {
      error = e is AccountError ? e.message : '操作未完成，请检查本地库和凭证权限后重试';
    }
    if (ref.mounted) {
      state = AsyncData((data: _repo.state, busy: false, error: error));
    }
    return error == null;
  }

  Future<XFile?> pickKeyFile(Market market) => openFile(
    acceptedTypeGroups: [
      if (market == Market.xiaomi)
        const XTypeGroup(
          label: '小米平台公钥',
          extensions: ['cer', 'pem', 'crt', 'der', 'pub', 'key', 'txt'],
        )
      else
        const XTypeGroup(label: 'Apple API 私钥', extensions: ['p8']),
    ],
  );

  Future<String?> selectKey(Market market) => _track(() async {
    final file = await pickKeyFile(market);
    if (file == null) return null;
    if (await file.length() > 65536) throw const AccountError('密钥文件过大');
    return _repo.readKeyFile(market, await file.readAsBytes());
  });

  Future<bool> save({
    Account? old,
    required Market market,
    required String alias,
    required bool personal,
    Map<String, String>? fields,
  }) => _change(() async {
    await _repo.save(
      old: old,
      market: market,
      alias: alias,
      personal: personal,
      fields: fields,
    );
  });
  static const _type = XTypeGroup(
    label: 'AppPublisher 账号备份',
    extensions: ['apbackup'],
  );
  Future<XFile?> selectBackup() =>
      _track(() => openFile(acceptedTypeGroups: [_type]));

  Future<String?> exportBackup(String password) => _track(() async {
    final location = await getSaveLocation(
      suggestedName:
          'AppPublisher-${DateTime.now().millisecondsSinceEpoch}.apbackup',
      acceptedTypeGroups: [_type],
    );
    if (location == null) return null;
    final path = location.path;
    await _repo.exportBackup(path, password);
    return path;
  });
  Future<AccountImport> previewBackup(String path, String password) =>
      _track(() => _repo.previewBackup(path, password));
  Future<bool> importBackup(AccountImport plan) =>
      _change(() => _repo.importBackup(plan));
  Future<bool> forget(PendingBinding pending) =>
      _change(() => _repo.forgetBinding(pending));
  Future<bool> restore(PendingBinding p, AppTarget target, Account a) =>
      _change(() => _repo.restoreBinding(p, target, a));

  Future<bool> refresh() => _change(_repo.initialize);
  Future<Lookup?> diagnose(Account account, AppLink link) async {
    Lookup? result;
    await _change(() async {
      result = await _repo.query(
        account,
        link.target,
        remote: link.remote.remoteId,
      );
    });
    return result;
  }

  Future<bool> revoke(Account a) => _change(() => _repo.connect(a, false));
  Future<bool> toggle(Account a) => _change(() => _repo.toggle(a));
  Future<bool> unlink(AppLink link) => _change(() => _repo.unlink(link));
  Future<bool> verify(
    int appId,
    Map<Channel, Account> selection, {
    required bool authorize,
    required Map<Channel, Lookup> results,
    required Map<Channel, String> errors,
  }) => _change(() async {
    final checked = await _repo.verify(appId, selection, authorize: authorize);
    errors.addAll(checked.errors);
    results.addAll(checked.results);
    if (errors.isNotEmpty) throw const AccountError('请修复未通过的渠道或取消选择，再重新核验。');
  });
  Future<List<Migration>> preview(Account a, List<Migration> items) =>
      _track(() => _repo.preview(a, items));
  Future<bool> remove(Account a, List<Migration> items) =>
      _change(() => _repo.remove(a, items));
}
