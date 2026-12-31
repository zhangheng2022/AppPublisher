import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;

import '../../models/accounts.dart';
import '../../models/packages.dart';
import '../../services/credentials/account_backup.dart';
import '../../services/database/account_store.dart';
import '../../services/credentials/credential_vault.dart';

import '../../services/stores/store_client.dart';

part 'account_transfer.dart';

class AccountRepository {
  AccountRepository(this.store, this.vault, {this.live});
  final StoreAccess? live;
  final _proof = Expando<bool>();
  final AccountStore store;
  String readKeyFile(Market market, Uint8List bytes) => switch (market) {
    Market.apple => utf8.decode(bytes).trim(),
    Market.xiaomi => XiaomiStore.readPublicKey(bytes),
    _ => throw const AccountError('该渠道无需密钥文件'),
  };

  void connect(Account a, bool allow) {
    _latest(a, usable: true);
    if (live == null) throw const AccountError('当前不可连接商店');
    store.connect(a, allow);
  }

  final CredentialVault vault;

  final _unavailable = <int>{};
  Accounts get state => store.snapshot(_unavailable);

  Future<void> initialize() async {
    await retryCleanup();
    final accounts = state;
    for (final entry in store.credentials.entries) {
      try {
        await _readFields(accounts.find(entry.key)!, entry.value);
        _unavailable.remove(entry.key);
      } catch (_) {
        _unavailable.add(entry.key);
      }
    }
  }

  Future<Map<String, String>> _readFields(Account account, String key) async {
    final saved = jsonDecode((await vault.read(key))!) as Map<String, dynamic>;
    if (saved['reference'] != key || saved['market'] != account.market.name) {
      throw const AccountError('凭证与账号不匹配');
    }
    final fields = Map<String, String>.from(saved['fields'] as Map);
    account.market.validate(fields, account.personal);
    if (account.scope != null && fields['应用 app_id']?.trim() != account.scope) {
      throw const AccountError('凭证与应用不匹配');
    }
    return fields;
  }

  final _writing = <String>{};
  Future<String> _stage(Market market, Map<String, String> fields) async {
    final random = Random.secure();
    final key =
        'ap_${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
    store.schedule(key);
    _writing.add(key);
    try {
      final data = jsonEncode({
        'reference': key,
        'market': market.name,
        'fields': fields,
      });
      await vault.write(key, data);
      if (await vault.read(key) != data) throw const AccountError('无法读回凭证');
      return key;
    } catch (_) {
      _writing.remove(key);
      await retryCleanup();
      throw const AccountError('系统凭证保存失败，原配置未更改，请检查系统权限');
    }
  }

  Future<void> retryCleanup() async {
    for (final key in store.cleanup) {
      if (_writing.contains(key) ||
          !RegExp(r'^ap_[0-9a-f]{32}$').hasMatch(key) ||
          store.credentials.containsValue(key)) {
        continue;
      }
      try {
        await vault.delete(key);
        if (await vault.read(key) == null) store.cleared(key);
      } catch (_) {
        // A durable cleanup entry lets us retry without replaying a migration.
      }
    }
  }

  Account _latest(Account account, {bool usable = false}) {
    final current = state.find(account.id);
    if (current == null ||
        current.revision != account.revision ||
        current.deleting ||
        usable && !current.usable) {
      throw const AccountError('账号已变更或不可用，请重新选择');
    }
    return current;
  }

  Future<int> save({
    Account? old,
    required String alias,
    required Market market,

    bool personal = false,
    Map<String, String>? fields,
  }) async {
    alias = checkedAlias(alias);
    if (personal && market != Market.apple) throw const AccountError('账号类型不匹配');
    if (old != null) {
      _latest(old);
      if (old.market != market) throw const AccountError('不能更改账号渠道');
      if (old.personal != personal && fields == null) {
        throw const AccountError('切换密钥类型需更换凭证');
      }
    }
    if (fields == null && old == null) {
      throw const AccountError('缺少账号凭证');
    }
    String? key;
    var scope = old?.scope;
    if (fields != null) {
      market.validate(fields, personal);
      if (market == Market.tencent) {
        scope = fields['应用 app_id']!.trim();
        if (old != null && old.scope != scope) {
          throw const AccountError('应用 ID 已变化，请另建应用宝账号配置');
        }
      }
      key = await _stage(market, fields);
    }
    try {
      if (old != null) _latest(old);
      final id = store.transaction(
        () => store.saveInTransaction(
          old: old,
          market: market,
          alias: alias,
          personal: personal,
          scope: scope,
          key: key,
        ),
      );
      if (key != null) _unavailable.remove(id);
      return id;
    } finally {
      if (key != null) {
        _writing.remove(key);
        await retryCleanup();
      }
    }
  }

  void toggle(Account account) {
    _latest(account);
    store.enable(account.id, !account.enabled);
  }

  Future<Lookup> query(
    Account account,
    AppTarget target, {
    String? remote,
  }) async {
    final current = _latest(account, usable: true);
    if (current.online &&
        live != null &&
        store.owns(target) &&
        current.market.platform == target.identity.platform) {
      try {
        final info = await live!.lookup(
          current,
          target.identity.identifier,
          remote: remote,
        );
        _latest(current, usable: true);
        final result = Lookup(
          current,
          target,
          List.unmodifiable([info.app]),
          version: info.onlineVersion,
          build: info.onlineBuild,
          issue: info.block,
          defaults: Map.unmodifiable(info.defaults),
          translations: Map.unmodifiable(info.translations),
          language: value(info.data['language']),
        );
        _proof[result] = true;
        return result;
      } on StoreFailure catch (e) {
        throw AccountError(e.message);
      }
    }
    throw const AccountError('请在渠道配置中确认账号并核验应用');
  }

