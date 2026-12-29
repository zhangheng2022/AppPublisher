part of 'account_repository.dart';

class ImportRow {
  ImportRow._(this._source, this.candidates, this._local)
    : alias = _source.alias,
      target = candidates.length == 1 ? candidates.single : null;
  final BackupAccount _source;
  final List<Account> candidates;
  final List<Account> _local;
  Account? target;
  bool skip = false;
  String alias;
  String get original => _source.alias;
  Market get market => _source.market;
  bool get rename =>
      candidates.isEmpty && _local.any((a) => a.alias == original);
  bool get ready =>
      skip ||
      (candidates.isEmpty
          ? !rename ||
                alias.trim().isNotEmpty &&
                    !_local.any((a) => a.alias == alias.trim())
          : candidates.contains(target));
}

enum BindingAction {
  add('待核验'),
  wait('暂存'),
  keep('已有绑定'),
  conflict('冲突，保留本机配置');

  const BindingAction(this.label);
  final String label;
}

typedef BindingChoice = ({
  ImportRow row,
  Identity identity,
  StoreApp app,
  int? owner,
  BindingAction action,
});

class AccountImport {
  AccountImport._(this.rows, this.local, this._owners, this._snapshot);
  final List<ImportRow> rows;
  final Accounts local;
  final Map<Identity, int?> _owners;
  final List<Object> _snapshot;
  bool get ready => rows.isNotEmpty && rows.every((r) => r.ready);

  List<BindingChoice> get bindings {
    final choices = <BindingChoice>[];
    final selected = rows.where((r) => !r.skip && r.ready);
    final seen = <(Market, String)>{};
    final ambiguous = <(Market, String)>{
      for (final row in selected)
        for (final app in row._source.apps)
          if (!seen.add((row.market, app.identifier)))
            (row.market, app.identifier),
    };
    for (final row in selected) {
      for (final app in row._source.apps) {
        final id = (platform: row.market.platform, identifier: app.identifier);
        final owner = _owners[id];
        final current = owner == null
            ? null
            : local.current((appId: owner, identity: id), row.market);
        final pending = local.waiting
            .where(
              (p) =>
                  p.identity == id &&
                  local.find(p.accountId)?.market == row.market,
            )
            .firstOrNull;
        final BindingAction action;
        if (current != null) {
          action =
              current.accountId == row.target?.id &&
                  current.remote.remoteId == app.remoteId
              ? BindingAction.keep
              : BindingAction.conflict;
        } else if (ambiguous.contains((row.market, app.identifier)) ||
            pending != null &&
                (pending.accountId != row.target?.id ||
                    pending.remote.remoteId != app.remoteId ||
                    pending.changed)) {
          action = BindingAction.conflict;
        } else if (owner == null ||
            !(row.target?.usable ?? row._source.enabled)) {
          action = pending == null ? BindingAction.wait : BindingAction.keep;
        } else {
          action = BindingAction.add;
        }
        choices.add((
          row: row,
          identity: id,
          app: app,
          owner: owner,
          action: action,
        ));
      }
    }
    return choices;
  }
}

extension AccountTransfer on AccountRepository {
  List<Object> _stamp(Accounts data) => [
    for (final a in data.accounts) (a.id, a.revision, a.available, a.deleting),
    for (final l in data.links)
      (l.id, l.accountId, l.target, l.remote, l.matched),
    ...data.waiting,
  ];

  void _checkSnapshot(List<Object> stamp) {
    if (!listEquals(stamp, _stamp(state))) {
      throw const AccountError('本机账号或绑定已变化，请重新操作');
    }
  }

  Future<Map<String, String>> _fields(Account account, String key) async {
    try {
      return await _readFields(account, key);
    } catch (_) {
      throw AccountError(
        '无法读取 ${account.market.label} · ${account.display} 的凭证，请检查后重试',
      );
    }
  }

  Future<void> exportBackup(String path, String password) async {
    final local = state;
    final stamp = _stamp(local);
    final copies = <BackupAccount>[];
    for (final entry in store.credentials.entries) {
      final a = local.find(entry.key)!;
      final fields = await _fields(a, entry.value);
      final apps = local.forAccount(a.id).map((l) => l.remote).toList();
      for (final pending in local.waiting.where((p) => p.accountId == a.id)) {
        if (pending.changed) throw AccountError('${a.display} 凭证已更换，请先核对待恢复绑定');
        apps.add(pending.remote);
      }
      copies.add(
        BackupAccount(a.market, a.alias, a.personal, a.enabled, fields, apps),
      );
    }
    final data = await AccountBackup.encode(copies, password);
    _checkSnapshot(stamp);
    await AccountBackup.write(path, data);
  }

