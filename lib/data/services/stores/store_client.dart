import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;

import '../../models/accounts.dart';
import '../../models/packages.dart' show compareParts, iosVersion;
import '../../models/publishing.dart';
import '../../models/release_tasks.dart';
import '../../models/review.dart';
import '../database/account_store.dart';
import '../credentials/credential_vault.dart';

part 'apple.dart';
part 'readiness.dart';
part 'android.dart';
part 'huawei.dart';
part 'honor.dart';
part 'oppo.dart';
part 'vivo.dart';
part 'tencent.dart';
part 'xiaomi.dart';
part 'review_status.dart';

typedef Json = Map<String, dynamic>;
typedef Fields = Map<String, String>;

class StoreFailure implements Exception {
  const StoreFailure(this.message, {this.retryAfter, this.refused = false});
  final String message;
  final int? retryAfter;
  final bool refused;
}

class StoreTaskFailed extends StoreFailure {
  const StoreTaskFailed(super.message);
}

void require(bool ok, [String reason = '商店返回的资料不完整，请到后台核实']) {
  if (!ok) throw StoreFailure(reason);
}

String value(Object? x) => x is String || x is int ? x.toString().trim() : '';
String requiredValue(Object? x) {
  final v = value(x);
  require(v.isNotEmpty);
  return v;
}

Json object(Object? x) => x as Json;
List<Json> rows(Object? x) => (x as List<dynamic>).cast<Json>();

Fields _available(Json source, List<String> keys) => {
  for (final key in keys)
    if (value(source[key]).isNotEmpty) key: value(source[key]),
};

class Listing {
  Listing(
    this.app,
    this.version,
    this.build,
    this.data, {
    this.block = '',
    this.defaults = const {},
  });
  final StoreApp app;
  final String version, build, block;
  final Json data;
  final Fields defaults;
  Fields changes(Fields extra, List<String> keys) => {
    for (final key in keys)
      if (value(extra[key]).isNotEmpty && extra[key] != defaults[key])
        key: extra[key]!,
  };

  Fields get translations =>
      Map<String, String>.from(data['translations'] as Map? ?? const {});
  Fields notesByLocale(String primary, Fields extra, int limit) {
    final language = requiredValue(data['language']);
    final available = translations;
    require(available.containsKey(language), '商店缺少主语言资料，请先在后台补齐');
    final notes = {language: primary};
    for (final line in (extra[localizedNotes] ?? '').split('\n')) {
      if (line.trim().isEmpty) continue;
      final split = line.indexOf('=');
      require(split > 0, '其他语言说明请按每行 语言代码=说明 填写');
      final code = line.substring(0, split).trim(),
          text = line.substring(split + 1).trim();
      require(
        available.containsKey(code) && !notes.containsKey(code),
        '语言未开通或重复，请核对商店语言及主语言',
      );
      require(
        text.isNotEmpty && text.runes.length <= limit,
        '每种语言的说明需填写 1 至 $limit 字',
      );
      notes[code] = text;
    }
    return notes;
  }

  String get onlineBuild {
    if (data.containsKey('online')) {
      final online = value(data['online']);
      return (int.tryParse(online) ?? 0) > 0 ? online : '';
    }
    if (data.containsKey('sale') && value(data['sale']) != '1') return '';
    if (block.isNotEmpty &&
        (data.containsKey('status') ||
            data.containsKey('audit') ||
            data.containsKey('release'))) {
      return '';
    }
    return build;
  }

  String get onlineVersion => onlineBuild == build ? version : '';
  // Binding an APK changes the draft state and pending version only.
  Listing get huaweiMetadata => Listing(app, version, build, {
    'language': data['language'],
    'locale': data['locale'],
    if (data.containsKey('translations')) 'translations': data['translations'],
  });

  static Object? _ordered(Object? v) => switch (v) {
    Map<String, dynamic> m => {
      for (final k in m.keys.toList()..sort()) k: _ordered(m[k]),
    },
    List<dynamic> l => l.map(_ordered).toList(),
    _ => v,
  };

