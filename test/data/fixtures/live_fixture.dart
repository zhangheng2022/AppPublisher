import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'publish_fixture.dart';

String samplePng(int w, int h) {
  List<int> word(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
  List<int> chunk(String type, List<int> bytes) {
    final data = [...type.codeUnits, ...bytes];
    return [...word(bytes.length), ...data, ...word(getCrc32(data))];
  }

  return base64Encode([
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    ...chunk('IHDR', [...word(w), ...word(h), 8, 0, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(Uint8List(h * (w + 1)))),
    ...chunk('IEND', []),
  ]);
}

const pkg = 'cn.example.pine';
// Synthetic test key material generated locally. Neither key belongs to a store.
const _ec =
    'MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQghyWebK+07WtL3GJqhLBvrx1+fSzTsh2/JMBIiX3wbo2hRANCAARGGRKWOiDn7JCx2P0gmlXw8iPV83em5EIUDroH04unvqXSRHCeF2abb+By9csWdJtrf9xD9lukba87FBi+Yg6n';
const rsaPublicKey =
    'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAvYJfUympAyLTZIhBYyJWcoSFTNoHQGpI3s82QlIipoxIlgggGbGLsb+FPagCZCvjCuIeENfpjszr1g9jHiKUqXIkYFwrilNKNEEBb5wXrM2tDBh/m6tDCvvh5Mqrq3mIN5ntTe2zk6pKR2vSd8VCDEE60cw9Y8+tPp0B4kED2af817F0J7STGqSIR8jxP4CL63yeLiw7lfLm5yUsisbQ9h4W9M65fcdye5NrQa6qWX2zOYed4zXDycCYx+bdKEZPGC2BQssl0tHKd9WgqH2nMsFvfu6458E+f2zPDLyt4WKk+7FyPtg6e/06ovcUvp6UQ5N5uG3clmG8EJl32xD8rQIDAQAB';
const rsaCertificate =
    'MIICpTCCAY2gAwIBAgIJALoaLsotmbwkMA0GCSqGSIb3DQEBCwUAMBIxEDAOBgNVBAMTB0ZpeHR1cmUwHhcNMjYxMjI5MDMzNjQ1WhcNMjYxMjMwMDMzNjQ1WjASMRAwDgYDVQQDEwdGaXh0dXJlMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA3ZKbySfukilDn+uP2i5UV7pKNK0oB6Rkl7+Wh5VoA5wt2baKwY5K/H258WfrqMvuXZb454EDaQT7J+tJO/F8HScq6Tx1jH+H4S4vJBGuiGmAw3018fvK1I4LLN3tK/Cdpd+Zki19LUfr1E2VuDGglA8H0SaaJy/2eO/3CW2JK1cw3Fl+X7Wab40TLblkAqvVmn3Zi74+DBHhS1nOyRpYOAnAfyg8p5SQ0gnd1Symha8cUpSXHA1hZRV9gFGWtdA7raJoXNcBgXRDJ0fLwRt6ciskopQT9fFOzfnAKtECA6Fe94Kpa0Bvjxgfflxebk3HS57RvJ9CfKW+sQ05d+ytYQIDAQABMA0GCSqGSIb3DQEBCwUAA4IBAQBhP7ekR+/5e1y/DPQoW/e6f3AstImeYPSFzELhG1BZ6MCYR/jGLVG/D5PayPv3fXlI5ASnoqquzfHXeTf1u+ZNhNFtLy5B9Ega9rT9pmKzveG1qM9CBA+ZQ4nOOm4hIzPgrBwCLa6BeTGcxoU5CDtWE8QhltwWKhvAy8qIWh9hmulALt7mHhClTSS1UzvV3nQf3T17qbMbnuXDOtD8vcR+2lK3OQwgN7BarI1Z0/Mg8NMuAC6rnP8S5GRYTtGygnPHqypA2Mgq1ZYICMdxczp+Z4TudW8ebQOmy4wtpEWwSB8ZrRBErNgR3YYm7qAjcXH7Th3ou4X5co85YSpWFA22';
const token = 'fixture-access-token';
const key = 'fixture-secret';
const name = 'Pine';
const art = 'https://static.example.com/test.png';
const hw = {
  'ret': {'code': 0},
};

http.Response reply(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  200,
  headers: {'content-type': 'application/json'},
);
String body(http.Request r) => utf8.decode(r.bodyBytes, allowMalformed: true);

DraftTarget sampleTarget(AppLink link, Account account, Library library) {
  final row = DraftTarget(
    linkId: link.id,
    market: account.market,
    identifier: link.target.identity.identifier,
    accountId: account.id,
    accountRevision: account.revision,
    remoteId: link.remote.remoteId,
  );
  final options = row.candidates(library, link.target.appId);
  row.dual =
      account.market.liveDual &&
      options.length == 2 &&
      options.any((p) => p.info.apkKind == ApkKind.arm32) &&
      options.any((p) => p.info.apkKind == ApkKind.arm64) &&
      options.first.info.version == options.last.info.version;
  row.suggest(library, link.target.appId);
  return row;
}

class LiveFixture extends PublishFixture {
  final requests = <http.Request>[];
  final unexpected = <String>[];
  int previous = 1;
  String obs = 'https://obs.myhuaweicloud.com/file?signature=private-url';
  String fileMd5 = '';
  Future<http.Response?> Function(http.Request)? intercept;
  StoreAccess get live => accounts.live!;
  @override
  StoreAccess createAccess() => StoreAccess(
    store.accounts,
    vault,
    transport: () => MockClient((r) async {
      requests.add(r);
      final override = await intercept?.call(r);
      if (override != null) return override;
      final result = respond(r);
      if (result == null) {
        unexpected.add('${r.method} ${r.url.path}');
        return http.Response('', 500);
      }
      return reply(result);
    }),
  );

  Iterable<http.Request> calls(String suffix) =>
      requests.where((r) => r.url.path.endsWith('/$suffix'));
  Future<Account> account(Market m, {bool personal = false}) async {
    final id = await accounts.save(
      alias: 'test-${m.name}',
      market: m,
      personal: personal,
      fields: {
        for (final k in m.inputs(personal))
          k: switch (k) {
            '平台公钥' =>
              '-----BEGIN PUBLIC KEY-----\n$rsaPublicKey\n-----END PUBLIC KEY-----',
            '私钥 .p8' =>
              '-----BEGIN PRIVATE KEY-----\n$_ec\n-----END PRIVATE KEY-----',
            '开发者邮箱' => 'developer@example.org',
            '应用 app_id' || '主账号 user_id' => '123',
            _ => key,
          },
      },
    );
    accounts.connect(accounts.state.find(id)!, true);
    return accounts.state.find(id)!;
  }

  Future<DraftTarget> bindOnline(
    Market m,
    LocalPackage file, {
    PublishAction action = PublishAction.automatic,
  }) async {
    final row = await bind(m, file)
      ..action = action;
    final draft = repo.read(file.appId!)..notes = '修复已知问题';
    draft.rows.add(row);
    repo.save(draft);
    return row;
  }

  Future<DraftTarget> bind(Market m, LocalPackage file) async {
    final acc = await account(m);
    final target = (appId: file.appId!, identity: file.info.identity);
    if (file.info.identity.identifier == pkg) {
      final lookup = await accounts.query(acc, target);
      accounts.confirm(acc, target, lookup.candidates.single, evidence: lookup);
    } else {
      store.accounts.bind(acc, target, (
        identifier: file.info.identity.identifier,
        remoteId: '123',
        name: name,
      ), true);
    }
    final row = sampleTarget(
      accounts.state.forAccount(acc.id).single,
      acc,
      repo.library,
    );
    if (m == Market.xiaomi) {
      row.extras.addAll({'privacyUrl': art, 'icon': samplePng(512, 512)});
    }
    if (m == Market.oppo) row.extras['test_desc'] = '无需测试账号';
    if (m == Market.vivo) {
      fileMd5 = md5.convert(store.copy(file.hash).readAsBytesSync()).toString();
    }
    return row;
  }

  Object? respond(http.Request r) {
    final path = r.url.pathSegments.last;
    final q = r.url.queryParameters;
    const access = {'access_token': token, 'expires_in': 3600};
    Json data(Object o) => {'data': o};
    Json item(String id, [Json? attr]) => {'id': id, 'attributes': ?attr};
    switch (path) {
      case 'token':
        return r.url.host.contains('heytap')
            ? {'errno': 0, 'data': access}
            : access;
      case 'apps':
        return data([
          item('123', {
            'bundleId': pkg,
            'primaryLocale': 'zh-CN',
            'name': name,
          }),
        ]);
      case 'appStoreVersions':
        if (r.method == 'POST') return data(item('version'));
        if (q['filter[id]'] case final String id) {
          final sent = requests.lastWhere(
            (r) =>
                r.method == 'PATCH' && r.url.path.endsWith('/$id') ||
                r.method == 'POST' && r.url.path.endsWith('/appStoreVersions'),
          );
          final attrs =
              object(object(jsonDecode(body(sent)))['data'])['attributes']
                  as Json;
          return data([
            {
              ...item(id, {'platform': 'IOS', ...attrs}),
              'relationships': {'build': data(item('build'))},
            },
          ]);
        }
        return data(switch (q['filter[appVersionState]']) {
          'READY_FOR_DISTRIBUTION' => [
            item('prior', {
              'platform': 'IOS',
              'appVersionState': 'READY_FOR_DISTRIBUTION',
              'versionString': '1.0',
            }),
          ],
          'PENDING_DEVELOPER_RELEASE' => [
            {
              ...item('version', {
                'appVersionState': 'PENDING_DEVELOPER_RELEASE',
                'releaseType': 'MANUAL',
              }),
              'relationships': {'build': data(item('build'))},
            },
          ],
          _ => [],
        });
      case 'reviewSubmissions':
        return data(r.method == 'POST' ? item('review') : []);
      case 'buildUploads':
        return data(item('upload'));
      case 'buildUploadFiles':
        final size =
            object(
                  object(object(jsonDecode(body(r)))['data'])['attributes'],
                )['fileSize']
                as int;
        return data(
          item('asset', {
            'uploadOperations': [
              for (final start in [0, 10])
                {
                  'offset': start,
                  'length': start == 0 ? 10 : size - 10,
                  'method': 'PUT',
                  'url': 'https://upload.apple.com/part?offset=$start',
                  'requestHeaders': <Json>[],
                },
            ],
          }),
        );
      case 'asset':
        return data(
          item('asset', {
            'assetDeliveryState': {'state': 'UPLOAD_COMPLETE'},
          }),
        );
      case 'part':
      case 'locale':
      case 'file':
        return {};
      case 'upload':
        return data({
          ...item('upload', {
            'cfBundleVersion': '42.1',
            'cfBundleShortVersionString': '2.5',
            'platform': 'IOS',
            'state': {'state': 'COMPLETE'},
          }),
          'relationships': {'build': data(item('build'))},
        });
      case 'builds':
        return data([
          item('build', {
            'version': '42.1',
            'expired': false,
            'processingState': 'VALID',
          }),
        ]);
      case 'appStoreVersionLocalizations':
        return data([
          item('locale', {'locale': 'zh-CN'}),
        ]);
      case 'reviewSubmissionItems':
        return data(item('line'));
      case 'items':
        final target =
            object(
                  object(
                    jsonDecode(body(calls('reviewSubmissionItems').last)),
                  )['data'],
                )['relationships']
                as Json;
        return data([
          {
            ...item('line'),
            'relationships': {'appStoreVersion': target['appStoreVersion']},
          },
        ]);
      case 'review':
        return data(item('review', {'state': 'WAITING_FOR_REVIEW'}));
      case 'appStoreVersionReleaseRequests':
        return data(item('release'));

      case 'appid-list':
        return {
          ...hw,
          'appids': [
            {'key': name, 'value': '123'},
          ],
        };
      case 'app-info':
        return {
          ...hw,
          'appInfo': {
            'onShelfVersionCode': previous,
            'onShelfVersionNumber': '1.0',
            'releaseState': calls('app-file-info').isEmpty ? 0 : 7,
            if (calls('app-file-info').isNotEmpty) 'versionCode': 25,
            'defaultLang': 'zh-CN',
          },
          'languages': [
            {'lang': 'zh-CN'},
          ],
        };
      case 'for-obs':
        return {
          ...hw,
          'method': 'PUT',
          'objectId': '88',
          'url': obs,
          'headers': <String, String>{},
        };
      case 'app-file-info':
      case 'app-language-info':
      case 'app-submit':
        return hw;
      case 'get-app-id':
        return {
          'code': 0,
          'data': [
            {'appId': '123', 'packageName': pkg},
          ],
        };
      case 'get-app-detail':
        return {
          'code': 0,
          'data': {
            'basicInfo': {'packageName': pkg, 'appId': '123'},
            'releaseInfo': {'versionCode': 1},
            'publishInfo': {'releaseType': 1},
            'languageInfo': [
              {
                'languageId': 'zh-CN',
                'appName': name,
                'intro': '应用介绍',
                'briefIntro': '简介',
              },
            ],
          },
        };
      case 'get-app-current-release':
        return {
          'code': 0,
          'data': {'releaseId': 'previous', 'versionCode': 1, 'auditResult': 1},
        };
      case 'get-phased-release-info':
        return {'code': 0, 'data': null};
      case 'get-file-upload-url':
        return {
          'code': 0,
          'data': [
            {
              'fileName':
                  ((jsonDecode(body(r)) as List<dynamic>).single
                      as Json)['fileName'],
              'objectId': 88,
              'expireTime': 4070908800,
              'uploadUrl': 'https://appmarket-openapi-drcn.cloud.honor.com/openapi/v1/publish/file-upload?appId=123&objectId=88',
            },
          ],
        };
      case 'file-upload':
      case 'update-file-info':
      case 'update-language-info':
        return {'code': 0};
      case 'submit-audit':
        return {'code': 0, 'data': 'review'};

      case 'query':
        return {
          'result': 0,
          'updateVersion': true,
          'packageInfo': {
            'suitableType': 0,
            'packageName': pkg,
            'versionCode': 1,
            'versionName': '1.0',
            'appName': name,
          },
        };
      case 'push':
        return {'result': 0};
      case 'info':
        return {
          'errno': 0,
          'data': {
            'type': 7,
            'second_category_id': '123',
            'third_category_id': '123',
            'summary': '123',
            'detail_desc': '用于隔离验证的合成应用资料，包含足够长度的应用功能说明。',
            'business_username': '测试开发者',
            'business_email': 'fixture@example.org',
            'business_mobile': '10000000000',
            'age_level': '3',
            'adaptive_equipment': '4',
            'privacy_source_url': art,
            'icon_url': art,
            'pic_url':
                '$art,https://static.example.com/b.png,https://static.example.com/c.png',
            'test_desc': '123',
            'copyright_url': art,
            'pkg_name': pkg,
            'app_name': name,
            'version_code': 1,
            'audit_status': '111',
          },
        };
      case 'get-upload-url':
        return {
          'errno': 0,
          'data': {
            'upload_url': 'https://upload.heytap.com/post',
            'sign': 'fixture',
          },
        };
      case 'post':
        return {
          'errno': 0,
          'data': {'url': 'https://assets.heytap.com/app.apk'},
        };
      case 'upd':
        return {'errno': 0};
      case 'multi-info':
        return {
          'errno': 0,
          'data': {
            'pkg_name': pkg,
            'pkg_symbol': 1,
            'apk_info': <String, dynamic>{},
          },
        };
      case 'task-state':
        return {
          'errno': 0,
          'data': {'pkg_name': pkg, 'version_code': 25, 'task_state': 2},
        };
      case 'rest':
        final text = body(r);
        if (text.contains('app.query.details')) {
          return {
            'code': 0,
            'data': {
              'mainTitle': name,
              'versionCode': 1,
              'packageName': pkg,
              'compatibleDevice': '1',
              'status': 3,
              'saleStatus': 1,
            },
          };
        }
        if (text.contains('app.upload.apk.app')) {
          return {
            'code': 0,
            'data': {
              'versionCode': 25,
              'packageName': pkg,
              'fileMd5': fileMd5,
              'serialnumber': '88',
            },
          };
        }
        if (text.contains('app.sync.update.app')) return {'code': 0};
      case 'query_app_detail':
        return {'ret': 0, 'app_name': name, 'pkg_name': pkg, 'VersionCode': 1};
      case 'query_app_update_status':
        return {'ret': 0, 'audit_status': 3};
      case 'get_file_upload_info':
        return {
          'ret': 0,
          'serial_number': '88',
          'pre_sign_url': 'https://cos.myqcloud.com/file?sign=private-url',
        };
      case 'update_app':
        return {'ret': 0};
    }
    return null;
  }
}
