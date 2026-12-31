part of 'store_client.dart';

const _oppo = 'https://oop-openapi-cn.heytapmobi.com';
const _honor =
    'https://appmarket-openapi-drcn.cloud.honor.com/openapi/v1/publish';
const _huawei = 'https://connect-api.cloud.huawei.com/api/publish/v2';

String _sign(Fields fields, String secret) {
  final names = fields.keys.toList()..sort();
  final plain = names.map((k) => '$k=${fields[k]}').join('&');
  return Hmac(
    sha256,
    utf8.encode(secret),
  ).convert(utf8.encode(plain)).toString();
}

void business(Object? code, String reason) {
  if (value(code) == '0') return;
  final number = int.tryParse(value(code));
  if (number == null || number == 0) {
    throw const StoreFailure('商店未返回有效业务码，请查询结果');
  }
  final hint = switch (number) {
    20076 => '请在荣耀后台补充应用简介',
    4000045 || 4000049 => '请核对应用宝安装包架构与上传标志',
    911215 => 'OPPO 应用正在审核，请核对当前申请',
    _ => reason,
  };
  throw StoreFailure('$hint（错误码 $number）');
}

extension AndroidStore on StoreClient {
  Future<Json> _hw(
    String path,
    Fields query, {
    String method = 'GET',
    Json? body,
  }) async {
    final r = await request(
      '$_huawei/$path',
      method: method,
      query: {if (path != 'appid-list') 'releaseType': '1', ...query},
      headers: {
        'Authorization': 'Bearer ${await token()}',
        'client_id': clientId,
      },
      json: body,
      write: method != 'GET',
    );
    final raw = r['ret'];
    final ret = object(raw is String ? jsonDecode(raw) : raw);
    var hint = '华为返回业务错误，请到后台核对应用状态';
    if (value(ret['code']) == '204144660') {
      final msg = value(ret['msg']).toLowerCase();
      if (msg.contains('registeredentity') && msg.contains('empty')) {
        hint = '请在华为后台补齐备案主体信息';
      } else if (msg.contains('being parsed') ||
          msg.contains('package is parsing') ||
          msg.contains('解析中') ||
          msg.contains('正在解析')) {
        hint = '华为安装包解析中，请稍后核对草稿';
      } else if (msg.contains('being compiled') ||
          msg.contains('package is compiling') ||
          msg.contains('编译中') ||
          msg.contains('正在编译')) {
        hint = '华为安装包编译中，请稍后核对草稿';
      }
    }
    business(ret['code'], hint);
    return r;
  }

  Future<Json> _hon(String path, Fields query, [Object? data]) async {
    final r = await request(
      '$_honor/$path',
      query: query,
      headers: {'Authorization': 'Bearer ${await token()}'},
      method: data == null ? 'GET' : 'POST',
      json: data,
      write: data != null && path != 'get-audit-result',
    );
    business(r['code'], '荣耀请求未成功，请检查权限或在审申请');
    return r;
  }

  Future<Json> _op(
    String route,
    Fields data, {
    bool post = false,
    bool refresh = true,
  }) async {
    final fields = {
      'access_token': await token(),
      'timestamp': '${now ~/ 1000}',
      ...data,
    };
    fields['api_sign'] = _sign(fields, secret);
    final r = await request(
      '$_oppo/resource/v1/$route',
      query: post ? null : fields,
      method: post ? 'POST' : 'GET',
      form: post ? fields : null,
      write: route == 'app/upd',
    );
    if (value(r['errno']) == '800003') {
      access._tokens.remove((account.id, account.revision));
      if (refresh && route != 'app/upd') {
        return _op(route, data, post: post, refresh: false);
      }
      throw const StoreFailure('OPPO 令牌失效（800003），请重新核验账号', refused: true);
    }
    business(r['errno'], 'OPPO 业务请求未成功');
    return r;
  }