  String _fingerprint(bool ordered) {
    final fields = [
      app.remoteId,
      app.identifier,
      app.name,
      version,
      build,
      block,
      defaults,
      data,
    ];
    return sha256
        .convert(utf8.encode(jsonEncode(ordered ? _ordered(fields) : fields)))
        .toString();
  }

  String get stamp => 'v2:${_fingerprint(true)}';

  // Old confirmations must match their original byte order.
  bool matchesStamp(Object? saved) =>
      saved is String &&
      (saved.startsWith('v2:') ? saved == stamp : saved == _fingerprint(false));
}

class StoreAccess {
  StoreAccess(this.db, this.vault, {http.Client Function()? transport})
    : transport = transport ?? http.Client.new;
  final AccountStore db;
  final CredentialVault vault;
  final http.Client Function() transport;
  final _tokens = <(int, int), Future<({String token, int until})>>{};
  final _clients = <StoreClient>{};
  bool _closed = false;
  void close() {
    _closed = true;
    _tokens.clear();
    for (final client in _clients.toList()) {
      client.close();
    }
  }

  bool valid(Account a) {
    if (_closed) return false;
    final current = db.snapshot({}).find(a.id);
    return current != null &&
        current.online &&
        current.usable &&
        current.revision == a.revision &&
        current.market == a.market;
  }

  Future<StoreClient> open(Account account) async {
    require(valid(account), '请在渠道配置中重新核验账号和凭证');
    try {
      final key = db.credentials[account.id]!;
      final saved = object(jsonDecode((await vault.read(key))!));
      require(
        valid(account) &&
            saved['reference'] == key &&
            saved['market'] == account.market.name,
      );
      final f = Fields.from(object(saved['fields']));
      account.market.validate(f, account.personal);
      require(account.scope == null || account.scope == f['应用 app_id']?.trim());
      final client = StoreClient._(this, account, f, transport());
      _clients.add(client);
      return client;
    } catch (_) {
      throw const StoreFailure('凭证不可用或已变更，请重新核验');
    }
  }

  Future<Listing> lookup(
    Account a,
    String identifier, {
    String? remote,
    String? honorLanguage,
  }) async {
    final c = await open(a);
    try {
      return await c.inspect(
        identifier,
        remote: remote,
        honorLanguage: honorLanguage,
      );
    } on StoreFailure {
      rethrow;
    } catch (_) {
      if (a.market == Market.apple) {
        throw const StoreFailure(
          '无法解析 Apple 查询响应，请稍后重试或到 App Store Connect 核对应用资料',
        );
      }
      throw const StoreFailure('商店查询失败，请核对密钥格式、权限和应用标识');
    } finally {
      c.close();
    }
  }
}

class StoreClient {
  StoreClient._(this.access, this.account, this._keys, this._http);
  final StoreAccess access;
  final Account account;
  final Fields _keys;
  final http.Client _http;
  Market get market => account.market;
  int get now => DateTime.now().millisecondsSinceEpoch;
  String get clientId => _keys['Client ID']!.trim();
  String get secret => _keys['Client Secret']!;
  final Map<String, String> checkpoints = {};
  void Function(String key, String id)? save;
  void remember(String key, String id) {
    require(RegExp(r'^[a-zA-Z0-9_.:-]{1,200}$').hasMatch(id));
    checkpoints[key] = id;
    save?.call(key, id);
  }

  void Function()? beforeWrite;
  bool closed = false;
  int writes = 0;
  bool submitting = false;
  void close() {
    if (closed) return;
    closed = true;
    access._clients.remove(this);
    _http.close();
  }

  void guard() => require(!closed && access.valid(account), '授权已撤销或账号已变更');

