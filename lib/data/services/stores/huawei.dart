part of 'store_client.dart';

const _huawei = 'https://connect-api.cloud.huawei.com/api/publish/v2';

extension HuaweiStore on StoreClient {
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

  Future<Listing> _huaweiListing(String package) async {
    final app = rows(
      (await _hw('appid-list', {'packageName': package}))['appids'],
    ).single;
    final id = requiredValue(app['value']);
    final r = await _hw('app-info', {'appId': id});
    final info = object(r['appInfo']);
    final lang = requiredValue(info['defaultLang']);
    final locale = rows(r['languages']).singleWhere((l) => l['lang'] == lang);
    return _androidListing(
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
  }

  Future<String> _uploadHuawei(ReleaseTask j, PackageBody body) async {
    final f = body.file;
    final id = {'appId': j.remote};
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

  Future<String?> _submitHuawei(
    ReleaseTask j,
    Listing info,
    Fields extra,
    String? isoTime,
  ) async {
    final f = j.files.first;
    final id = {'appId': j.remote};
    require(
      checkpoints['bound'] != null && value(info.data['pending']) == f.build,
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
        if (isoTime != null) ...{'releaseType': '1', 'releaseTime': isoTime},
      },
      method: 'POST',
      body: {},
    );
    return null;
  }

  Future<bool> _checkHuawei(ReleaseTask j, String version) async {
    final r = object((await _hw('app-info', {'appId': j.remote}))['appInfo']);
    return value(r['versionCode']) == version &&
        {'4', '5', '12'}.contains(value(r['releaseState']));
  }

  Future<Observation> _huaweiReview(ReleaseTask job) async {
    final app = {'appId': job.remote};
    final pkg = job.identifier;
    final apps = rows(
      (await _hw('appid-list', {'packageName': pkg}))['appids'],
    );
    if (apps.length != 1 || value(apps.single['value']) != job.remote) {
      return _unclear;
    }
    final response = await _hw('app-info', app);
    final data = object(response['appInfo']);
    final state = value(data['releaseState']);
    if (_sameBuild(job, data['onShelfVersionCode']) && state == '0') {
      return _listed;
    }
    if (!_sameBuild(job, data['versionCode'])) return _unclear;
    return switch (state) {
      '4' || '5' || '12' => _reviewing,
      '11' => const Observation(ReviewStage.withdrawn),
      '2' || '10' => const Observation(ReviewStage.offline),
      '1' || '8' || '13' => _rejected(
        data['auditReason'] ??
            (response['auditInfo'] as Json?)?['auditOpinion'],
      ),
      '3' => _processing,
      _ => _unclear,
    };
  }
}