  Future<Json> _vivo(String method, Fields data, {PackageBody? file}) async {
    final fields = {
      'method': method,
      'access_key': _keys['access_key']!,
      'timestamp': '$now',
      'format': 'json',
      'v': '1.0',
      'sign_method': 'HMAC-SHA256',
      'target_app_key': 'developer',
      ...data,
    };
    fields['sign'] = _sign(fields, _keys['access_secret']!);
    final r = await request(
      'https://developer-api.vivo.com.cn/router/rest',
      method: 'POST',
      form: fields,
      files: file == null ? null : {'file': file.multipart('file')},
      write: method != 'app.query.details',
    );
    business(r['code'], 'vivo 网关拒绝请求，请核对签名与授权');
    if (r['subCode'] != null && r['subCode'] != '') {
      business(r['subCode'], 'vivo 返回业务错误，请核对应用及资料');
    }
    return r;
  }

  Future<Json> _qq(String api, String package, [Fields data = const {}]) async {
    final fields = {
      'user_id': _keys['主账号 user_id']!,
      'timestamp': '${now ~/ 1000}',
      'app_id': account.scope!,
      'pkg_name': package,
      ...data,
    };
    fields['sign'] = _sign(fields, _keys['access_secret']!);
    final r = await request(
      'https://p.open.qq.com/open_file/developer_api/$api',
      method: 'POST',
      form: fields,
      write: api == 'update_app',
    );
    business(r['ret'], '应用宝拒绝请求，请核对主账号及应用权限');
    require(
      (r['pkg_name'] == null || r['pkg_name'] == package) &&
          (r['app_id'] == null || value(r['app_id']) == account.scope),
      '应用宝返回了其他应用的信息',
    );
    require(
      r['VersionCode'] == null ||
          r['version_code'] == null ||
          value(r['VersionCode']) == value(r['version_code']),
      '应用宝返回的版本码不一致',
    );
    return r;
  }