  Future<Json> send(
    http.BaseRequest req, {
    bool write = false,
    bool raw = false,
  }) async {
    guard();
    require(
      req.url.scheme == 'https' &&
          req.url.userInfo.isEmpty &&
          req.url.port == 443,
      '不允许的请求地址',
    );
    req.followRedirects = false;
    if (write) {
      require(beforeWrite != null, '尚未确认写入');
      beforeWrite!();
      writes++;
    }
    try {
      final r = await _http
          .send(req)
          .timeout(Duration(minutes: write ? 30 : 1));
      final buf = BytesBuilder(copy: false);
      await for (final chunk in r.stream.timeout(const Duration(seconds: 60))) {
        require(buf.length + chunk.length <= 4194304, '响应超过大小限制');
        buf.add(chunk);
      }
      final status = r.statusCode;
      if (status == 429) {
        final retry = r.headers['retry-after'] ?? '';
        int? seconds = int.tryParse(retry);
        if (seconds == null && retry.isNotEmpty) {
          try {
            seconds =
                HttpDate.parse(retry).difference(DateTime.now()).inSeconds + 1;
          } catch (_) {
            throw const StoreFailure('限流时间不明，请稍后核对');
          }
        }
        throw StoreFailure(
          '商店限流',
          retryAfter: max(1, seconds ?? 60),
          refused: true,
        );
      }
      if (status == 401 || status == 403) {
        access._tokens.remove((account.id, account.revision));
        if (market == Market.apple) {
          throw StoreFailure(
            status == 401
                ? 'Apple 鉴权失败（401）。请在编辑账号中选择“更换凭证”，核对密钥类型、Key ID、私钥和系统时间。个人密钥无需 Issuer ID，团队密钥需核对 Issuer ID'
                : 'Apple 拒绝访问（403）。请在 App Store Connect 核对账号角色和应用访问权限',
            refused: true,
          );
        }
        throw const StoreFailure('商店拒绝访问，请检查凭证及角色权限', refused: true);
      }
      require(status >= 200 && status < 300, '商店返回 HTTP $status，请核对操作结果');
      if (raw && market == Market.huawei) {
        require(status == 200, '华为文件服务器未确认上传完成');
      }
      if (raw || status == 204) return {};
      return object(jsonDecode(utf8.decode(buf.takeBytes())));
    } on StoreFailure {
      rethrow;
    } catch (_) {
      throw const StoreFailure('网络中断或商店响应无法解析，请核实结果');
    }
  }

  Future<Json> request(
    String url, {
    String method = 'GET',
    Fields? query,
    Fields? headers,
    Object? json,
    Fields? form,
    Map<String, http.MultipartFile>? files,
    bool write = false,
  }) {
    final uri = Uri.parse(url).replace(queryParameters: query);
    final http.BaseRequest req;
    if (files != null) {
      req = http.MultipartRequest(method, uri)
        ..fields.addAll(form ?? {})
        ..files.addAll(files.values);
    } else {
      final r = http.Request(method, uri);
      if (json != null) {
        r.headers['content-type'] = 'application/json';
        r.bodyBytes = utf8.encode(jsonEncode(json));
      }
      if (form != null) r.bodyFields = form;
      req = r;
    }
    req.headers.addAll(headers ?? {});
    return send(req, write: write);
  }

  Uri destination(String address) {
    final u = Uri.parse(address);
    final hosts = switch (market) {
      Market.apple => ['apple.com', 'icloud.com', 'apple-cloudkit.com'],
      Market.tencent => ['myqcloud.com', 'tencentcos.cn'],
      Market.oppo => [
        'oppomobile.com',
        'heytapmobi.com',
        'oppo.com',
        'heytap.com',
      ],
      Market.huawei => [
        'huaweicloud.com',
        'myhuaweicloud.com',
        'huawei.com',
        'dbankcloud.com',
        'dbankcdn.com',
      ],
      Market.honor => ['appmarket-openapi-drcn.cloud.honor.com'],
      _ => <String>[],
    };
    require(
      u.scheme == 'https' &&
          u.port == 443 &&
          u.userInfo.isEmpty &&
          u.fragment.isEmpty &&
          hosts.any((h) => u.host == h || u.host.endsWith('.$h')),
      '商店返回了未核实的上传域名',
    );
    return u;
  }

  Future<void> put(
    String url,
    Fields headers,
    Stream<List<int>> stream,
    int length,
  ) async {
    final u = destination(url);
    final req = _Upload(u, stream, length);
    for (final e in headers.entries) {
      final k = e.key.toLowerCase();
      if (k == 'host') {
        require(e.value == u.host);
        continue;
      }
      if (k == 'content-length') {
        require(e.value == '$length');
        continue;
      }
      require(
        !{
          'cookie',
          'proxy-authorization',
          'transfer-encoding',
          'connection',
        }.contains(k),
      );
      req.headers[e.key] = e.value;
    }
    await send(req, write: true, raw: true);
  }

