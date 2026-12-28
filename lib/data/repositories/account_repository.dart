import 'dart:convert';
import 'dart:math';

import '../accounts.dart';
import '../services/account_store.dart';
import '../services/credential_vault.dart';
import '../services/offline_catalog.dart';
import '../services/stores/store_client.dart';

class AccountRepository {
  AccountRepository(
    this.store,
    this.vault, {
    this.lookup = offlineLookup,
    this.live,
  });
  final StoreAccess? live;
  final _proof = Expando<bool>();
  final AccountStore store;
  void connect(Account a, bool allow) {
    _latest(a, usable: true);
    if (a.demo || live == null) throw const AccountError('当前不可连接商店');
    store.connect(a, allow);
  }

  final CredentialVault vault;
  final Future<Lookup> Function(Account, AppTarget, Scenario) lookup;
  final _unavailable = <int>{};
  Accounts get state => store.snapshot(_unavailable);

  Future<void> initialize() async {
    await retryCleanup();
    final accounts = state;
    for (final entry in store.credentials.entries) {
      try {
        final data = await vault.read(entry.value);
        final account = accounts.find(entry.key)!;
        final saved = jsonDecode(data!) as Map<String, dynamic>;
        if (saved['reference'] != entry.value ||
            saved['market'] != account.market.name) {
          throw const AccountError('凭证与账号不匹配');
        }
        final fields = Map<String, String>.from(
          saved['fields'] as Map<String, dynamic>,
        );
        account.market.validate(fields, account.personal);
        if (account.scope != null &&
            fields['应用 app_id']?.trim() != account.scope) {
          throw const AccountError('凭证与应用不匹配');
        }
        _unavailable.remove(entry.key);
      } catch (_) {
        _unavailable.add(entry.key);
      }
    }
  }

  Future<void> retryCleanup() async {
    for (final key in store.cleanup) {
      if (!RegExp(r'^ap_[0-9a-f]{32}$').hasMatch(key) ||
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
    required bool demo,
    bool personal = false,
    Map<String, String>? fields,
  }) async {
    alias = alias.trim();
    if (alias.isEmpty ||
        alias.length > 60 ||
        alias.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const AccountError('请输入 1 至 60 个字符的账号别名');
    }
    if (personal && market != Market.apple) throw const AccountError('账号类型不匹配');
    if (old != null) {
      _latest(old);
      if (old.market != market ||
          old.demo != demo ||
          old.personal != personal) {
        throw const AccountError('请新建另一个渠道或环境的账号');
      }
    }
    if (demo && fields != null) throw const AccountError('模拟账号不接收凭证');
    if (!demo && fields == null && old == null) {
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
      final random = Random.secure();
      key =
          'ap_${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      // Until the database commits the reference, a crash leaves an orphan
      // which is safe to remove on the next launch.
      store.schedule(key);
      try {
        final data = jsonEncode({
          'reference': key,
          'market': market.name,
          'fields': fields,
        });
        await vault.write(key, data);
        if (await vault.read(key) != data) throw const AccountError('无法读回凭证');
      } catch (_) {
        await retryCleanup();
        throw const AccountError('系统凭证保存失败，原配置未更改，请检查系统权限');
      }
    }
    if (old != null) _latest(old);
    final id = store.save(
      old: old,
      market: market,
      alias: alias,
      demo: demo,
      personal: personal,
      scope: scope,
      key: key,
    );
    if (key != null) {
      _unavailable.remove(id);
      await retryCleanup();
    }
    return id;
  }

  void toggle(Account account) {
    _latest(account);
    store.enable(account.id, !account.enabled);
  }

  Future<Lookup> query(
    Account account,
    AppTarget target,
    Scenario scenario, {
    String? remote,
  }) async {
    final current = _latest(account, usable: true);
    if (current.online &&
        !current.demo &&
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
          Scenario.unique,
          List.unmodifiable([info.app]),
        );
        _proof[result] = true;
        return result;
      } on StoreFailure catch (e) {
        throw AccountError(e.message);
      }
    }
    if (!account.demo ||
        !store.owns(target) ||
        account.market.platform != target.identity.platform) {
      throw const AccountError('仅允许为已确认的标识运行离线模拟');
    }
    final result = await lookup(account, target, scenario);
    _latest(account, usable: true);
    return result;
  }

  void _validate(Account account, AppTarget target, StoreApp app) {
    _latest(account, usable: true);
    if (!store.owns(target) ||
        account.market.platform != target.identity.platform ||
        app.identifier != target.identity.identifier) {
      throw const AccountError('平台、应用归属或包标识冲突');
    }
    if (app.name.trim().isEmpty ||
        app.name.length > 160 ||
        app.remoteId.length > 512 ||
        account.market.needsId && app.remoteId.trim().isEmpty) {
      throw const AccountError('请填写商店应用名称和必要的应用 ID');
    }
    if (account.scope != null && account.scope != app.remoteId) {
      throw const AccountError('应用宝凭证与目标应用 ID 不一致');
    }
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
        (!account.demo &&
                (!account.online ||
                    _proof[evidence] != true ||
                    !evidence.candidates.contains(app)) ||
            evidence.blocked ||
            evidence.account.id != account.id ||
            evidence.account.revision != account.revision ||
            evidence.target != target ||
            evidence.candidates.isNotEmpty &&
                !evidence.candidates.contains(app))) {
      throw const AccountError('查询结果无效，请重新匹配');
    }
    final current = state.current(target, account.market, account.demo);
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
      if (!source.accepts(dest)) throw const AccountError('只能迁移到同一渠道和环境的可用账号');
      _validate(dest, change.link.target, change.link.remote);
    }
  }

  Future<List<Migration>> preview(
    Account source,
    List<Migration> changes,
  ) async {
    _checkPlan(source, changes);
    final result = <Migration>[];
    for (final change in changes) {
      final dest = change.destination;
      final link = change.link;
      if (dest == null || !dest.demo) {
        result.add(change);
        continue;
      }
      final response = await query(dest, link.target, Scenario.unique);
      if (response.blocked ||
          response.candidates.length != 1 ||
          response.candidates.single.identifier !=
              link.target.identity.identifier) {
        throw AccountError('${link.target.identity.identifier} 无法匹配，请重试或更换目标');
      }
      result.add(
        Migration(
          AppLink(
            link.id,
            link.accountId,
            link.target,
            response.candidates.single,
            true,
          ),
          dest,
        ),
      );
    }
    _checkPlan(source, result);
    return result;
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
          store.bind(
            dest,
            link.target,
            link.remote,
            dest.demo && link.matched,
            replace: link.id,
          );
        }
      }
      store.retire(source);
    });
    await retryCleanup();
  }
}