  Future<Listing> androidListing(
    String package, {
    String? honorLanguage,
  }) async {
    Listing result(
      Object? pkg,
      Object? id,
      Object? name,
      Object? build,
      Object? version,
      Json data, {
      Fields defaults = const {},
      String block = '',
    }) {
      require((int.tryParse(value(build)) ?? 0) > 0, '无法核对已上线的版本码');
      return Listing(
        (
          identifier: requiredValue(pkg),
          remoteId: requiredValue(id),
          name: requiredValue(name),
        ),
        value(version),
        value(build),
        data,
        defaults: defaults,
        block: block,
      );
    }

    switch (market) {
      case Market.huawei:
        final app = rows(
          (await _hw('appid-list', {'packageName': package}))['appids'],
        ).single;
        final id = requiredValue(app['value']);
        final r = await _hw('app-info', {'appId': id});
        final info = object(r['appInfo']);
        final lang = requiredValue(info['defaultLang']);
        final locale = rows(r['languages'])
            .singleWhere((l) => l['lang'] == lang);
        return result(
          package,
          id,
          app['key'],
          info['onShelfVersionCode'],
          info['onShelfVersionNumber'],
          {
            'language': lang,
            'translations': {
              for (final l in rows(r['languages']))
                requiredValue(l['lang']): value(l['newFeatures']),
            },
            'state': info['releaseState'],
            'locale': locale,
            'pending': info['versionCode'],
          },
          defaults: _available(locale, ['briefInfo', 'appDesc']),
          block: value(info['releaseState']) == '0' ? '' : '华为已有草稿或版本未处于已发布状态',
        );
      case Market.honor:
        final id = requiredValue(
          rows((await _hon('get-app-id', {'pkgName': package}))['data'])
              .singleWhere((r) => r['packageName'] == package)['appId'],
        );
        final data = object(
          (await _hon('get-app-detail', {'appId': id}))['data'],
        );
        final info = object(data['basicInfo']),
            released = object(data['releaseInfo']);
        require(value(info['appId']) == id);
        final locales = rows(data['languageInfo']);
        final byLanguage = {
          for (final l in locales) requiredValue(l['languageId']): l,
        };
        require(
          byLanguage.isNotEmpty && byLanguage.length == locales.length,
          '荣耀语言资料缺失或重复，请在后台核实',
        );
        final language =
            honorLanguage ??
            (locales.length == 1 ? byLanguage.keys.single : null);
        final locale = byLanguage[language];
        final languages = byLanguage.keys.toList()..sort();
        final current = object(
          (await _hon('get-app-current-release', {'appId': id}))['data'],
        );
        final audit = value(current['auditResult']);
        final currentName = value(current['versionName']);
        final releasedName = value(released['versionName']);
        final aligned =
            audit == '1' &&
            value(current['versionCode']) == value(released['versionCode']) &&
            (currentName.isEmpty ||
                releasedName.isEmpty ||
                currentName == releasedName);
        final verdict = switch (audit) {
          '0' => '审核中',
          '1' => '审核通过',
          '2' => '审核不通过',
          _ => '审核结果待核实',
        };
        String versionLabel(Json record) => [
          if (value(record['versionName']).isNotEmpty)
            value(record['versionName']),
          if (value(record['versionCode']).isNotEmpty)
            '构建 ${value(record['versionCode'])}'
          else
            '构建未知',
        ].join(' · ');
        return result(
          info['packageName'],
          id,
          (locale ?? byLanguage[languages.first]!)['appName'],
          released['versionCode'],
          released['versionName'],
          {
            'locale': locale,
            'language': language,
            'translations': {
              for (final code in languages)
                code: value(byLanguage[code]!['newFeature']),
            },
            'release': current['releaseId'],
            if (!aligned) ...{
              'currentBuild': value(current['versionCode']),
              'currentVersion': currentName,
              'auditResult': audit,
            },
            if (audit == '2') 'rejected': current['versionCode'],
            'files': data['fileInfo'],
          },
          defaults: {
            if (locale != null) ...{
              'languageId': language!,
              for (final k in ['intro', 'briefIntro']) k: value(locale[k]),
            },
          },
          block: aligned
              ? ''
              : '荣耀详情 ${versionLabel(released)}，当前申请 ${versionLabel(current)}（$verdict）。请在荣耀后台核实在架版本',
        );
      case Market.oppo:
        final info = object(
          (await _op('app/info', {'pkg_name': package}))['data'],
        );
        final stage = _oppoStatus(info).stage;
        for (final key in ['copyright_url', 'pic_url']) {
          info[key] = value(info[key])
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .join(',');
        }
        if (value(info['copyright_url']).isEmpty) {
          info['copyright_url'] = info['electronic_cert_url'];
        }
        final defaults = {
          for (final k in Market.oppo.fieldsForUpdate.keys)
            k:
                k == 'test_desc' ||
                    k.endsWith('_url') &&
                        (value(info[k]).contains('?') ||
                            value(info[k]).contains('@'))
                ? ''
                : value(info[k]),
        };
        defaults.removeWhere(
          (k, v) => v.isEmpty && optionalOppo.containsKey(k),
        );
        return result(
          info['pkg_name'],
          package,
          info['app_name'],
          info['version_code'],
          info['version_name'],
          {
            'status': info['audit_status'],
            if (info['type'] != null) 'type': value(info['type']),
            if (value(info['update_info_check']) == '1' ||
                value(info['audit_status']) == '444' &&
                    stage != ReviewStage.rejected)
              'busy': true,
          },
          defaults: defaults,
          block: stage == ReviewStage.listed
              ? ''
              : 'OPPO 构建 ${value(info['version_code'])} ${stage.label}，请在 OPPO 后台核对',
        );
      case Market.vivo:
        final info = object(
          (await _vivo('app.query.details', {'packageName': package}))['data'],
        );
        return result(
          info['packageName'],
          package,
          value(info['mainTitle']).isEmpty
              ? info['appName']
              : info['mainTitle'],
          info['versionCode'],
          info['versionName'],
          {
            'status': info['status'],
            'sale': info['saleStatus'],
            if (info['appType'] != null) 'appType': value(info['appType']),
            for (final key in ['simpleDesc', 'detailDesc'])
              if (info[key] != null) key: value(info[key]),
          },
          defaults: {
            'compatibleDevice': value(info['compatibleDevice']),
            ..._available(info, ['simpleDesc', 'detailDesc']),
          },
          block:
              value(info['saleStatus']) == '1' && value(info['status']) == '3'
              ? ''
              : 'vivo 应用未上线或审核状态有冲突',
        );
      case Market.tencent:
        final info = await _qq('query_app_detail', package);
        final state = await _qq('query_app_update_status', package);
        final build = info['VersionCode'] ?? info['version_code'];
        final pending = state['version_code'] ?? state['VersionCode'];
        return result(
          info['pkg_name'],
          account.scope,
          info['app_name'],
          build,
          info['VersionName'] ?? info['version_name'],
          {'audit': state['audit_status'], 'pending': ?pending},
          defaults: _available(info, ['one_word_summary', 'introduce']),
          block:
              value(state['audit_status']) == '3' &&
                  (pending == null || value(pending) == value(build))
              ? ''
              : value(state['audit_status']) == '2' && pending == null
              ? '应用宝上次更新被驳回，未返回构建号。请在后台处理原申请，恢复可更新后重新预检'
              : '请在应用宝后台核对上次更新状态及版本归属，再重新预检',
        );
      case Market.xiaomi:
        return xiaomiListing(package);
      case Market.apple:
        throw StateError('iOS');
    }
  }