  Future<String> token() async {
    final key = (account.id, account.revision);
    final tokens = access._tokens;
    tokens.removeWhere((k, _) => k.$1 == account.id && k != key);
    while (true) {
      final future = tokens.putIfAbsent(key, _authorize);
      try {
        final result = await future;
        if (result.until > now) return result.token;
      } catch (_) {
        if (tokens[key] == future) tokens.remove(key);
        if (market == Market.apple) {
          throw const StoreFailure(
            'Apple 请求签名失败，请在账号详情中检查或重新选择 App Store Connect 的 .p8 私钥',
          );
        }
        rethrow;
      }
      if (tokens[key] == future) tokens.remove(key);
    }
  }

  Future<({String token, int until})> _authorize() async {
    if (market == Market.apple) {
      final issued = now ~/ 1000;
      final token = jwt
          .JWT(
            {
              'iat': issued,
              'exp': issued + 900,
              'aud': 'appstoreconnect-v1',
              if (account.personal)
                'sub': 'user'
              else
                'iss': _keys['Issuer ID']!.trim(),
            },
            header: {'kid': _keys['Key ID']!.trim(), 'typ': 'JWT'},
          )
          .sign(
            jwt.ECPrivateKey(_keys['私钥 .p8']!.trim()),
            algorithm: jwt.JWTAlgorithm.ES256,
            noIssueAt: true,
          );
      return (token: token, until: now + 840000);
    }
    final fields = {'client_id': clientId, 'client_secret': secret};
    final Json result;
    if (market == Market.oppo) {
      final data = await request('$_oppo/developer/v1/token', query: fields);
      business(data['errno'], 'OPPO 账号验证失败');
      result = object(data['data']);
    } else {
      fields['grant_type'] = 'client_credentials';
      result = market == Market.honor
          ? await request(
              'https://iam.developer.honor.com/auth/token',
              method: 'POST',
              form: fields,
            )
          : await request(
              'https://connect-api.cloud.huawei.com/api/oauth2/v1/token',
              method: 'POST',
              json: fields,
            );
    }
    if (market == Market.huawei && result['ret'] is Json) {
      business(object(result['ret'])['code'], '华为令牌申请失败，请检查凭证和授权');
    }
    require(value(result['access_token']).isNotEmpty, '商店未签发访问令牌，请检查凭证和接口权限');
    final life =
        int.tryParse(value(result['expires_in'])) ??
        (market == Market.oppo ? 172800 : 600);
    require(life > 0, '访问令牌已过期');
    return (
      token: requiredValue(result['access_token']),
      until: now + max(1, life - 60) * 1000,
    );
  }

  Future<Listing> inspect(
    String identifier, {
    String? remote,
    String? honorLanguage,
  }) async {
    final info = market == Market.apple
        ? await appleListing(identifier, remote: remote)
        : await androidListing(identifier, honorLanguage: honorLanguage);
    guard();
    require(
      info.app.identifier == identifier &&
          (remote == null || remote == info.app.remoteId),
      '商店账号、包标识或应用 ID 不一致',
    );
    return info;
  }
}

class _Upload extends http.BaseRequest {
  _Upload(Uri url, this.stream, int length) : super('PUT', url) {
    contentLength = length;
  }
  final Stream<List<int>> stream;
  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(stream);
  }
}

typedef Progress = void Function(TransferFile file, int bytes);

class PackageBody {
  PackageBody(this.file, this.path, this.progress);
  final TransferFile file;
  final File path;
  final Progress progress;
  Future<String> digest() async =>
      (await md5.bind(path.openRead()).single).toString();
  Stream<List<int>> read([int start = 0, int? end]) async* {
    var count = start;
    await for (final chunk in path.openRead(start, end)) {
      yield chunk;
      count += chunk.length;
      progress(file, count);
    }
  }

  http.MultipartFile multipart(String field) =>
      http.MultipartFile(field, read(), file.size, filename: file.name);
}