  Future<AccountImport> previewBackup(String path, String password) async {
    final source = await AccountBackup.read(path, password);
    final local = state;
    final stamp = _stamp(local);
    final keys = store.credentials;
    final matches = <int, List<BackupAccount>>{};
    for (final a in local.accounts.where((a) => !a.deleting)) {
      final possible = source.where(
        (s) => s.market == a.market && s.personal == a.personal,
      );
      if (possible.isEmpty || !a.available) continue;
      final fields = await _fields(a, keys[a.id]!);
      matches[a.id] = possible
          .where((s) => mapEquals(s.fields, fields))
          .toList();
    }
    _checkSnapshot(stamp);
    final rows = <ImportRow>[];
    final owners = <Identity, int?>{};
    for (final s in source) {
      final group = local.accounts
          .where((a) => a.market == s.market && !a.deleting)
          .toList();
      rows.add(
        ImportRow._(
          s,
          group.where((a) => matches[a.id]?.contains(s) ?? false).toList(),
          group,
        ),
      );
      for (final app in s.apps) {
        final id = (platform: s.market.platform, identifier: app.identifier);
        owners[id] = store.owner(id);
      }
    }
    return AccountImport._(rows, local, owners, stamp);
  }

  Future<void> importBackup(AccountImport plan) async {
    if (!plan.ready) throw const AccountError('请先处理账号冲突');
    _checkSnapshot(plan._snapshot);
    final rows = plan.rows.where((r) => !r.skip).toList();
    final bindings = plan.bindings;
    final targets = {for (final row in rows) row: row.target};
    final aliases = {for (final row in rows) row: checkedAlias(row.alias)};
    final keys = <ImportRow, String>{};
    final existing = store.credentials;
    try {
      for (final row in rows) {
        final a = targets[row];
        if (a == null) {
          keys[row] = await _stage(row.market, row._source.fields);
        } else if (!mapEquals(
          await _fields(a, existing[a.id]!),
          row._source.fields,
        )) {
          throw const AccountError('凭证已变化，请重新预览');
        }
      }
      store.transaction(() {
        _checkSnapshot(plan._snapshot);
        if (plan._owners.entries.any((e) => store.owner(e.key) != e.value)) {
          throw const AccountError('应用归属已变化，请重新预览');
        }
        final ids = <ImportRow, int>{};
        for (final row in rows) {
          final s = row._source;
          ids[row] =
              targets[row]?.id ??
              store.saveInTransaction(
                old: null,
                market: s.market,
                alias: aliases[row]!,
                personal: s.personal,
                scope: s.scope,
                key: keys[row]!,
                enabled: s.enabled,
              );
        }
        final accounts = state;
        for (final link in bindings) {
          final id = ids[link.row]!;
          if (link.action == BindingAction.wait) {
            store.deferBinding(id, link.identity, link.app);
          } else if (link.action == BindingAction.add) {
            final a = accounts.find(id)!;
            final target = (appId: link.owner!, identity: link.identity);
            if (!a.usable) throw const AccountError('账号不可用，请重新预览');
            validateRemote(a.market, a.scope, link.app);
            store.bind(a, target, link.app, false);
          }
        }
      });
    } finally {
      _writing.removeAll(keys.values);
      if (keys.isNotEmpty) await retryCleanup();
    }
  }

  void forgetBinding(PendingBinding pending) {
    store.transaction(() {
      if (!state.waiting.contains(pending)) {
        throw const AccountError('待恢复绑定已变化，请重新核对');
      }
      store.forgetBinding(pending.accountId, pending.identity);
    });
  }

  Future<void> restoreBinding(
    PendingBinding pending,
    AppTarget target,
    Account account,
  ) async {
    _latest(account, usable: true);
    final key = store.credentials[account.id]!;
    await _fields(account, key);
    store.transaction(() {
      if (!state.waiting.contains(pending) ||
          pending.identity != target.identity ||
          account.id != pending.accountId ||
          store.credentials[account.id] != key) {
        throw const AccountError('待恢复绑定已变化，请重新核对');
      }
      _validate(account, target, pending.remote);
      final current = state.current(target, account.market);
      if (current == null) {
        store.bind(account, target, pending.remote, false);
        return;
      } else if (current.accountId != account.id ||
          current.remote.remoteId != pending.remote.remoteId) {
        throw const AccountError('已有其他绑定，已保留本机配置');
      }
      store.forgetBinding(account.id, target.identity);
    });
  }
}