  Future<String> uploadAndroid(ReleaseTask j, PackageBody body) async {
    final f = body.file;
    final id = {'appId': j.remote};
    switch (market) {
      case Market.huawei:
        final response = await _hw('upload-url/for-obs', {
          ...id,
          'fileName': f.name,
          'sha256': f.hash,
          'contentLength': '${f.size}',
          'releaseType': '1',
          'userAgent': 'AppPublisher',
        });
        final r = response.containsKey('urlInfo')
            ? object(response['urlInfo'])
            : response;
        require(r['method'] == 'PUT');
        final headers = Fields.from(object(r['headers']));
        for (final e in headers.entries) {
          if (e.key.toLowerCase() == 'x-amz-content-sha256') {
            require(e.value.toLowerCase() == f.hash, '华为上传签名的文件摘要与本地不符');
          }
        }
        final objectId = requiredValue(r['objectId']);
        await put(requiredValue(r['url']), headers, body.read(), f.size);
        return objectId;
      case Market.honor:
        final item = rows(
          (await _hon('get-file-upload-url', id, [
            {
              'fileName': f.name,
              'fileType': 100,
              'fileSize': f.size,
              'fileSha256': f.hash,
            },
          ]))['data'],
        ).single;
        final url = destination(requiredValue(item['uploadUrl']));
        final oid = requiredValue(item['objectId']);
        require(
          (int.tryParse(oid) ?? 0) > 0 &&
              (int.tryParse(value(item['expireTime'])) ?? 0) > now ~/ 1000 &&
              item['fileName'] == f.name &&
              url.host == Uri.parse(_honor).host &&
              url.path == '/openapi/v1/publish/file-upload' &&
              url.queryParameters['appId'] == j.remote &&
              url.queryParameters['objectId'] == oid,
        );
        final r = await request(
          url.toString(),
          method: 'POST',
          headers: {'Authorization': 'Bearer ${await token()}'},
          files: {'file': body.multipart('file')},
          write: true,
        );
        business(r['code'], '荣耀上传失败');
        return oid;
      case Market.oppo:
        final params = object((await _op('upload/get-upload-url', {}))['data']);
        final uri = destination(requiredValue(params['upload_url']));
        final r = await request(
          uri.toString(),
          method: 'POST',
          form: {'type': 'apk', 'sign': requiredValue(params['sign'])},
          files: {'file': body.multipart('file')},
          write: true,
        );
        business(r['errno'], 'OPPO 上传失败');
        final uploaded = object(r['data']);
        require(
          (uploaded['file_extension'] == null ||
                  value(uploaded['file_extension']).toLowerCase() == 'apk') &&
              (uploaded['file_size'] == null ||
                  value(uploaded['file_size']) == '${f.size}') &&
              (uploaded['md5'] == null ||
                  value(uploaded['md5']).toLowerCase() == await body.digest()),
          'OPPO 回执中的文件类型、大小或摘要不匹配',
        );
        final resource = Uri.parse(requiredValue(uploaded['url']));
        require(
          resource.hasAuthority &&
              !resource.hasQuery &&
              !resource.hasFragment &&
              resource.userInfo.isEmpty &&
              {'https', 'http'}.contains(resource.scheme),
        );
        return resource.toString();
      case Market.vivo:
        final hash = await body.digest();
        final suffix = f.role == 'single' ? '' : '.${f.role}';
        final data = object(
          (await _vivo('app.upload.apk.app$suffix', {
            'packageName': j.identifier,
            'fileMd5': hash,
          }, file: body))['data'],
        );
        require(
          data['packageName'] == j.identifier &&
              value(data['versionCode']) == f.build &&
              (data['versionName'] == null ||
                  value(data['versionName']) == f.version) &&
              value(data['fileMd5']).toLowerCase() == hash,
        );
        return requiredValue(data['serialnumber']);
      case Market.tencent:
        final config = await _qq('get_file_upload_info', j.identifier, {
          'file_type': 'apk',
          'file_name': f.name,
        });
        final serial = requiredValue(config['serial_number']);
        await put(
          requiredValue(config['pre_sign_url']),
          {},
          body.read(),
          f.size,
        );
        return serial;
      default:
        throw const StoreFailure('此商店不支持独立上传 APK');
    }
  }

