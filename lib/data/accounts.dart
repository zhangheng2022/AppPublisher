import 'packages.dart';

enum Market {
  apple('Apple', ['Key ID', 'Issuer ID', '私钥 .p8']),
  huawei('华为', ['Client ID', 'Client Secret']),
  honor('荣耀', ['Client ID', 'Client Secret']),
  xiaomi('小米', ['开发者邮箱', '平台公钥', '接口私钥']),
  oppo('OPPO', ['Client ID', 'Client Secret']),
  vivo('vivo', ['access_key', 'access_secret']),
  tencent('应用宝', ['主账号 user_id', '应用 app_id', 'access_secret']);

  const Market(this.label, this.fields);
  final String label;
  final List<String> fields;
  String get platform => this == apple ? 'iOS' : 'Android';
  bool get needsId => const {apple, huawei, honor, tencent}.contains(this);
  List<String> inputs(bool personal) =>
      this == apple && personal ? [fields.first, fields.last] : fields;

  void validate(Map<String, String> values, bool personal) {
    final names = inputs(personal);
    if (values.length != names.length ||
        names.any((k) => values[k]?.trim().isNotEmpty != true)) {
      throw const AccountError('请填写所有必填项');
    }
    if (values.values.any((s) => s.length > 65536) ||
        names
            .take(names.length - 1)
            .where((k) => k != '平台公钥')
            .any((k) => values[k]!.length > 256)) {
      throw const AccountError('字段过长，请核对账号与密钥');
    }
    if (this == xiaomi &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
            .hasMatch(values[fields.first]!)) {
      throw const AccountError('请填写有效的开发者邮箱');
    }
    if (this == apple &&
        !RegExp(
          r'^-----BEGIN PRIVATE KEY-----\s+[A-Za-z0-9+/=\s]+-----END PRIVATE KEY-----$',
        ).hasMatch(values[fields.last]!.trim())) {
      throw const AccountError('请使用 Apple API 的 .p8 私钥文件');
    }
  }
}

class AccountError implements Exception {
  const AccountError(this.message);
  final String message;
  @override
  String toString() => message;
}

class Account {
  const Account({
    required this.id,
    required this.market,
    required this.alias,
    required this.demo,
    this.online = false,
    required this.personal,
    required this.revision,
    required this.enabled,
    required this.deleting,
    required this.available,
    required this.scope,
  });
  final int id, revision;
  final Market market;
  final String alias;
  final String? scope;
  final bool online, demo, personal, enabled, deleting, available;
  bool get usable => enabled && !deleting && available;
  String get display => '$alias · #$id';
  String get environment => demo
      ? '模拟'
      : online
      ? '真实'
      : '本地';
  String get status => deleting
      ? '凭证清理待重试'
      : !enabled
      ? '已停用'
      : !available
      ? '凭证不可用'
      : demo
      ? '模拟账号'
      : online
      ? '允许真实连接 · 逐应用核验'
      : '配置完整 · 真实待核验';
  bool accepts(Account target) =>
      id != target.id &&
      market == target.market &&
      demo == target.demo &&
      target.usable;
}

typedef AppTarget = ({int appId, Identity identity});
typedef StoreApp = ({String identifier, String remoteId, String name});

class AppLink {
  const AppLink(
    this.id,
    this.accountId,
    this.target,
    this.remote,
    this.matched, {
    this.live = false,
  });
  final int id, accountId;
  final AppTarget target;
  final StoreApp remote;
  final bool matched, live;
  String statusFor(Account account) {
    if (!account.usable) return '${account.environment} · ${account.status}';
    if (matched && (account.demo || live)) return status;
    return '${account.environment} · $status';
  }

  String get status => matched
      ? live
            ? '真实匹配已确认'
            : '模拟验证通过'
      : '待核验';
}

class Accounts {
  const Accounts(this.accounts, this.links, {this.pending = 0});
  final List<Account> accounts;
  final List<AppLink> links;
  final int pending;
  Account? find(int id) => accounts.where((a) => a.id == id).firstOrNull;
  List<AppLink> forAccount(int id) =>
      links.where((b) => b.accountId == id).toList();
  AppLink? current(AppTarget target, Market channel, bool demo) =>
      links.where((link) {
        final a = find(link.accountId);
        return link.target == target && a?.market == channel && a?.demo == demo;
      }).firstOrNull;
}

enum Scenario {
  unique('唯一匹配'),
  multiple('多个候选'),
  empty('未找到应用'),
  denied('权限不足'),
  conflict('标识冲突'),
  timeout('查询超时');

  const Scenario(this.label);
  final String label;
}

class Lookup {
  const Lookup(this.account, this.target, this.scenario, this.candidates);
  final Account account;
  final AppTarget target;
  final Scenario scenario;
  final List<StoreApp> candidates;
  bool get blocked => const {
    Scenario.denied,
    Scenario.timeout,
    Scenario.conflict,
  }.contains(scenario);
}

class Migration {
  const Migration(this.link, this.destination);
  final AppLink link;
  final Account? destination;
}
