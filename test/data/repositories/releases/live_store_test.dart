import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../fixtures/account_fixtures.dart';
import '../../fixtures/package_fixtures.dart';
import '../../fixtures/live_fixture.dart';

void main() {
  late LiveFixture f;
  ReleaseQueue queue() => f.local.queue;
  ReleaseTask job() => queue().tasks.job(1);
  void advance() => queue().tasks.db.execute('UPDATE release_jobs SET due=0');
  setUp(() => f = LiveFixture()..open());
  tearDown(() async {
    await f.dispose();
    expect(f.unexpected, isEmpty);
  });
  Future<void> confirm({int count = 1}) async {
    final review = await f.repo.check(1);
    expect(
      review.included,
      hasLength(count),
      reason: review.results.map((r) => r.errors).toString(),
    );
    await f.repo.confirm(review, acceptSignature: true, acceptVersion: true);
  }

  Future<void> prepare([
    Market market = Market.huawei,
    PublishAction action = PublishAction.automatic,
  ]) async {
    final file = market == Market.apple
        ? await f.add('pine.ipa', ipa())
        : await f.add('pine.apk', apk());
    await f.bindOnline(market, file, action: action);
    await confirm();
  }

  test('样本只自动选择唯一可用包或同版本的双架构包', () async {
    final first = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/app.so': [1],
    });
    final single = await f.bind(Market.oppo, first);
    expect(single.hashes, [first.hash]);
    final account = f.accounts.state.accounts.single;
    final link = f.accounts.state.links.single;
    DraftTarget select() => sampleTarget(link, account, f.repo.library);
    final other = await f.add('next.apk', {
      ...apk(version: '3.0'),
      'lib/arm64-v8a/app.so': [2],
    }, appId: 1);
    expect(select().hashes, [null]);
    final second = await f.add('64.apk', {
      ...apk(),
      'lib/arm64-v8a/app.so': [3],
    }, appId: 1);
    expect(select().hashes, [null]);
    f.store.block(other.hash, Signature.invalid);
    expect(select().hashes, [first.hash, second.hash]);
    f.store.block(second.hash, Signature.invalid);
    expect(select().hashes, [first.hash]);
  });

  test('上传进度只通知本次发送的文件，结束后仍广播状态变化', () async {
    await prepare(Market.huawei, PublishAction.upload);
    final q = queue();
    final prior = job();
    final sending = job()..attempt = prior.attempt + 1;
    final offsets = <int>[];
    final stale = <int>[];
    final updates = <int?>[];
    final progress = q
        .progress(sending, sending.files.single)
        .listen(offsets.add);
    final previous = q.progress(prior, prior.files.single).listen(stale.add);
    final states = q.updates.listen(updates.add);
    addTearDown(progress.cancel);
    addTearDown(previous.cancel);
    addTearDown(states.cancel);
    await q.tick();
    await Future<void>.delayed(Duration.zero);
    expect(offsets, isNotEmpty);
    expect(offsets.last, inInclusiveRange(1, sending.files.single.size));
    expect(stale, isEmpty);
    expect(updates, contains(sending.batch));
    // The only unscoped refresh is the end of the worker.
    expect(updates.where((id) => id == null), hasLength(1));
  });

  for (final m in Market.values) {
    test('${m.label} 已上架版本更新并提审，文件字节、鉴权和请求次数', () async {
      await prepare(m);
      final q = queue();
      for (int i = 0; i < 5 && !job().phase.terminal; i++) {
        advance();
        await q.tick();
        expect(q.error, isNull);
      }
      final j = job();
      expect(
        j.phase,
        TaskPhase.submitted,
        reason:
            '${j.message} ${f.requests.map((r) => r.url.pathSegments.last)}',
      );
      expect(j.files.single.offset, j.files.single.size);
      final bytes = f.store.copy(j.files.single.hash).readAsBytesSync();
      final route = switch (m) {
        Market.apple => 'part',
        Market.huawei || Market.tencent => 'file',
        Market.honor => 'file-upload',
        Market.oppo => 'post',
        Market.xiaomi => 'push',
        Market.vivo => 'rest',
      };
      final files = f
          .calls(route)
          .where(
            (r) => m != Market.vivo || body(r).contains('app.upload.apk.app'),
          );
      expect(files, hasLength(m == Market.apple ? 2 : 1));
      if ({Market.apple, Market.huawei, Market.tencent}.contains(m)) {
        expect(files.expand((r) => r.bodyBytes), orderedEquals(bytes));
        for (final req in files) {
          expect(req.method, 'PUT');
          expect(req.headers.containsKey('authorization'), isFalse);
        }
      } else {
        expect(
          latin1.decode(files.single.bodyBytes),
          contains(latin1.decode(bytes)),
        );
        expect(files.single.method, 'POST');
      }
      final endpoint = switch (m) {
        Market.apple => 'review',
        Market.huawei => 'app-submit',
        Market.honor => 'submit-audit',
        Market.oppo => 'upd',
        Market.xiaomi => 'push',
        Market.vivo => 'rest',
        Market.tencent => 'update_app',
      };
      final submit = f
          .calls(endpoint)
          .where(
            (r) => m != Market.vivo || body(r).contains('app.sync.update.app'),
          )
          .single;
      expect(submit.method, m == Market.apple ? 'PATCH' : 'POST');
      expect(
        f.requests.indexOf(submit),
        greaterThanOrEqualTo(f.requests.indexOf(files.last)),
      );
      expect(f.requests.every((r) => r.url.scheme == 'https'), isTrue);
      if ({Market.huawei, Market.honor, Market.oppo}.contains(m)) {
        expect(f.calls('token'), hasLength(1));
      }
      if (m == Market.apple) {
        expect(submit.headers['authorization'], startsWith('Bearer ey'));
        expect(q.tasks.steps(1), containsPair('build', 'build'));
      } else if (m == Market.xiaomi) {
        expect(body(submit), contains('name="SIG"'));
        expect(body(submit), isNot(contains(key)));
      } else if ({Market.huawei, Market.honor}.contains(m)) {
        expect(submit.headers['authorization'], 'Bearer $token');
      } else {
        final fields = Map.of(submit.bodyFields);
        final signature = fields.remove(m == Market.oppo ? 'api_sign' : 'sign');
        final keys = fields.keys.toList()..sort();
        final plain = keys.map((k) => '$k=${fields[k]}').join('&');
        expect(
          signature,
          Hmac(sha256, utf8.encode(key)).convert(utf8.encode(plain)).toString(),
        );
      }
      final db = q.tasks.db;
      expect(
        db.select("select * from sqlite_master where name='simulated_calls'"),
        isEmpty,
      );
      for (final table in [
        'remote_steps',
        'release_jobs',
        'mock_confirmations',
        'release_files',
      ]) {
        final saved = db
            .select('select * from $table')
            .map((r) => r.values.join())
            .join();
        for (final secret in [token, key, 'private-url']) {
          expect(saved, isNot(contains(secret)));
        }
      }
    });
  }

  test('小米只读可绑定，拒绝或未声明更新权限时预检和恢复均阻断', () async {
    bool? allowed = false;
    f.intercept = (r) async => r.url.path.endsWith('/query')
        ? reply({
            'result': 0,
            'updateVersion': ?allowed,
            'packageInfo': {
              'packageName': pkg,
              'appName': name,
              'versionName': '1.0',
              'versionCode': 1,
              'onlineVersionCode': 1,
              'suitableType': 0,
            },
          })
        : null;
    await f.bindOnline(Market.xiaomi, await f.add('pine.apk', apk()));
    final account = f.accounts.state.accounts.single;
    final link = f.accounts.state.links.single;
    expect(link.matched, isTrue);
    final lookup = await f.accounts.query(account, link.target);
    expect(lookup.diagnosis, contains('应用读取通过'));
    expect(lookup.online, contains('1.0'));
    expect(lookup.issue, contains('不允许更新'));
    expect(
      (await f.repo.check(1)).results.single.errors,
      contains(lookup.issue),
    );
    allowed = null;
    expect(
      (await f.repo.check(1)).results.single.errors,
      contains(contains('未明确返回')),
    );
    allowed = true;
    await confirm();
    allowed = false;
    await queue().tick();
    expect(job().message, contains('不允许更新'));
    expect(f.calls('push'), isEmpty);
  });

  test('OPPO 详情驳回和撤回分别提示，不展示原始意见或认作在架', () async {
    final a = await f.account(Market.oppo);
    var reason = 'synthetic-private';
    f.intercept = (r) async => r.url.path.endsWith('/app/info')
        ? reply({
            'errno': 0,
            'data': {
              'pkg_name': pkg,
              'app_name': name,
              'version_code': 25,
              'audit_status': '444',
              'audit_status_name': '审核不通过',
              'refuse_reason': reason,
              'update_info_check': 0,
            },
          })
        : null;
    final rejected = await f.live.lookup(a, pkg);
    expect(rejected.block, contains('构建 25 已驳回'));
    expect(rejected.block, isNot(contains(reason)));
    expect(rejected.onlineBuild, isEmpty);
    expect(
      () => rejected.requireReady(
        Market.oppo,
        PublishAction.automatic,
        null,
        a.id,
        a.revision,
        {},
      ),
      throwsA(isA<StoreFailure>()),
    );
    reason = '开发者撤回审核';
    final withdrawn = await f.live.lookup(a, pkg);
    expect(withdrawn.block, contains('已撤回'));
    expect(withdrawn.data['busy'], isTrue);
  });

  test('荣耀缺少历史申请 ID 仍可核验已绑定账号，申请变化后须重新预检', () async {
    await f.bindOnline(Market.honor, await f.add('pine.apk', apk()));
    final account = f.accounts.state.accounts.single;
    final link = f.accounts.state.links.single;
    final key = (identity: link.target.identity, market: Market.honor);
    final current = {'versionCode': 2, 'auditResult': 1};
    f.intercept = (r) async => r.url.path.endsWith('/get-app-current-release')
        ? reply({'code': 0, 'data': current})
        : null;
    final verified = await f.accounts.verify(1, {
      key: account,
    }, authorize: false);
    expect(verified.errors, isEmpty);
    expect(verified.results[key]!.build, '1');
    final check = (await f.repo.check(1)).included.single;
    current['releaseId'] = 42;
    final changed = (await f.repo.check(1)).included.single;
    expect(changed.listing!.matchesStamp(check.listing!.stamp), isFalse);
    expect(f.calls('file-upload'), isEmpty);
    expect(f.calls('submit-audit'), isEmpty);
  });

  test('荣耀在架和已通过的申请分别核对，不能重复提交已通过的构建', () async {
    await f.bindOnline(Market.honor, await f.add('pine.apk', apk(code: 494)));
    var build = 478;
    var audit = 1;
    f.intercept = (r) async {
      if (r.url.path.endsWith('/get-app-detail')) {
        final response = object(f.respond(r));
        object(response['data'])['releaseInfo'] = {
          'versionCode': 392,
          'versionName': '3.1.32',
        };
        return reply(response);
      }
      return r.url.path.endsWith('/get-app-current-release')
          ? reply({
              'code': 0,
              'data': {
                'releaseId': 'same',
                'versionCode': build,
                'versionName': '3.2.33',
                'auditResult': audit,
              },
            })
          : null;
    };
    final listing = (await f.repo.check(1)).included.single.listing!;
    expect(listing.onlineBuild, '392');
    expect(listing.onlineVersion, '3.1.32');
    expect(listing.data['currentBuild'], '478');
    build = 494;
    final changed = (await f.repo.check(1)).results.single;
    expect(changed.errors.single, contains('已审核通过的构建 494'));
    expect(changed.listing!.matchesStamp(listing.stamp), isFalse);
    build = 478;
    for (audit in [0, 3, 9]) {
      final pending = (await f.repo.check(1)).results.single;
      expect(pending.eligible, isFalse);
      expect(pending.listing!.onlineBuild, '392');
      expect(pending.listing!.matchesStamp(listing.stamp), isFalse);
    }
    expect(f.calls('file-upload'), isEmpty);
  });

  test('荣耀编辑中的申请允许空草稿和同一安装包，保护其他草稿', () async {
    final file = await f.add('pine.apk', apk());
    await f.bindOnline(Market.honor, file);
    int? build;
    String? hash;
    f.intercept = (r) async {
      if (r.url.path.endsWith('/get-app-detail')) {
        final response = object(f.respond(r));
        object(response['data'])['fileInfo'] = [
          if (hash != null) {'fileType': 100, 'fileSha256': hash},
        ];
        return reply(response);
      }
      return r.url.path.endsWith('/get-app-current-release')
          ? reply({
              'code': 0,
              'data': {
                'releaseId': 'draft',
                'versionCode': build,
                'auditResult': 4,
              },
            })
          : null;
    };
    expect((await f.repo.check(1)).included, hasLength(1));
    build = 25;
    hash = file.hash.toUpperCase();
    expect((await f.repo.check(1)).included, hasLength(1));
    hash = '0' * 64;
    expect((await f.repo.check(1)).included, isEmpty);
    hash = null;
    build = 26;
    expect((await f.repo.check(1)).included, isEmpty);
    expect(f.calls('file-upload'), isEmpty);
  });

  test('荣耀定时待发布和未完成的分阶段发布阻止提审，入队后复核', () async {
    await f.bindOnline(Market.honor, await f.add('pine.apk', apk()));
    var time = '2099-01-01T01:01:01+0800';
    var status = 4;
    f.intercept = (r) async {
      if (r.url.path.endsWith('/get-app-detail')) {
        final response = object(f.respond(r));
        object(response['data'])['publishInfo'] = {
          'releaseType': 2,
          'releaseTime': time,
        };
        return reply(response);
      }
      return r.url.path.endsWith('/get-phased-release-info')
          ? reply({
              'code': 0,
              'data': {'releaseStatus': status},
            })
          : null;
    };
    expect(
      (await f.repo.check(1)).results.single.errors.single,
      contains('定时待发布'),
    );
    time = '2020-01-01T01:01:01+0800';
    for (status in [1, 2, 3, 99]) {
      expect((await f.repo.check(1)).included, isEmpty);
    }
    status = 4;
    await confirm();
    status = 2;
    await queue().tick();
    expect(f.calls('get-file-upload-url'), isEmpty);
    expect(f.calls('submit-audit'), isEmpty);
  });

  test('Apple 区分鉴权失败和应用权限不足，不回显响应内容', () async {
    final a = await f.account(Market.apple);
    for (final status in [401, 403]) {
      f.intercept = (_) async => http.Response('synthetic-private', status);
      await expectLater(
        f.live.lookup(a, pkg),
        throwsA(
          isA<StoreFailure>()
              .having((e) => e.refused, '拒绝', isTrue)
              .having(
                (e) => e.message,
                '提示',
                allOf(
                  contains('$status'),
                  contains(status == 401 ? '个人密钥' : '应用访问权限'),
                  isNot(contains('synthetic-private')),
                ),
              ),
        ),
      );
    }
    expect(f.calls('apps'), hasLength(2));
  });

  test('Apple 个人密钥按数字 ID 查询，核对包标识后才读取版本', () async {
    final a = await f.account(Market.apple, personal: true);
    final info = await f.live.lookup(a, pkg, remote: '123');
    expect(info.app.identifier, pkg);
    final request = f.calls('apps').single;
    expect(request.url.queryParameters, {'filter[id]': '123'});
    final payload = request.headers['authorization']!.split('.')[1];
    final claims = object(
      jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload)))),
    );
    expect(claims['sub'], 'user');
    expect(claims.containsKey('iss'), isFalse);
    f.requests.clear();
    await expectLater(
      f.live.lookup(a, 'cn.example.other', remote: '123'),
      throwsA(isA<StoreFailure>()),
    );
    expect(f.requests.single.url.path, '/v1/apps');
    await expectLater(
      f.live.lookup(a, pkg, remote: '456'),
      throwsA(isA<StoreFailure>()),
    );
    expect(f.calls('appStoreVersions'), isEmpty);
    await expectLater(
      f.live.lookup(a, pkg, remote: pkg),
      throwsA(isA<StoreFailure>()),
    );
    expect(f.requests, hasLength(2));
  });

  test('Apple 翻页保留原筛选条件，后续页的审核项目仍阻止发布', () async {
    final a = await f.account(Market.apple, personal: true);
    f.intercept = (r) async {
      if (r.url.path == '/v1/apps' &&
          !r.url.queryParameters.containsKey('cursor')) {
        return reply({
          'data': <Json>[],
          'meta': {
            'paging': {'nextCursor': 'apps2', 'total': 1, 'limit': 1},
          },
        });
      }
      if (r.url.path != '/v1/reviewSubmissions') return null;
      if (r.url.queryParameters.containsKey('cursor')) {
        return reply({
          'data': [
            {'id': 'pending'},
          ],
        });
      }
      return reply({
        'data': <Json>[],
        'links': {'next': '?cursor=page%2B2%3D&filter[app]=999'},
      });
    };
    final info = await f.live.lookup(a, pkg);
    expect(info.version, '1.0');
    expect(info.block, contains('待处理'));
    expect(f.calls('apps').last.url.queryParameters, {
      'filter[bundleId]': pkg,
      'cursor': 'apps2',
    });
    final calls = f.calls('reviewSubmissions');
    expect(calls, hasLength(2));
    expect(calls.last.url.queryParameters, {
      ...calls.first.url.queryParameters,
      'cursor': 'page+2=',
    });
    expect(f.requests.every((r) => r.method == 'GET'), isTrue);
  });

  Json published(
    String version, {
    String platform = 'IOS',
    String state = 'READY_FOR_DISTRIBUTION',
  }) => {
    'id': 'v${version.replaceAll('.', '_')}',
    'attributes': {
      'platform': platform,
      'appVersionState': state,
      'versionString': version,
    },
  };

  test('Apple 按数字选出跨页最高可分发版本，版本 ID 与版本号来自同一条记录', () async {
    final a = await f.account(Market.apple);
    f.intercept = (r) async {
      final query = r.url.queryParameters;
      if (query['filter[appVersionState]'] != 'READY_FOR_DISTRIBUTION') {
        return null;
      }
      if (query.containsKey('cursor')) {
        return reply({
          'data': [published('2.10'), published('2.3.9')],
        });
      }
      return reply({
        'data': [published('2.9.9'), published('1.5')],
        'links': {'next': '?cursor=page2'},
      });
    };
    final result = await f.live.lookup(a, pkg);
    expect(result.version, '2.10');
    expect(result.data['versionId'], 'v2_10');
    expect(result.block, isEmpty);
    expect(f.requests.every((r) => r.method == 'GET'), isTrue);
  });

  test('Apple 无上架版本、最高版本冲突、格式或状态不符时不继续查询', () async {
    final a = await f.account(Market.apple);
    for (final (versions, reason) in <(List<Json>, String)>[
      ([], '未找到'),
      ([published('2.0'), published('2.0.0')], '最高版本'),
      ([published('1.0'), published('invalid')], '无法比较'),
      ([published('2.0', platform: 'MAC_OS')], '平台'),
      ([published('2.0', state: 'IN_REVIEW')], '状态'),
    ]) {
      f.intercept = (r) async => r.url.path.endsWith('/appStoreVersions')
          ? reply({'data': versions})
          : null;
      await expectLater(
        f.live.lookup(a, pkg),
        throwsA(
          isA<StoreFailure>().having((e) => e.message, '原因', contains(reason)),
        ),
      );
    }
    expect(f.calls('reviewSubmissions'), isEmpty);
  });

  test('Apple 按完整 Bundle ID 选出唯一匹配项，忽略相似应用', () async {
    final a = await f.account(Market.apple);
    f.intercept = (r) async {
      if (r.url.path != '/v1/apps') return null;
      return reply({
        'data': [
          {
            'id': '456',
            'attributes': {'bundleId': '$pkg.extra'},
          },
          ...rows(object(f.respond(r))['data']),
        ],
      });
    };
    expect((await f.live.lookup(a, pkg)).app.remoteId, '123');
    expect(
      f.calls('appStoreVersions').first.url.path,
      '/v1/apps/123/appStoreVersions',
    );
    await expectLater(
      f.live.lookup(a, 'cn.example.different'),
      throwsA(isA<StoreFailure>()),
    );
    expect(f.requests.last.url.path, '/v1/apps');
  });

  test('Apple 跨页返回多个完全匹配的应用时不使用第一页的结果', () async {
    final a = await f.account(Market.apple);
    f.intercept = (r) async => reply({
      ...object(f.respond(r)),
      if (!r.url.queryParameters.containsKey('cursor'))
        'links': {
          'next': 'https://api.appstoreconnect.apple.com/v1/apps?cursor=next',
        },
    });
    await expectLater(
      f.live.lookup(a, pkg),
      throwsA(
        isA<StoreFailure>().having((e) => e.message, '原因', contains('多个应用')),
      ),
    );
    expect(f.requests, hasLength(2));
  });

  test('Apple 分页链接越界、游标循环或缺页时停止查询', () async {
    final a = await f.account(Market.apple);
    for (final (next, count) in [
      ('https://other.invalid/v1/apps?cursor=next', 1),
      ('/v1/builds?cursor=next', 1),
      ('?cursor=', 1),
      ('?cursor=loop', 2),
      (null, 1),
    ]) {
      f.requests.clear();
      f.intercept = (r) async => reply({
        ...object(f.respond(r)),
        'links': {'next': next},
        'meta': {
          'paging': {'total': 3, 'limit': 1},
        },
      });
      await expectLater(f.live.lookup(a, pkg), throwsA(isA<StoreFailure>()));
      expect(f.requests, hasLength(count), reason: next);
    }
  });

  test('Apple 查询无结果、多条结果和回包异常均给出具体原因，不绑定', () async {
    final a = await f.account(Market.apple);
    final file = await f.add('pine.ipa', ipa());
    final target = (appId: file.appId!, identity: file.info.identity);
    for (final (data, reason) in <(List<Json>?, String)>[
      ([], 'Bundle ID'),
      (
        [
          for (final id in ['123', '456'])
            {
              'id': id,
              'attributes': {'bundleId': pkg},
            },
        ],
        '多个应用',
      ),
      (null, '响应'),
    ]) {
      f.intercept = (_) async => reply({'data': data});
      await expectLater(
        f.accounts.query(a, target),
        throwsA(
          isA<AccountError>().having((e) => e.message, '原因', contains(reason)),
        ),
      );
    }
    expect(f.requests, hasLength(3));
    for (final r in f.requests) {
      expect(r.method, 'GET');
      expect(r.url.queryParameters, {'filter[bundleId]': pkg});
    }
    expect(f.accounts.state.links, isEmpty);
  });

  test('Apple 无法签名时提示检查 .p8 文件，不发送请求', () async {
    final id = await f.accounts.save(
      alias: 'test',
      market: Market.apple,
      fields: credentials(Market.apple),
    );
    f.accounts.connect(f.accounts.state.find(id)!, true);
    await expectLater(
      f.live.lookup(f.accounts.state.find(id)!, pkg),
      throwsA(
        isA<StoreFailure>().having((e) => e.message, '原因', contains('.p8')),
      ),
    );
    expect(f.requests, isEmpty);
  });

  test('批次隔离，Apple 仅上传，华为等待解析，移出不支持仅上传的小米后重检', () async {
    final p = await f.add('pine.apk', apk());
    final ios = await f.add('pine.ipa', ipa(), appId: 1);
    await f.bindOnline(Market.apple, ios, action: PublishAction.upload);
    await f.bindOnline(Market.huawei, p);
    await f.bindOnline(Market.xiaomi, p, action: PublishAction.upload);
    final check = await f.repo.check(1);
    expect(check.results.last.skip, isTrue);
    await expectLater(
      f.repo.confirm(check, acceptSignature: false, acceptVersion: true),
      throwsA(isA<DraftError>()),
    );
    await expectLater(
      f.repo.confirm(check, acceptSignature: true, acceptVersion: true),
      throwsA(isA<DraftError>()),
    );
    final draft = f.repo.read(1);
    expect(draft.rows, hasLength(3));
    draft.rows.removeWhere((r) => r.market == Market.xiaomi);
    f.repo.save(draft);
    await confirm(count: 2);
    expect(f.repo.read(1).rows, isEmpty);
    final q = queue();
    await q.tick();
    await q.tick();
    expect(q.tasks.job(2).due - q.now, greaterThan(110000));
    expect(f.calls('app-submit'), isEmpty);
    await f.local.close();
    f.open();
    advance();
    await queue().tick();
    expect(job().phase, TaskPhase.staged);
    expect(queue().tasks.job(2).phase, TaskPhase.submitted);
    expect(f.calls('app-file-info'), hasLength(1));
    expect(f.calls('app-submit'), hasLength(1));
    expect(f.calls('file'), hasLength(1));
    expect(f.calls('push'), isEmpty);
    expect(
      f.calls('appStoreVersions').where((r) => r.method != 'GET'),
      isEmpty,
    );
    expect(f.calls('part'), hasLength(2));
  });

  test('已送达的 Apple 构建不能用来重放结果未知的版本写入', () async {
    await prepare(Market.apple);
    await queue().tick();
    advance();
    await queue().tick();
    f.intercept = (r) async =>
        r.method == 'POST' && r.url.path.endsWith('appStoreVersions')
        ? http.Response('{', 200)
        : null;
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    await f.local.close();
    f.open();
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    queue().retry(1);
    queue().cancel(1);
    expect(queue().tasks.protected, contains(job().files.first.hash));
    expect(
      () => queue().resolveManually(1, pkg, 'wrong', submitted: false),
      throwsA(isA<DraftError>()),
    );
    queue().resolveManually(1, pkg, '42.1', submitted: false);
    expect(job().phase, TaskPhase.cancelled);
    expect(
      f.calls('appStoreVersions').where((r) => r.method == 'POST'),
      hasLength(1),
    );
  });

  test('Apple 关联审核范围变化时不提交，手动放行另需确认', () async {
    await prepare(Market.apple, PublishAction.manual);
    f.intercept = (r) async => r.url.path.endsWith('/items')
        ? reply({
            'data': [
              {'id': 'line'},
              {'id': 'unexpected'},
            ],
          })
        : null;
    for (int i = 0; i < 3; i++) {
      advance();
      await queue().tick();
    }
    expect(job().phase, TaskPhase.unknown);
    expect(f.calls('review'), isEmpty);
    final api = await f.live.open(f.accounts.state.find(1)!);
    addTearDown(api.close);
    api.beforeWrite = () {};
    await expectLater(
      api.releaseApple('123', 'version', build: 'build', confirmed: false),
      throwsA(isA<StoreFailure>()),
    );
    expect(
      await api.releaseApple('123', 'version', build: 'build', confirmed: true),
      'release',
    );
    expect(f.calls('appStoreVersionReleaseRequests'), hasLength(1));
  });

  test('小米双包与图标一次推送，响应丢失只允许人工核对', () async {
    final p = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/a.so': [1],
    });
    await f.add('64.apk', {
      ...apk(),
      'lib/arm64-v8a/a.so': [2],
    });
    await f.bindOnline(Market.xiaomi, p);
    await confirm();
    f.intercept = (r) async {
      if (r.url.path.endsWith('/push')) {
        throw http.ClientException('fixture-secret');
      }
      return null;
    };
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    expect(job().message, isNot(contains(key)));
    queue().reconcile(1);
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    final text = body(f.calls('push').single);
    for (final part in ['apk', 'secondApk', 'icon']) {
      expect(text, contains('name="$part"'));
    }
    expect(
      () => queue().resolveManually(1, pkg, '25', submitted: true),
      throwsA(isA<DraftError>()),
    );
    queue().resolveManually(1, pkg, '25 / 25', submitted: true);
    expect(job().phase, TaskPhase.submitted);
  });

  test('OPPO 失败缺少归属，保留待核实且不重发', () async {
    await prepare(Market.oppo);
    await queue().tick();
    await queue().tick();
    f.intercept = (r) async => r.url.path.endsWith('/task-state')
        ? reply({
            'errno': 0,
            'data': {'task_state': 3},
          })
        : null;
    advance();
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    expect(f.calls('upd'), hasLength(1));
  });

  test('旧确认按原始顺序核实，不能用新版规则放宽匹配', () {
    const data = {'z': '1', 'a': '2'};
    final raw = jsonEncode([
      '123',
      pkg,
      name,
      '1',
      '1',
      '',
      <String, String>{},
      data,
    ]);
    final old = sha256.convert(utf8.encode(raw)).toString();
    Listing listing(Json fields) => Listing(
      (identifier: pkg, remoteId: '123', name: name),
      '1',
      '1',
      fields,
    );
    expect(listing(data).matchesStamp(old), isTrue);
    expect(listing({'a': '2', 'z': '1'}).matchesStamp(old), isFalse);
    expect(listing(data).matchesStamp('v2:$old'), isFalse);
  });

  test('资料指纹忽略映射键序，保留列表顺序和实际值', () {
    String stamp(Json data) => Listing(
      (identifier: pkg, remoteId: '123', name: name),
      '1',
      '1',
      data,
    ).stamp;
    final original = stamp({
      'lang': {'en': 'a', 'ja': 'b'},
      'files': [1, 2],
    });
    expect(
      stamp({
        'files': [1, 2],
        'lang': {'ja': 'b', 'en': 'a'},
      }),
      original,
    );
    expect(
      stamp({
        'lang': {'en': 'a', 'ja': 'b'},
        'files': [2, 1],
      }),
      isNot(original),
    );
    expect(
      stamp({
        'lang': {'en': 'x', 'ja': 'b'},
        'files': [1, 2],
      }),
      isNot(original),
    );
  });

  test('华为提审同码错误保留建议，不重复关联或提审', () async {
    await prepare();
    f.intercept = (r) async => r.url.path.endsWith('/app-submit')
        ? reply({
            'ret': {
              'code': 204144660,
              'msg': 'registeredEntity can not be empty. token=fake',
            },
          })
        : null;
    for (var i = 0; i < 3; i++) {
      advance();
      await queue().tick();
    }
    expect(job().message, contains('备案主体'));
    expect(job().phase, TaskPhase.unknown);
    queue().retry(1);
    await queue().tick();
    expect(f.calls('app-file-info'), hasLength(1));
    expect(f.calls('app-submit'), hasLength(1));
    expect(
      queue().events(1).map((e) => e.text).join(),
      isNot(contains('fake')),
    );
  });

  test('OPPO 停止后待核实限流到期前不手查，重启后重复限流继续等待', () async {
    await prepare(Market.oppo);
    await queue().tick();
    await queue().tick();
    queue().cancel(1);
    advance();
    var time = DateTime.now();
    ReleaseQueue open() =>
        ReleaseQueue(f.store, live: f.live, clock: () => time);
    var q = open();
    f.intercept = (r) async => r.url.path.endsWith('/task-state')
        ? http.Response('', 429, headers: {'retry-after': '180'})
        : null;
    for (var i = 1; i <= 2; i++) {
      await q.tick();
      expect(job().phase, TaskPhase.unknown);
      expect(job().due, q.now + 180000);
      expect(() => q.reconcile(1), throwsA(isA<DraftError>()));
      q.close();
      await f.local.close();
      f.open();
      q = open();
      time = time.add(const Duration(seconds: 179));
      await q.tick();
      expect(() => q.reconcile(1), throwsA(isA<DraftError>()));
      expect(f.calls('task-state'), hasLength(i));
      time = time.add(const Duration(seconds: 1));
    }
    f.intercept = null;
    q.reconcile(1);
    await q.tick();
    expect(f.calls('task-state'), hasLength(3));
    expect(f.calls('upd'), hasLength(1));
    expect(job().phase, TaskPhase.submitted);
    q.close();
  });

  test('OPPO 异步任务失败不重放更新', () async {
    await prepare(Market.oppo);
    await queue().tick();
    await queue().tick();
    expect(job().phase, TaskPhase.processing);
    f.intercept = (r) async => r.url.path.endsWith('/task-state')
        ? reply({
            'errno': 0,
            'data': {'pkg_name': pkg, 'version_code': 25, 'task_state': 3},
          })
        : null;
    advance();
    await queue().tick();
    expect(job().phase, TaskPhase.taskFailed);
    expect(job().message, contains('处理失败'));
    queue().retry(1);
    await queue().tick();
    queue().cancel(1);
    expect(job().phase, TaskPhase.cancelled);
    expect(f.calls('upd'), hasLength(1));
  });

  for (final legacy in [false, true]) {
    test('OPPO 已取消且明确失败后可换包，旧库=$legacy', () async {
      await prepare(Market.oppo);
      await queue().tick();
      await queue().tick();
      if (legacy) {
        queue().tasks.db.execute(
          "UPDATE release_jobs SET stopped=1,phase='taskFailed'",
        );
        await f.local.close();
        f.open();
      } else {
        f.intercept = (r) async {
          if (!r.url.path.endsWith('/task-state')) return null;
          queue().cancel(1);
          return reply({
            'errno': 0,
            'data': {'pkg_name': pkg, 'version_code': 25, 'task_state': 3},
          });
        };
        advance();
      }
      await queue().tick();
      expect(job().phase, TaskPhase.cancelled);
      expect(job().message, contains('失败'));
      final revision = job().revision;
      await f.local.close();
      f.open();
      await queue().tick();
      expect(job().revision, revision);
      final file = await f.add('fixed.apk', apk(code: 26));
      final draft = f.repo.read(1)..notes = '修正上次发布问题';
      draft.rows.add(
        sampleTarget(
            f.accounts.state.links.single,
            f.accounts.state.accounts.single,
            f.repo.library,
          )
          ..first = file.hash
          ..action = PublishAction.automatic
          ..extras['test_desc'] = '无需测试账号',
      );
      f.repo.save(draft);
      await confirm();
      expect(f.calls('upd'), hasLength(1));
    });
  }

  test('荣耀返回其他文件名时不传包、不提审', () async {
    await prepare(Market.honor);
    f.intercept = (r) async => r.url.path.endsWith('get-file-upload-url')
        ? reply({
            'code': 0,
            'data': [
              {
                'fileName': 'other.apk',
                'expireTime': 4070908800,
                'objectId': '88',
                'uploadUrl': 'https://appmarket-openapi-drcn.cloud.honor.com/openapi/v1/publish/file-upload?appId=123&objectId=88',
              },
            ],
          })
        : null;
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    expect(f.calls('file-upload'), isEmpty);
    expect(f.calls('submit-audit'), isEmpty);
  });
  test('真实账号撤销授权后不允许执行已确认任务', () async {
    await prepare();
    final before = f.requests.length;
    f.accounts.connect(f.accounts.state.find(1)!, false);
    await queue().tick();
    expect(job().phase, TaskPhase.blocked);
    expect(f.requests.length, before);
  });

  test('远端版本变化使旧确认失效，重复点击无法再入队', () async {
    await f.bindOnline(Market.huawei, await f.add('pine.apk', apk()));
    final report = await f.repo.check(1);
    Future<int> submit() =>
        f.repo.confirm(report, acceptSignature: true, acceptVersion: true);
    f.previous = 2;
    await expectLater(submit(), throwsA(isA<DraftError>()));
    f.previous = 1;
    await submit();
    await expectLater(submit(), throwsA(isA<DraftError>()));
    expect(queue().tasks.batches(), hasLength(1));
    expect(f.calls('file'), isEmpty);
  });

  test('关闭会话同时释放队列外的客户端，重开后旧连接不可复用', () async {
    final account = await f.account(Market.huawei);
    final access = f.accounts.live!;
    final client = await access.open(account);
    expect(client.closed, isFalse);
    await f.local.close();
    expect(client.closed, isTrue);
    expect(client.guard, throwsA(isA<StoreFailure>()));
    await expectLater(access.open(account), throwsA(isA<StoreFailure>()));
    client.close();
    f.open();
    final reopened = f.accounts.live!;
    expect(reopened, isNot(same(access)));
    final next = await reopened.open(f.accounts.state.find(account.id)!);
    expect(next.closed, isFalse);
    next.close();
    expect(f.requests, isEmpty);
  });

  test('令牌按账号复用，拒绝后再授权；上传地址须匹配渠道', () async {
    final a = await f.account(Market.huawei);
    final store = f.live;
    expect(f.requests, isEmpty);
    await Future.wait([store.lookup(a, pkg), store.lookup(a, pkg)]);
    expect(f.calls('token'), hasLength(1));
    for (final status in [401, 403]) {
      f.intercept = (r) async => r.url.path.endsWith('/appid-list')
          ? http.Response(key, status)
          : null;
      await expectLater(store.lookup(a, pkg), throwsA(isA<StoreFailure>()));
      f.intercept = null;
      await store.lookup(a, pkg);
    }
    expect(f.calls('token'), hasLength(3));
    final api = await store.open(a);
    addTearDown(api.close);
    for (final url in [
      'https://myhuaweicloud.com.example.org',
      'http://obs.myhuaweicloud.com',
      'https://user@huawei.com',
      'https://huawei.com:4000',
    ]) {
      expect(() => api.destination(url), throwsA(isA<StoreFailure>()));
    }
  });

  test('429 按服务端间隔等待，不绕过限流', () async {
    await prepare();
    f.intercept = (r) async => r.method == 'PUT'
        ? http.Response('', 429, headers: {'retry-after': '180'})
        : null;
    await queue().tick();
    expect(job().phase, TaskPhase.waiting);
    expect(job().due - queue().now, greaterThan(175000));
    expect(() => queue().retry(1), throwsA(isA<DraftError>()));
    await queue().tick();
    expect(f.calls('file'), hasLength(1));
  });

  test('运行中暂存过期进入待确认，暂停期间不调度且不擅自重传', () async {
    await prepare(Market.vivo, PublishAction.upload);
    final q = queue();
    await q.tick();
    expect(job().phase, TaskPhase.staged);
    final count = f.requests.length;
    q.pause(1, true);
    f.store.tasks.db.execute('UPDATE release_files SET expires=1 WHERE job=1');
    await q.tick();
    expect(job().phase, TaskPhase.staged);
    q.pause(1, false);
    await q.tick();
    expect(job().phase, TaskPhase.expired);
    expect(q.tasks.dueJobs(q.now), isEmpty);
    await q.tick();
    expect(f.requests, hasLength(count));
    expect(f.packages.protected, contains(job().files.single.hash));
  });

  test('vivo 暂存重启需核实，过期确认后仅重传失效文件，再确认才能提审', () async {
    await prepare(Market.vivo, PublishAction.upload);
    await queue().tick();
    expect(job().phase, TaskPhase.staged);
    await f.local.close();
    f.open();
    final q = queue();
    await q.tick();
    expect(job().phase, TaskPhase.verifyReceipt);
    final hash = job().files.single.hash;
    q.verifyFile(1, hash, valid: false);
    await q.tick();
    expect(job().phase, TaskPhase.expired);
    q.reupload(1);
    await q.tick();
    expect(job().phase, TaskPhase.staged);
    expect(
      f.calls('rest').where((r) => body(r).contains('app.upload.apk.app')),
      hasLength(2),
    );
    q.submit(
      1,
      PublishAction.automatic,
      '这是新版本说明',
      details: {'compatibleDevice': '2'},
    );
    expect(object(job().input['extras'])['compatibleDevice'], '2');
    await q.tick();
    expect(job().phase, TaskPhase.submitted);
    expect(
      f.calls('rest').where((r) => body(r).contains('app.sync.update.app')),
      hasLength(1),
    );
  });

  test('应用宝更新响应不明，重启只查，不能取消解锁', () async {
    final file = await f.add('pine.apk', apk());
    f.store.tasks.db.execute('UPDATE packages SET used=0');
    await f.local.close();
    f.open();
    final approved = f.packages
        .preview((mode: CleanupMode.days, limit: 1))
        .map((p) => p.hash)
        .toSet();
    expect(approved, {file.hash});
    void checkProtected() {
      f.packages.clean(approved);
      expect(f.store.copy(file.hash).existsSync(), isTrue);
      expect(f.packages.protected, contains(file.hash));
    }

    await f.bindOnline(Market.tencent, file, action: PublishAction.automatic);
    checkProtected();
    await confirm();
    checkProtected();
    f.intercept = (r) async => r.url.path.endsWith('/update_app')
        ? http.Response('not json', 200)
        : null;
    await queue().tick();
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    queue().cancel(1);
    checkProtected();
    await f.local.close();
    f.open();
    await queue().tick();
    expect(job().phase, TaskPhase.unknown);
    checkProtected();
    expect(f.calls('update_app'), hasLength(1));
    expect(f.calls('file'), hasLength(1));
    final target = job();
    queue().resolveManually(
      target.id,
      target.identifier,
      target.files.first.build,
      submitted: false,
    );
    f.packages.clean(approved);
    expect(f.store.copy(file.hash).existsSync(), isFalse);
  });

  test('大文件按需分块，提前停止读取不汇报整包完成', () async {
    const size = 64 * 1024 * 1024;
    final source = File('${f.root.path}/large.bin');
    final out = source.openSync(mode: FileMode.write);
    try {
      out.truncateSync(size);
    } finally {
      out.closeSync();
    }
    final file = TransferFile('test', 'large.apk', 'single', '1', '1', size);
    var progress = 0;
    final stream = PackageBody(file, source, (_, n) => progress = n);
    final first = await stream.read().take(3).toList();
    expect(first.expand((b) => b).length, lessThan(size));
    expect(progress, inInclusiveRange(1, size - 1));
    expect(
      await stream.read(size - 10).expand((b) => b).toList(),
      Uint8List(10),
    );
    expect(progress, size);
  });

  test('传输中暂停并取消只允许查回执，不能意外送审', () async {
    await prepare(Market.honor);
    final entered = Completer<void>(), release = Completer<void>();
    f.intercept = (r) async {
      if (r.url.path.endsWith('/file-upload')) {
        entered.complete();
        await release.future;
        throw TimeoutException('private-url');
      }
      return null;
    };
    final q = queue();
    final pending = q.tick();
    await entered.future.timeout(const Duration(seconds: 5));
    expect(job().phase, TaskPhase.sending);
    q.pause(1, true, target: 1);
    q.cancel(1);
    release.complete();
    await pending;
    q.reconcile(1);
    await q.tick();
    expect(job().phase, TaskPhase.unknown);
    expect(f.calls('file-upload'), hasLength(1));
    expect(f.calls('submit-audit'), isEmpty);
  });

  test('iOS 旧版本阻断，商店处理未完成不能修改版本或提审', () async {
    await f.bindOnline(Market.apple, await f.add('pine.ipa', ipa()));
    f.intercept = (r) async =>
        r.url.queryParameters['filter[appVersionState]'] ==
            'READY_FOR_DISTRIBUTION'
        ? reply({
            'data': [published('1.0'), published('2.10')],
          })
        : null;
    expect((await f.repo.check(1)).included, isEmpty);
    f.intercept = null;
    await confirm();
    await queue().tick();
    f.intercept = (r) async {
      if (r.url.path.endsWith('/upload')) {
        final res = object(f.respond(r));
        object(object(res['data'])['attributes'])['state'] = {
          'state': 'PROCESSING',
        };
        return reply(res);
      }
      return null;
    };
    advance();
    await queue().tick();
    expect(job().phase, TaskPhase.processing);
    expect(
      f.calls('appStoreVersions').where((r) => r.method == 'POST'),
      isEmpty,
    );
  });

  for (final market in Market.values) {
    test('${market.label} 拒绝授权、限流或响应损坏时不绑定', () async {
      final account = await f.account(market);
      for (final resp in [
        http.Response(key, 403),
        http.Response('', 429),
        http.Response('{', 200),
      ]) {
        f.intercept = (_) async => resp;
        await expectLater(
          f.live.lookup(account, pkg),
          throwsA(isA<StoreFailure>()),
        );
      }
      expect(f.accounts.state.links, isEmpty);
      expect(queue().tasks.pending, isEmpty);
    });
  }

  test('真实仅上传记录不可改为自动提审', () async {
    await prepare(Market.honor, PublishAction.upload);
    final db = queue().tasks.db;
    db.execute("UPDATE release_jobs SET action='automatic' WHERE id=1");
    expect(job, throwsA(isA<DraftError>()));
    expect(f.calls('file-upload'), isEmpty);
  });

  for (final market in [Market.oppo, Market.tencent, Market.vivo]) {
    test('${market.label} 双包分别上传并在同一请求引用对应架构', () async {
      final p = await f.add('32.apk', {
        ...apk(),
        'lib/armeabi-v7a/a.so': [1],
      });
      final p64 = await f.add('64.apk', {
        ...apk(),
        'lib/arm64-v8a/a.so': [2],
      });
      final hashes = {'32': p.hash, '64': p64.hash};
      await f.bindOnline(market, p);
      final draft = f.repo.read(1);
      draft.rows.single
        ..dual = true
        ..suggest(f.repo.library, 1);
      f.repo.save(draft);
      await confirm();
      int uploads = 0;
      f.intercept = (r) async {
        final route = r.url.pathSegments.last;
        if (route == 'get-upload-url') {
          uploads++;
          return reply({
            'errno': 0,
            'data': {
              'upload_url': 'https://upload.heytap.com/post',
              'sign': 'ticket-$uploads',
            },
          });
        }
        if (route == 'post') {
          return reply({
            'errno': 0,
            'data': {'url': 'https://files.heytap.com/$uploads.apk'},
          });
        }
        if (route == 'get_file_upload_info') {
          uploads++;
          return reply({
            'ret': 0,
            'serial_number': 'file-$uploads',
            'pre_sign_url': 'https://cos.myqcloud.com/file?sign=$uploads',
          });
        }
        if (route == 'rest') {
          final text = body(r);
          if (text.contains('app.upload.apk.app.')) {
            final role = text.contains('app.upload.apk.app.32') ? '32' : '64';
            uploads++;
            final digest = md5.convert(
              f.store.copy(hashes[role]!).readAsBytesSync(),
            );
            return reply({
              'code': 0,
              'data': {
                'packageName': pkg,
                'versionCode': 25,
                'fileMd5': digest.toString(),
                'serialnumber': 'file-$role',
              },
            });
          }
          if (text.contains('app.sync.update.subpackage.app')) {
            return reply({'code': 0});
          }
        }
        return null;
      };
      for (int i = 0; i < 4; i++) {
        advance();
        await queue().tick();
      }
      expect(job().phase, TaskPhase.submitted, reason: job().message);
      expect(uploads, 2);
      expect(job().files.map((v) => v.role), ['32', '64']);
      if (market == Market.oppo) {
        final upload = f.calls('post').toList();
        expect(body(upload.first), contains('ticket-1'));
        expect(body(upload.last), contains('ticket-2'));
        final files = rows(
          jsonDecode(f.calls('upd').single.bodyFields['apk_url']!),
        );
        expect(files.map((v) => v['cpu_code']), [32, 64]);
        expect(files.first['url'], endsWith('/1.apk'));
        expect(files.last['url'], endsWith('/2.apk'));
      } else if (market == Market.tencent) {
        final fields = f.calls('update_app').single.bodyFields;
        expect(fields['apk32_file_serial_number'], 'file-1');
        expect(fields['apk64_file_serial_number'], 'file-2');
      } else {
        final fields = f
            .calls('rest')
            .where((r) => body(r).contains('app.sync.update.subpackage.app'))
            .single
            .bodyFields;
        expect(fields['apk32'], 'file-32');
        expect(fields['apk64'], 'file-64');
      }
    });
  }

  test('查询期间撤权使迟到的响应失效，重新启用后旧证据不可用', () async {
    final p = await f.add('pine.apk', apk());
    final a = await f.account(Market.huawei);
    final target = (appId: 1, identity: p.info.identity);
    final original = await f.accounts.query(a, target);
    final entered = Completer<void>(), resume = Completer<void>();
    f.intercept = (r) async {
      if (r.url.path.endsWith('app-info')) {
        entered.complete();
        await resume.future;
      }
      return null;
    };
    final pending = f.accounts.query(a, target);
    await entered.future.timeout(const Duration(seconds: 4));
    f.accounts.connect(a, false);
    resume.complete();
    await expectLater(pending, throwsA(isA<AccountError>()));
    f.accounts.connect(f.accounts.state.find(1)!, true);
    expect(
      () => f.accounts.confirm(
        f.accounts.state.find(1)!,
        target,
        original.candidates.single,
        evidence: original,
      ),
      throwsA(isA<AccountError>()),
    );
    expect(f.accounts.state.links, isEmpty);
  });
}