  Future<void> bindHuawei(ReleaseTask j) async {
    final f = j.files.single;
    await _hw(
      'app-file-info',
      {'appId': j.remote},
      method: 'PUT',
      body: {
        'fileType': 5,
        'files': [
          {'fileName': f.name, 'fileDestUrl': f.receipt},
        ],
      },
    );
  }

  Future<String?> submitAndroid(
    ReleaseTask j,
    Listing info,
    List<PackageBody> bodies,
    Fields extra,
  ) async {
    final scheduled = j.action == PublishAction.scheduled;
    require(j.action == PublishAction.automatic || scheduled, '此渠道尚未确认手动上架能力');
    final time = scheduled ? extra[releaseTimeKey]! : '';
    final isoTime = '${time.replaceFirst(" ", "T")}:00+0800';
    final f = j.files.first;
    final id = {'appId': j.remote};
    switch (market) {
      case Market.huawei:
        require(
          checkpoints['bound'] != null &&
              value(info.data['pending']) == f.build,
        );
        for (final e
            in info.notesByLocale(j.notes, extra, market.noteLimit).entries) {
          await _hw(
            'app-language-info',
            id,
            method: 'PUT',
            body: {
              'lang': e.key,
              'newFeatures': e.value,
              if (e.key == info.data['language'])
                ...info.changes(extra, ['briefInfo', 'appDesc']),
            },
          );
        }
        submitting = true;
        await _hw(
          'app-submit',
          {
            ...id,
            if (scheduled) ...{'releaseType': '1', 'releaseTime': isoTime},
          },
          method: 'POST',
          body: {},
        );
        return null;
      case Market.honor:
        await _hon('update-file-info', id, {
          'bindingFileList': [
            {'objectId': int.parse(f.receipt!)},
          ],
        });
        final lang = object(info.data['locale']);
        await _hon('update-language-info', id, {
          'setAll': 0,
          'languageInfoList': [
            {
              for (final k in ['languageId', 'appName', 'intro'])
                k: extra[k] ?? lang[k],
              if (value(extra['briefIntro'] ?? lang['briefIntro']).isNotEmpty)
                'briefIntro': extra['briefIntro'] ?? lang['briefIntro'],
              'newFeature': j.notes,
            },
          ],
        });
        submitting = true;
        final receipt = requiredValue(
          (await _hon('submit-audit', id, {
            'releaseType': scheduled ? 2 : 1,
            if (scheduled) 'releaseTime': isoTime,
          }))['data'],
        );
        remember('review', receipt);
        return receipt;
      case Market.oppo:
        final apks = <Json>[];
        for (final body in bodies) {
          apks.add({
            'url': body.file.receipt,
            'md5': await body.digest(),
            'cpu_code': body.file.role == 'single'
                ? 0
                : int.parse(body.file.role),
          });
        }
        await _op('app/upd', {
          for (final e in extra.entries)
            if (market.fieldsForUpdate.containsKey(e.key) && e.value.isNotEmpty)
              e.key: e.value,
          'pkg_name': j.identifier,
          'version_code': f.build,
          'apk_url': jsonEncode(apks),
          'update_desc': j.notes,
          'online_type': scheduled ? '2' : '1',
          if (scheduled) 'sche_online_time': '$time:00',
        }, post: true);
        return null;
      case Market.vivo:
        final dual = bodies.length == 2;
        await _vivo(
          dual ? 'app.sync.update.subpackage.app' : 'app.sync.update.app',
          {
            'packageName': j.identifier,
            'onlineType': scheduled ? '2' : '1',
            if (scheduled) 'scheOnlineTime': '$time:00',
            'compatibleDevice': extra['compatibleDevice']!,
            ...info.changes(extra, ['simpleDesc', 'detailDesc']),
            'updateDesc': j.notes,
            if (dual) ...{
              for (final item in j.files) 'apk${item.role}': item.receipt!,
            } else ...{
              'versionCode': f.build,
              'apk': f.receipt!,
              'fileMd5': await bodies.first.digest(),
            },
          },
        );
        return null;
      case Market.tencent:
        final fields = {
          'feature': j.notes,
          ...info.changes(extra, ['one_word_summary', 'introduce']),
          'deploy_type': scheduled ? '2' : '1',
          if (scheduled)
            'deploy_time':
                '${releaseInstant(time)!.millisecondsSinceEpoch ~/ 1000}',
          if (bodies.length == 1 && j.input['arm64'] == true) 'apk32_flag': '2',
        };
        for (final b in bodies) {
          final role = b.file.role == 'single'
              ? (j.input['arm64'] == true ? '64' : '32')
              : b.file.role;
          fields.addAll({
            'apk${role}_flag': '1',
            'apk${role}_file_serial_number': b.file.receipt!,
            'apk${role}_file_md5': await b.digest(),
          });
        }
        await _qq('update_app', j.identifier, fields);
        return null;
      case Market.xiaomi:
        await pushXiaomi(j, info, bodies, extra);
        return null;
      case Market.apple:
        throw StateError('iOS');
    }
  }

