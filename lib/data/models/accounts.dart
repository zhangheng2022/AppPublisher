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

String checkedAlias(String value) {
  final alias = value.trim();
  if (alias.isEmpty ||
      alias.length > 60 ||
      alias.contains(RegExp(r'[\x00-\x1f]'))) {
    throw const AccountError('请输入 1 至 60 个字符的账号别名');
  }
  return alias;
}

void validateRemote(Market market, String? scope, StoreApp app) {
  if (app.name.trim().isEmpty ||
      app.name.length > 160 ||
      app.remoteId.length > 512 ||
      market.needsId && app.remoteId.trim().isEmpty) {
    throw const AccountError('请填写商店应用名称和必要的应用 ID');
  }
  if (scope != null && scope != app.remoteId) {
    throw const AccountError('应用宝凭证与目标应用 ID 不一致');
  }
}

class Account {
  const Account({
    required this.id,
    required this.market,
    required this.alias,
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
  final bool online, personal, enabled, deleting, available;
  bool get usable => enabled && !deleting && available;
  String get display => '$alias · #$id';
  String get environment => online ? '真实' : '本地';
  String get status => deleting
      ? '凭证清理待重试'
      : !enabled
      ? '已停用'
      : !available
      ? '凭证不可用'
      : online
      ? '已授权查询商店'
      : '待选择应用并核验';
  bool accepts(Account target) =>
      id != target.id && market == target.market && target.usable;
}

typedef AppTarget = ({int appId, Identity identity});
typedef StoreApp = ({String identifier, String remoteId, String name});

class AppLink {
  const AppLink(
    this.id,
    this.accountId,
    this.target,
    this.remote,
    this.matched,
  );
  final int id, accountId;
  final AppTarget target;
  final StoreApp remote;
  final bool matched;
  String statusFor(Account account) {
    if (!account.usable) return '${account.environment} · ${account.status}';
    if (matched) return status;
    return '${account.environment} · $status';
  }

  String get status => matched ? '真实匹配已确认' : '待核验';
}

typedef PendingBinding = ({
  int accountId,
  Identity identity,
  StoreApp remote,
  bool changed,
});

class Accounts {
  const Accounts(
    this.accounts,
    this.links, {
    this.pending = 0,
    this.waiting = const [],
  });
  final List<Account> accounts;
  final List<AppLink> links;
  final int pending;
  final List<PendingBinding> waiting;
  Account? find(int id) => accounts.where((a) => a.id == id).firstOrNull;
  List<AppLink> forAccount(int id) =>
      links.where((b) => b.accountId == id).toList();
  AppLink? current(AppTarget target, Market channel) => links.where((link) {
    final a = find(link.accountId);
    return link.target == target && a?.market == channel;
  }).firstOrNull;
}

typedef Channel = ({Identity identity, Market market});

class Lookup {
  const Lookup(
    this.account,
    this.target,
    this.candidates, {
    this.version = '',
    this.build = '',
    this.issue = '',
    this.defaults = const {},
    this.translations = const {},
    this.language = '',
  });
  final String version, build, issue, language;
  final Map<String, String> defaults, translations;
  String get diagnosis {
    final auth = switch (account.market) {
      Market.huawei || Market.honor || Market.oppo => '令牌可用',
      _ => '签名请求通过',
    };
    final status = issue.isNotEmpty
        ? issue
        : account.market == Market.xiaomi
        ? '当前审核申请需后台核实'
        : '未发现阻塞申请';
    return '凭证格式通过 · $auth\n应用读取通过 · ID ${candidates.single.remoteId} · $online\n$status\n上传、提审和预约权限未验证';
  }

  String get online => [
    if (version.isNotEmpty) version,
    if (build.isNotEmpty) '构建 $build',
    if (version.isEmpty && build.isEmpty) '待核实',
  ].join(' · ');
  final Account account;
  final AppTarget target;
  final List<StoreApp> candidates;
}

class Migration {
  const Migration(this.link, this.destination);
  final AppLink link;
  final Account? destination;
}
