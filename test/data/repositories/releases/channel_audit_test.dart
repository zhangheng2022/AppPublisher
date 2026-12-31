import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:app_publisher/data/models/review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../fixtures/live_fixture.dart';
import '../../fixtures/package_fixtures.dart';
import '../../fixtures/review_fixture.dart';

void main() {
  late ReviewFixture f;
  setUp(() => f = ReviewFixture()..open());
  tearDown(() async {
    await f.dispose();
    expect(f.unexpected, isEmpty);
  });
  Future<void> confirm() async {
    final p = await f.repo.check(1);
    expect(
      p.included,
      isNotEmpty,
      reason: p.results.map((r) => r.errors).toString(),
    );
    await f.repo.confirm(
      p,
      acceptSignature: true,
      acceptVersion: true,
      acceptDraft: true,
    );
  }

  Future<void> tick(int count) async {
    for (int i = 0; i < count; i++) {
      f.local.queue.tasks.db.execute('UPDATE release_jobs SET due=0');
      await f.local.queue.tick();
    }
  }

  ReleaseTask job() => f.local.queue.tasks.job(1);
  for (final (message, hint) in [
    ('The package is being parsed', '解析中'),
    ('The package is being compiled', '编译中'),
    ('registeredEntity and registeredEntityName can not be empty.', '备案主体'),
    ('', '后台核对'),
    ('https://example.invalid/?token=fake', '后台核对'),
  ]) {
    test('华为同码按描述提示 $hint $message', () async {
      await f.bindOnline(Market.huawei, await f.add('app.apk', apk()));
      for (final encoded in [false, true]) {
        final ret = {'code': 204144660, 'msg': message};
        f.intercept = (r) async => r.url.path.endsWith('/app-info')
            ? reply({'ret': encoded ? jsonEncode(ret) : ret})
            : null;
        final errors = (await f.repo.check(1)).results.single.errors.join();
        expect(errors, contains(hint));
        expect(errors, contains('204144660'));
        expect(errors, isNot(contains('fake')));
      }
      expect(f.calls('app-submit'), isEmpty);
    });
  }

  test('华为读取官方 urlInfo 层并原样转发 OBS 签名头', () async {
    await f.bindOnline(Market.huawei, await f.add('app.apk', apk()));
    await confirm();
    f.intercept = (r) async => r.url.path.endsWith('/for-obs')
        ? reply({
            ...hw,
            'urlInfo': {
              'objectId': 'fixture.apk',
              'method': 'PUT',
              'url': f.obs,
              'headers': {
                'Host': 'obs.myhuaweicloud.com',
                'Authorization': 'fixture-obs',
                'x-amz-content-sha256': job().files.single.hash,
                'Content-Type': 'application/octet-stream',
              },
            },
          })
        : null;
    await tick(4);
    expect(job().phase, TaskPhase.submitted);
    final put = f.calls('file').single;
    expect(put.method, 'PUT');
    expect(put.headers['authorization'], 'fixture-obs');
    expect(put.headers['x-amz-content-sha256'], job().files.single.hash);
    expect(
      body(f.calls('app-file-info').single),
      contains('"fileDestUrl":"fixture.apk"'),
    );
  });

  test('华为 OBS 非 200 响应不能作为上传成功凭证', () async {
    await f.bindOnline(Market.huawei, await f.add('app.apk', apk()));
    await confirm();
    f.intercept = (r) async =>
        r.method == 'PUT' && r.url.host == 'obs.myhuaweicloud.com'
        ? http.Response('', 202)
        : null;
    await tick(2);
    expect(job().files.single.receipt, isNull);
    expect(f.calls('app-file-info'), isEmpty);
  });

  test('荣耀可省略一句话介绍，仅增量更新指定语言', () async {
    await f.bindOnline(Market.honor, await f.add('app.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/get-app-detail')) return null;
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      (result['data']['languageInfo'][0] as Map<String, dynamic>).remove(
        'briefIntro',
      );
      return reply(result);
    };
    await confirm();
    await tick(2);
    expect(job().phase, TaskPhase.submitted);
    final update = body(f.calls('update-language-info').single);
    expect(update, contains('"setAll":0'));
    expect(update, isNot(contains('briefIntro')));
  });

  test('荣耀过期上传地址不发送文件', () async {
    await f.bindOnline(Market.honor, await f.add('app.apk', apk()));
    await confirm();
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/get-file-upload-url')) return null;
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      (result['data'][0] as Map<String, dynamic>)['expireTime'] = 1;
      return reply(result);
    };
    await tick(1);
    expect(f.calls('file-upload'), isEmpty);
  });

  test('荣耀审核通过后只核对在架版本，重启不重复查询已结束的申请', () async {
    await f.submit(Market.honor);
    f.intercept = (r) async => r.url.path.endsWith('get-app-detail')
        ? reply(f.respond(r)!)
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.processing);
    await f.local.close();
    f.open();
    f.intercept = f.status;
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.listed);
    expect(f.calls('get-audit-result'), hasLength(1));
  });
  test('荣耀审核中按三小时自动复查', () async {
    await f.submit(Market.honor);
    f.intercept = (r) async => r.url.path.endsWith('/get-audit-result')
        ? reply({
            'code': 0,
            'data': [
              {'appId': 123, 'releaseId': 'review', 'auditResult': 0},
            ],
          })
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.due - f.local.queue.now, greaterThan(10799000));
  });

  test('OPPO 缺少商务邮箱或商店资料超限拦截提审', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    for (final bad in [
      {'business_email': ''},
      {'summary': '带 标点。'},
      {'detail_desc': '短介绍'},
      {'adaptive_equipment': '1'},
      {'pic_url': art},
    ]) {
      final d = f.repo.read(1);
      d.rows.single.extras
        ..clear()
        ..addAll({'test_desc': '无需账号', ...bad});
      f.repo.save(d);
      expect(
        (await f.repo.check(1)).included,
        isEmpty,
        reason: bad.keys.single,
      );
    }
    expect(f.calls('post'), isEmpty);
  });

  test('OPPO 合作游戏缺少专属资质不能按普通应用提审', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/app/info')) return null;
      final info = jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      (info['data'] as Map<String, dynamic>)['type'] = 8;
      return reply(info);
    };
    expect(
      (await f.repo.check(1)).results.single.errors.single,
      contains('合作游戏'),
    );
    expect(f.calls('post'), isEmpty);
  });
  test('OPPO 上传回显摘要不符时禁止引用资源', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    await confirm();
    f.intercept = (r) async => r.url.path.endsWith('/post')
        ? reply({
            'errno': 0,
            'data': {'url': art, 'md5': '0' * 32},
          })
        : null;
    await tick(2);
    expect(f.calls('upd'), isEmpty);
    expect(job().files.single.receipt, isNull);
  });

  test('OPPO 仅返回状态码也识别定时发布和下线', () async {
    await f.submit(Market.oppo);
    for (final item in {
      '1': ReviewStage.reviewing,
      '7': ReviewStage.processing,
      '222': ReviewStage.offline,
    }.entries) {
      f.intercept = (r) async => reply({
        'errno': 0,
        'data': {'pkg_name': pkg, 'version_code': 25, 'audit_status': item.key},
      });
      await f.local.queue.refreshReview(1);
      expect(job().review!.stage, item.value);
    }
  });

  test('vivo 流水号对应的版本名冲突时不提审', () async {
    await f.bindOnline(Market.vivo, await f.add('app.apk', apk()));
    await confirm();
    f.intercept = (r) async => body(r).contains('app.upload.apk.app')
        ? reply({
            'code': 0,
            'subCode': '0',
            'data': {
              'packageName': pkg,
              'versionCode': 25,
              'versionName': 'other',
              'fileMd5': f.fileMd5,
              'serialnumber': '88',
            },
          })
        : null;
    await tick(2);
    expect(job().files.single.receipt, isNull);
    expect(
      f.calls('rest').where((r) => body(r).contains('app.sync.')),
      isEmpty,
    );
  });

  test('应用宝缺少上传流水号时不向 COS 发送 APK', () async {
    await f.bindOnline(Market.tencent, await f.add('app.apk', apk()));
    await confirm();
    f.intercept = (r) async => r.url.path.endsWith('get_file_upload_info')
        ? reply({'ret': 0, 'pre_sign_url': 'https://cos.myqcloud.com/file'})
        : null;
    await tick(1);
    expect(f.calls('file'), isEmpty);
  });

  for (final scope in [0, 1, 2]) {
    test('小米普通截图与设备范围 $scope', () async {
      await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
      f.intercept = (r) async {
        if (!r.url.path.endsWith('/query')) return null;
        final result =
            jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
        result['packageInfo']['suitableType'] = scope;
        return reply(result);
      };
      final draft = f.repo.read(1);
      final png = samplePng(1080, 1920);
      for (final key in screenshots.keys.take(3)) {
        draft.rows.single.extras[key] = png;
      }
      f.repo.save(draft);
      if (scope == 1) {
        expect(
          (await f.repo.check(1)).results.single.errors.join(),
          contains('普通截图'),
        );
        draft.rows.single.extras.removeWhere(
          (key, _) => screenshots.containsKey(key),
        );
        f.repo.save(draft);
        await confirm();
        f.local.queue.tasks.db.execute(
          r'''UPDATE mock_confirmations SET payload=json_set(payload,
          '$.targets[0].extras.screenshot_1',?1,'$.targets[0].extras.screenshot_2',?1,'$.targets[0].extras.screenshot_3',?1)''',
          [png],
        );
        await tick(1);
        expect(f.calls('push'), isEmpty);
        expect(job().message, contains('普通截图'));
      } else {
        await confirm();
        await tick(1);
        expect(f.calls('push'), hasLength(1));
      }
    });
  }

  test('小米未返回设备范围时须先确认，已变更时不能推送', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    int? scope;
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/query')) return null;
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      (result['packageInfo'] as Map<String, dynamic>)['suitableType'] = scope;
      return reply(result);
    };
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('设备'),
    );
    final draft = f.repo.read(1);
    scope = 9;
    expect((await f.repo.check(1)).included, isEmpty);
    scope = null;
    draft.rows.single.extras['suitableType'] = '1';
    f.repo.save(draft);
    await confirm();
    scope = 0;
    await tick(1);
    expect(job().phase, TaskPhase.blocked);
    expect(f.calls('push'), isEmpty);
  });

  test('荣耀多语言先选择，调整顺序仍只更新选中的语言', () async {
    await f.bindOnline(Market.honor, await f.add('app.apk', apk()));
    var languages = ['ja-JP', 'en-US'];
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/get-app-detail')) return null;
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      result['data']['languageInfo'] = [
        for (final code in languages)
          {'languageId': code, 'appName': name, 'intro': '介绍 $code'},
      ];
      return reply(result);
    };
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('语言'),
    );
    final draft = f.repo.read(1);
    draft.rows.single.extras['languageId'] = 'en-US';
    f.repo.save(draft);
    await confirm();
    languages = languages.reversed.toList();
    await tick(2);
    final request = body(f.calls('update-language-info').single);
    expect(request, contains('介绍 en-US'));
    expect(request, isNot(contains('ja-JP')));
  });

  for (final scope in ['0', '1', '2']) {
    test('小米按手选设备范围 $scope 推送，重启不丢失选择', () async {
      await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
      f.intercept = (r) async {
        if (!r.url.path.endsWith('/query')) return null;
        final result =
            jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
        (result['packageInfo'] as Map<String, dynamic>).remove('suitableType');
        return reply(result);
      };
      final draft = f.repo.read(1);
      draft.rows.single.extras['suitableType'] = scope;
      f.repo.save(draft);
      await confirm();
      await f.local.close();
      f.open();
      await tick(1);
      expect(body(f.calls('push').single), contains('"suitableType":$scope'));
    });
  }

  test('荣耀暂存后所选语言消失，禁止绑定和提审', () async {
    await f.bindOnline(
      Market.honor,
      await f.add('app.apk', apk()),
      action: PublishAction.upload,
    );
    await confirm();
    await tick(1);
    expect(job().extras['languageId'], 'zh-CN');
    f.local.queue.submit(1, PublishAction.automatic, '修复已知问题');
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/get-app-detail')) return null;
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      result['data']['languageInfo'][0]['languageId'] = 'en-US';
      return reply(result);
    };
    await tick(1);
    expect(job().phase, TaskPhase.blocked);
    expect(f.calls('update-file-info'), isEmpty);
    expect(f.calls('submit-audit'), isEmpty);
  });

  test('小米更新保留商店返回的设备发布类型', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/query')) return null;
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      (result['packageInfo'] as Map<String, dynamic>)['suitableType'] = 2;
      return reply(result);
    };
    await confirm();
    await tick(1);
    expect(body(f.calls('push').single), contains('"suitableType":2'));
  });

  for (final mode in ['processing', 'unknown', 'review', 'mismatch']) {
    test('Apple 仅匹配的构建失败结束轮询 $mode', () async {
      await f.bindOnline(Market.apple, await f.add('app.ipa', ipa()));
      await confirm();
      await tick(mode == 'review' ? 2 : 1);
      if (mode == 'unknown') {
        f.local.queue.tasks.db.execute(
          "UPDATE release_jobs SET phase='unknown'",
        );
      }
      f.intercept = (r) async {
        if (!r.url.path.endsWith('/buildUploads/upload')) return null;
        final result =
            jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
        final attrs = result['data']['attributes'] as Map<String, dynamic>;
        attrs['state'] = {'state': 'FAILED'};
        if (mode == 'mismatch') attrs['cfBundleVersion'] = '99';
        return reply(result);
      };
      await tick(1);
      if (mode == 'mismatch') {
        expect(job().phase, TaskPhase.unknown);
        return;
      }
      expect(job().phase, TaskPhase.taskFailed);
      final reads = f.calls('upload').length;
      await f.local.close();
      f.open();
      await tick(2);
      expect(job().message, contains('构建上传处理失败'));
      expect(f.calls('upload'), hasLength(reads));
      expect(f.calls('buildUploads'), hasLength(1));
      expect(
        f.calls('reviewSubmissions').every((r) => r.method == 'GET'),
        isTrue,
      );
      f.local.queue.cancel(1);
      expect(job().phase, TaskPhase.cancelled);
    });
  }

  test('Apple 文件提交返回 FAILED 不计为已上传', () async {
    await f.bindOnline(Market.apple, await f.add('app.ipa', ipa()));
    await confirm();
    f.intercept = (r) async => r.url.path.endsWith('/asset')
        ? reply({
            'data': {
              'id': 'asset',
              'attributes': {
                'assetDeliveryState': {'state': 'FAILED'},
              },
            },
          })
        : null;
    await tick(1);
    expect(job().files.single.receipt, isNull);
    expect(job().phase, TaskPhase.unknown);
  });

  test('Apple 从 v2 地区分页找到可售地区，保持原接口和参数', () async {
    await f.submit(Market.apple);
    f.state = 'READY_FOR_DISTRIBUTION';
    const path = '/v2/appAvailabilities/availability/territoryAvailabilities';
    f.intercept = (r) async {
      if (r.url.path == path && !r.url.queryParameters.containsKey('cursor')) {
        return reply({
          'data': <Object>[],
          'links': {
            'next': 'https://api.appstoreconnect.apple.com$path?cursor=cn',
          },
        });
      }
      return f.status(r);
    };
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.listed);
    expect(f.calls('territoryAvailabilities').last.url.queryParameters, {
      'limit': '200',
      'cursor': 'cn',
    });
  });

  test('Apple 原审核单存在未解决项目时只引导处理原单', () async {
    await f.bindOnline(Market.apple, await f.add('app.ipa', ipa()));
    f.intercept = (r) async => r.url.path.endsWith('/reviewSubmissions')
        ? reply({
            'data': [
              {
                'id': 'old',
                'attributes': {'state': 'UNRESOLVED_ISSUES'},
              },
            ],
          })
        : null;
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('原审核单'),
    );
    expect(
      f.calls('reviewSubmissions').every((r) => r.method == 'GET'),
      isTrue,
    );
    expect(f.calls('buildUploads'), isEmpty);
  });

  test('Apple 处理超过一天降频，重启后继续核对，不重复上传', () async {
    await f.bindOnline(
      Market.apple,
      await f.add('app.ipa', ipa()),
      action: PublishAction.upload,
    );
    await confirm();
    await tick(1);
    final tasks = f.local.queue.tasks;
    expect(tasks.steps(1)['deliveredAt'], isNotNull);
    tasks.checkpoint(
      1,
      'deliveredAt',
      '${f.local.queue.now - const Duration(days: 1).inMilliseconds}',
    );
    await f.local.close();
    f.open();
    f.intercept = (r) async =>
        r.url.path.endsWith('/builds') ? reply({'data': <Object>[]}) : null;
    await tick(1);
    expect(job().phase, TaskPhase.processing);
    expect(job().message, contains('24 小时'));
    expect(job().due - f.local.queue.now, greaterThan(600000));
    f.intercept = null;
    await tick(1);
    expect(job().phase, TaskPhase.staged);
    expect(f.calls('buildUploads'), hasLength(1));
  });

  test('华为仅上传停在 OBS，确认后仅绑定一次', () async {
    await f.bindOnline(
      Market.huawei,
      await f.add('app.apk', apk()),
      action: PublishAction.upload,
    );
    await confirm();
    await tick(2);
    expect(job().phase, TaskPhase.staged);
    for (final path in ['app-file-info', 'app-submit', 'app-language-info']) {
      expect(f.calls(path), isEmpty);
    }
    f.local.queue.submit(1, PublishAction.automatic, '更新说明');
    await tick(3);
    expect(f.calls('app-file-info'), hasLength(1));
    expect(f.calls('app-submit'), hasLength(1));
  });

  test('商店标明 vivo 游戏时预检阻断普通更新', () async {
    await f.bindOnline(Market.vivo, await f.add('app.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/rest') ||
          !body(r).contains('app.query.details')) {
        return null;
      }
      final result =
          jsonDecode(jsonEncode(f.respond(r))) as Map<String, dynamic>;
      result['data']['appType'] = '2';
      return reply(result);
    };
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('游戏'),
    );
    expect(f.calls('rest').any((r) => body(r).contains('app.upload')), isFalse);
  });

  test('应用宝仅校验本次修改的简介，拒绝越界和表情', () async {
    await f.bindOnline(Market.tencent, await f.add('app.apk', apk()));
    final draft = f.repo.read(1);
    final fields = draft.rows.single.extras;
    for (final (key, min, max) in [
      ('introduce', 60, 500),
      ('one_word_summary', 5, 15),
    ]) {
      for (final count in [min - 1, min, max, max + 1]) {
        fields[key] = '字' * count;
        f.repo.save(draft);
        expect(
          (await f.repo.check(1)).results.single.eligible,
          count >= min && count <= max,
          reason: '$key $count',
        );
      }
      fields[key] = '${'字' * (min - 1)}😀';
      f.repo.save(draft);
      expect((await f.repo.check(1)).included, isEmpty);
      fields.clear();
    }
    f.repo.save(draft);
    f.intercept = (r) async => r.url.path.endsWith('/query_app_detail')
        ? reply({
            'ret': 0,
            'app_name': name,
            'pkg_name': pkg,
            'VersionCode': 1,
            'introduce': '旧文',
          })
        : null;
    await confirm();
    await tick(2);
    expect(body(f.calls('update_app').single), isNot(contains('introduce')));
  });

  test('Apple 查询构建时校验回显版本号', () async {
    await f.bindOnline(Market.apple, await f.add('app.ipa', ipa()));
    await confirm();
    f.intercept = (r) async => r.url.path.endsWith('/builds')
        ? reply({
            'data': [
              {
                'id': 'build',
                'attributes': {
                  'version': '43',
                  'expired': false,
                  'processingState': 'VALID',
                },
              },
            ],
          })
        : null;
    await tick(3);
    expect(f.calls('reviewSubmissionItems'), isEmpty);
  });
  test('华为读取全网版本及预审意见', () async {
    await f.submit(Market.huawei);
    f.intercept = (r) async => r.url.path.endsWith('/app-info')
        ? reply({
            ...hw,
            'appInfo': {'versionCode': '25', 'releaseState': 13},
            'auditInfo': {'auditOpinion': '补充资质'},
          })
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.detail, '补充资质');
    expect(f.calls('app-info').single.url.queryParameters['releaseType'], '1');
  });
  test('荣耀申请对应的构建不一致时不认领驳回', () async {
    await f.submit(Market.honor);
    f.intercept = (r) async => r.url.path.endsWith('get-audit-result')
        ? reply({
            'code': 0,
            'data': [
              {'releaseId': 'review', 'auditResult': 2, 'versionCode': 26},
            ],
          })
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.unknown);
  });
  test('小米在架构建高于最新包时不得覆盖或降级', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    f.intercept = (r) async => r.url.path.endsWith('/query')
        ? reply({
            'result': 0,
            'updateVersion': true,
            'packageInfo': {
              'suitableType': 0,
              'packageName': pkg,
              'appName': name,
              'versionCode': 24,
              'onlineVersionCode': 26,
              'versionName': '2.4',
            },
          })
        : null;
    expect((await f.repo.check(1)).included, isEmpty);
  });
  test('OPPO 异步任务不回显包名时按详情核对，受理后不依赖临时任务', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    await confirm();
    await tick(2);
    f.intercept = (r) async => switch (r.url.pathSegments.last) {
      'task-state' => reply({
        'errno': 0,
        'data': {'task_state': '2'},
      }),
      'info' => reply({
        'errno': 0,
        'data': {
          'pkg_name': pkg,
          'version_code': 25,
          'audit_status_name': '审核中',
        },
      }),
      _ => null,
    };
    await tick(1);
    expect(job().phase, TaskPhase.submitted);
    f.intercept = (r) async => r.url.path.endsWith('/task-state')
        ? http.Response('', 404)
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.listed);
    expect(f.calls('upd'), hasLength(1));
  });
  test('OPPO 下架审核中不能提前结束跟踪', () async {
    await f.submit(Market.oppo);
    f.intercept = (r) async => r.url.path.endsWith('/info')
        ? reply({
            'errno': 0,
            'data': {
              'pkg_name': pkg,
              'version_code': 25,
              'audit_status_name': '下架审核中',
            },
          })
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.unknown);
  });
  test('OPPO 待上架不按旧上线状态认领', () async {
    await f.submit(Market.oppo);
    f.intercept = (r) async => r.url.path.endsWith('/info')
        ? reply({
            'errno': 0,
            'data': {
              'pkg_name': pkg,
              'version_code': 25,
              'audit_status': '111',
              'audit_status_name': '待上架',
            },
          })
        : f.status(r);
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, ReviewStage.processing);
  });
  test('vivo 兼容 appName 和数字字符串，待上架不展示为在架', () async {
    await f.bindOnline(Market.vivo, await f.add('app.apk', apk()));
    f.intercept = (r) async => reply({
      'code': '0',
      'subCode': '0',
      'data': {
        'appName': name,
        'versionCode': '24',
        'packageName': pkg,
        'compatibleDevice': 1,
        'status': '3',
        'saleStatus': '0',
      },
    });
    final lookup = await f.live.lookup(f.accounts.state.accounts.single, pkg);
    expect(lookup.onlineBuild, isEmpty);
    expect(lookup.block, isNotEmpty);
  });
  test('应用宝查询其他应用或冲突版本时拦截写入', () async {
    await f.bindOnline(Market.tencent, await f.add('app.apk', apk()));
    f.intercept = (r) async => r.url.path.endsWith('query_app_update_status')
        ? reply({
            'ret': 0,
            'audit_status': 3,
            'pkg_name': 'cn.other.app',
            'version_code': 27,
          })
        : null;
    expect((await f.repo.check(1)).included, isEmpty);
  });
  test('纯 64 位多架构不能作为 32 位兼容包发送', () async {
    await f.bindOnline(
      Market.tencent,
      await f.add('only64.apk', {
        ...apk(),
        'lib/arm64-v8a/a.so': [1],
        'lib/x86_64/a.so': [2],
      }),
    );
    await confirm();
    await tick(3);
    final fields = f.calls('update_app').single.bodyFields;
    expect(fields['apk32_flag'], '2');
    expect(fields['apk64_flag'], '1');
  });
  test('更换同渠道绑定不沿用原账号已核实的预约条件', () async {
    final file = await f.add('app.apk', apk());
    await f.bindOnline(Market.huawei, file, action: PublishAction.scheduled);
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    final row = vm.draft.rows.single;
    row.extras.addAll({
      releaseTimeKey: '2099-01-01 10:00',
      scheduleVerifiedKey: '2099-01-01 10:00',
      'appDesc': '原账号资料',
    });
    final acc = f.accounts.state.accounts.single;
    f.accounts.connect(acc, false);
    f.accounts.connect(f.accounts.state.accounts.single, true);
    final updated = f.accounts.state.accounts.single;
    final target = f.accounts.state.links.single.target;
    final lookup = await f.accounts.query(updated, target);
    f.accounts.confirm(
      updated,
      target,
      lookup.candidates.single,
      evidence: lookup,
      replace: row.linkId,
    );
    vm.useVerified(f.accounts.state.links.toList());
    expect(vm.draft.rows.single.extras, isNot(contains('appDesc')));
    expect(
      vm.draft.rows.single.extras.containsKey(scheduleVerifiedKey),
      isFalse,
    );
    expect((await f.repo.check(1)).included, isEmpty);
  });
  test('OPPO 查回执被限流后等到期再查，重启不重复提交', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    await confirm();
    await tick(2);
    f.intercept = (r) async => r.url.path.endsWith('/task-state')
        ? http.Response(
            '',
            429,
            headers: {
              'retry-after': HttpDate.format(
                DateTime.now().add(const Duration(seconds: 180)),
              ),
            },
          )
        : null;
    await tick(1);
    expect(job().phase, TaskPhase.processing);
    expect(job().due - f.local.queue.now, greaterThan(175000));
    await f.local.close();
    f.open();
    await f.local.queue.tick();
    expect(f.calls('task-state'), hasLength(1));
    f.intercept = null;
    final deadline = DateTime.fromMillisecondsSinceEpoch(job().due);
    final queue = ReleaseQueue(f.store, live: f.live, clock: () => deadline);
    addTearDown(queue.close);
    await queue.tick();
    expect(job().phase, TaskPhase.submitted);
    expect(f.calls('upd'), hasLength(1));
  });
  test('华为已绑定后长期未解析应停止轮询，不能重复关联', () async {
    await f.bindOnline(Market.huawei, await f.add('app.apk', apk()));
    await confirm();
    await tick(2);
    f.local.queue.tasks.checkpoint(1, 'pollStart', '1');
    f.intercept = (r) async => r.url.path.endsWith('app-info')
        ? reply({
            ...hw,
            'appInfo': {
              'defaultLang': 'zh-CN',
              'onShelfVersionCode': 1,
              'onShelfVersionNumber': '1.0',
              'releaseState': 7,
            },
            'languages': [
              {'lang': 'zh-CN'},
            ],
          })
        : null;
    await tick(2);
    expect(job().phase, TaskPhase.blocked);
    expect(f.calls('app-file-info'), hasLength(1));
    expect(f.calls('app-submit'), isEmpty);
  });
  test('Apple 预约被后台改为立即上架时不提交审核', () async {
    await f.bindOnline(
      Market.apple,
      await f.add('app.ipa', ipa()),
      action: PublishAction.scheduled,
    );
    final d = f.repo.read(1);
    d.rows.single.extras.addAll({
      releaseTimeKey: '2099-01-01 10:00',
      scheduleVerifiedKey: '2099-01-01 10:00',
    });
    f.repo.save(d);
    await confirm();
    f.intercept = (r) async =>
        r.url.path.endsWith('appStoreVersions') &&
            r.url.queryParameters['filter[id]'] != null
        ? reply({
            'data': [
              {
                'id': 'version',
                'attributes': {
                  'versionString': '2.5',
                  'platform': 'IOS',
                  'releaseType': 'AFTER_APPROVAL',
                },
                'relationships': {
                  'build': {
                    'data': {'id': 'build'},
                  },
                },
              },
            ],
          })
        : null;
    await tick(3);
    expect(job().phase, TaskPhase.unknown);
    await f.local.close();
    f.open();
    await tick(1);
    expect(job().phase, TaskPhase.unknown);
    expect(job().message, contains('未发起提审'));
    expect(f.local.queue.canConfirmSubmission(1), isFalse);
    expect(f.calls('review').where((r) => r.method == 'PATCH'), isEmpty);
    expect(f.calls('buildUploads'), hasLength(1));
  });
  for (final changed in [true, false]) {
    test('Apple 提交响应丢失后重启，${changed ? '换绑构建不可认领' : '原构建可认领'}', () async {
      await f.bindOnline(
        Market.apple,
        await f.add('app.ipa', ipa()),
        action: PublishAction.manual,
      );
      await confirm();
      f.intercept = (r) async =>
          r.url.path.endsWith('/review') && r.method == 'PATCH'
          ? http.Response('', 503)
          : null;
      await tick(3);
      expect(job().phase, TaskPhase.unknown);
      expect(f.local.queue.canConfirmSubmission(1), isTrue);
      await f.local.close();
      f.open();
      if (changed) f.build = 'another';
      f.intercept = f.status;
      await tick(1);
      expect(job().phase, changed ? TaskPhase.unknown : TaskPhase.submitted);
      expect(f.calls('review').where((r) => r.method == 'PATCH'), hasLength(1));
    });
  }

  test('Apple 可分发但审核项目仍待提交时不能认定已在架', () async {
    await f.submit(Market.apple);
    f.state = 'READY_FOR_DISTRIBUTION';
    f.item = 'READY_FOR_REVIEW';
    await f.local.queue.refreshReview(1);
    expect(job().review!.stage, isNot(ReviewStage.listed));
  });

  test('OPPO 任务长时间处理中按同包同构建的详情确认', () async {
    await f.bindOnline(Market.oppo, await f.add('app.apk', apk()));
    await confirm();
    await tick(2);
    f.local.queue.tasks.checkpoint(1, 'pollStart', '1');
    f.intercept = (r) async => r.url.path.endsWith('/task-state')
        ? reply({
            'errno': 0,
            'data': {'task_state': '1'},
          })
        : f.status(r);
    await tick(1);
    expect(job().phase, TaskPhase.submitted);
    expect(f.calls('upd'), hasLength(1));
  });

  test('双包共用同一串回执禁止提审', () async {
    final p = await f.add('32.apk', {
      ...apk(),
      'lib/armeabi-v7a/a.so': [1],
    });
    await f.add('64.apk', {
      ...apk(),
      'lib/arm64-v8a/a.so': [2],
    });
    await f.bindOnline(Market.tencent, p);
    await confirm();
    await tick(4);
    expect(job().files, hasLength(2));
    expect(f.calls('update_app'), isEmpty);
    expect(job().phase, TaskPhase.unknown);
  });
  test('同一版本名称的不同安卓构建必须在确认前提示', () async {
    final p = await f.add('25.apk', apk());
    await f.bindOnline(Market.huawei, p);
    final b = await f.add('26.apk', apk(code: 26));
    await f.bindOnline(Market.honor, b);
    final d = f.repo.read(1);
    d.rows.last.first = b.hash;
    f.repo.save(d);
    expect((await f.repo.check(1)).versionRisk, isTrue);
  });
  test('Apple 显式接管已绑定有效构建的草稿，不重复上传', () async {
    await f.bindOnline(Market.apple, await f.add('app.ipa', ipa()));
    f.intercept = (r) async {
      if (r.url.queryParameters['filter[appVersionState]']?.startsWith(
            'PREPARE',
          ) ==
          true) {
        return reply({
          'data': [
            {
              'id': 'draft',
              'attributes': {
                'versionString': '2.5',
                'platform': 'IOS',
                'appVersionState': 'PREPARE_FOR_SUBMISSION',
              },
              'relationships': {
                'build': {
                  'data': {'id': 'build'},
                },
              },
            },
          ],
        });
      }
      if (r.url.path.endsWith('/builds')) {
        return reply({
          'data': [
            {
              'id': 'build',
              'attributes': {
                'version': '42.1',
                'expired': false,
                'processingState': 'VALID',
              },
            },
          ],
        });
      }
      if (r.url.path.endsWith('/draft')) {
        return reply({
          'data': {'id': 'draft'},
        });
      }
      return null;
    };
    await confirm();
    await tick(4);
    expect(f.calls('buildUploads'), isEmpty);
    expect(job().phase, TaskPhase.submitted);
    expect(
      jsonDecode(body(f.calls('draft').single)),
      isA<Map<String, dynamic>>(),
    );
  });
}