  Future<bool> _oppoAccepted(ReleaseTask job) async {
    final observation = await reviewStatus(job);
    return {
      ReviewStage.reviewing,
      ReviewStage.processing,
      ReviewStage.listed,
    }.contains(observation.stage);
  }

  // A generic app-level "approved" cannot acknowledge a specific write.
  Future<bool> checkAndroid(ReleaseTask j, {required bool timedOut}) async {
    final pkg = j.identifier, version = j.files.first.build;
    if (!j.files.every((f) => f.build == version)) {
      require(market == Market.oppo, '请在后台逐一核实两个构建的受理结果');
      return _oppoAccepted(j);
    }
    switch (market) {
      case Market.oppo:
        final task = object(
          (await _op('app/task-state', {
            'pkg_name': pkg,
            'version_code': version,
          }, post: true))['data'],
        );
        require(
          (task['pkg_name'] == null || task['pkg_name'] == pkg) &&
              (task['version_code'] == null ||
                  value(task['version_code']) == version),
          'OPPO 返回其他应用或版本的任务',
        );
        final state = value(task['task_state']);
        final matched =
            !j.repeatsBuild &&
            task['pkg_name'] != null &&
            task['version_code'] != null;
        if (state == '3') {
          require(matched, '无法确认 OPPO 失败任务归属');
          throw const StoreTaskFailed('OPPO 任务处理失败，请在后台核对原因');
        }
        if (state == '2' && matched) return true;
        if (state != '2' && !timedOut) return false;
        return _oppoAccepted(j);
      case Market.honor:
        final r = object(
          (await _hon('get-app-current-release', {'appId': j.remote}))['data'],
        );
        final id = checkpoints['review'] ?? j.receipt;
        return id != null &&
            id.isNotEmpty &&
            value(r['releaseId']) == id &&
            value(r['versionCode']) == version &&
            {'0', '1'}.contains(value(r['auditResult']));
      case Market.huawei:
        final r = object(
          (await _hw('app-info', {'appId': j.remote}))['appInfo'],
        );
        return value(r['versionCode']) == version &&
            {'4', '5', '12'}.contains(value(r['releaseState']));
      case Market.vivo:
      case Market.tencent:
        final info = await inspect(pkg, remote: j.remote);
        return info.build == version &&
            (market == Market.vivo
                ? {'2', '3'}.contains(value(info.data['status']))
                : value(info.data['pending']) == version &&
                      {'1', '3'}.contains(value(info.data['audit'])));
      default:
        return false;
    }
  }
}