  // Only an explicit selection may authorize new accounts or change a binding.
  Future<({Map<Channel, String> errors, Map<Channel, Lookup> results})> verify(
    int appId,
    Map<Channel, Account> selection, {
    required bool authorize,
  }) async {
    if (selection.isEmpty) throw const AccountError('请至少选择一个渠道');
    final before = state;
    final errors = <Channel, String>{};
    final results = <Channel, Lookup>{};
    final authorized = <int, Account>{};
    for (final MapEntry(key: key, value: a) in selection.entries) {
      final target = (appId: appId, identity: key.identity);
      final old = before.current(target, key.market);
      try {
        if (key.market != a.market ||
            key.identity.platform != a.market.platform ||
            !store.owns(target)) {
          throw const AccountError('请核对渠道和应用标识');
        }
        var current = authorized[a.id] ?? _latest(a, usable: true);
        if (!authorize &&
            (!current.online ||
                old?.accountId != current.id ||
                old?.matched != true)) {
          throw const AccountError('请选择账号后确认并核验');
        }
        if (!current.online) {
          connect(current, true);
          current = authorized[a.id] = state.find(a.id)!;
        }
        final same = old?.accountId == a.id;
        final known = same && old!.remote.remoteId.isNotEmpty
            ? old.remote.remoteId
            : null;
        final lookup = await query(current, target, remote: known);
        final remote = lookup.candidates.single;
        _validate(current, target, remote);
        if (known != null && remote.remoteId != known) {
          throw const AccountError('商店应用 ID 已变化，请核对原绑定');
        }
        results[key] = lookup;
      } on AccountError catch (e) {
        errors[key] = e.message;
      }
    }
    if (errors.isNotEmpty) return (errors: errors, results: results);
    store.transaction(() {
      final latest = state;
      for (final key in selection.keys) {
        final evidence = results[key]!;
        final a = evidence.account;
        final target = evidence.target;
        final remote = evidence.candidates.single;
        _validate(a, target, remote);
        final old = before.current(target, a.market);
        if (latest.current(target, a.market)?.id != old?.id) {
          throw const AccountError('绑定已变化，请重新核验');
        }
        if (old != null &&
            old.matched &&
            old.accountId == a.id &&
            old.remote.remoteId == remote.remoteId) {
          continue;
        }
        store.bind(a, target, remote, true, replace: old?.id);
      }
    });
    return (errors: errors, results: results);
  }

  void _validate(Account account, AppTarget target, StoreApp app) {
    _latest(account, usable: true);
    if (!store.owns(target) ||
        account.market.platform != target.identity.platform ||
        app.identifier != target.identity.identifier) {
      throw const AccountError('平台、应用归属或包标识冲突');
    }
    validateRemote(account.market, account.scope, app);
  }

  void confirm(
    Account account,
    AppTarget target,
    StoreApp app, {
    Lookup? evidence,
    int? replace,
  }) {
    _validate(account, target, app);
    if (evidence != null &&
        (!account.online ||
            _proof[evidence] != true ||
            !evidence.candidates.contains(app) ||
            evidence.account.id != account.id ||
            evidence.account.revision != account.revision ||
            evidence.target != target)) {
      throw const AccountError('查询结果无效，请重新匹配');
    }
    final current = state.current(target, account.market);
    if (current?.id != replace) throw const AccountError('已有绑定发生变化，请重新核对');
    store.transaction(
      () => store.bind(
        account,
        target,
        app,
        evidence?.candidates.contains(app) ?? false,
        replace: replace,
      ),
    );
  }

  void unlink(AppLink link) {
    if (!state.forAccount(link.accountId).any((e) => e.id == link.id)) {
      throw const AccountError('绑定已改变');
    }
    store.removeLink(link.id);
  }

  void _checkPlan(Account source, List<Migration> changes) {
    _latest(source);
    final existing = {
      for (final link in state.forAccount(source.id)) link.id: link,
    };
    final ids = changes.map((e) => e.link.id).toSet();
    if (ids.length != changes.length ||
        existing.length != ids.length ||
        changes.any(
          (c) =>
              c.link.accountId != source.id ||
              existing[c.link.id]?.target != c.link.target,
        )) {
      throw const AccountError('请处理全部绑定并重新预览');
    }
    for (final change in changes) {
      final dest = change.destination;
      if (dest == null) continue;
      if (!source.accepts(dest)) throw const AccountError('只能迁移到同一渠道的可用账号');
      _validate(dest, change.link.target, change.link.remote);
    }
  }

  Future<List<Migration>> preview(
    Account source,
    List<Migration> changes,
  ) async {
    _checkPlan(source, changes);
    return changes;
  }

  Future<void> remove(Account source, List<Migration> reviewed) async {
    store.transaction(() {
      _checkPlan(source, reviewed);
      for (final change in reviewed) {
        final link = change.link;
        final dest = change.destination;
        if (dest == null) {
          store.removeLink(link.id);
        } else {
          store.bind(dest, link.target, link.remote, false, replace: link.id);
        }
      }
      store.retire(source);
    });
    await retryCleanup();
  }
}
