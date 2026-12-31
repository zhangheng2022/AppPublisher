part of 'store_client.dart';

extension _VivoStore on StoreClient {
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

  Future<Listing> _vivoListing(String package) async {
    final info = object(
      (await _vivo('app.query.details', {'packageName': package}))['data'],
    );
    return _androidListing(
      info['packageName'],
      package,
      value(info['mainTitle']).isEmpty ? info['appName'] : info['mainTitle'],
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
      block: value(info['saleStatus']) == '1' && value(info['status']) == '3'
          ? ''
          : 'vivo 应用未上线或审核状态有冲突',
    );
  }

  Future<String> _uploadVivo(ReleaseTask j, PackageBody body) async {
    final f = body.file;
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
  }

  Future<String?> _submitVivo(
    ReleaseTask j,
    Listing info,
    List<PackageBody> bodies,
    Fields extra,
    String? time,
  ) async {
    final f = j.files.first;
    final dual = bodies.length == 2;
    await _vivo(
      dual ? 'app.sync.update.subpackage.app' : 'app.sync.update.app',
      {
        'packageName': j.identifier,
        'onlineType': time != null ? '2' : '1',
        if (time != null) 'scheOnlineTime': '$time:00',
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
  }

  Future<bool> _checkVivo(ReleaseTask j, String version) async {
    final info = await inspect(j.identifier, remote: j.remote);
    return info.build == version &&
        {'2', '3'}.contains(value(info.data['status']));
  }

  Future<Observation> _vivoReview(ReleaseTask job) async {
    final pkg = job.identifier;
    final info = object(
      (await _vivo('app.query.details', {'packageName': pkg}))['data'],
    );
    if (info['packageName'] != pkg || !_sameBuild(job, info['versionCode'])) {
      return _unclear;
    }
    return switch (value(info['status'])) {
      '2' => _reviewing,
      '3' => switch (value(info['saleStatus'])) {
        '1' => _listed,
        '0' => _processing,
        '2' => const Observation(ReviewStage.offline),
        _ => _unclear,
      },
      '5' => const Observation(ReviewStage.withdrawn),
      '4' => _rejected(
        [
          'unPassReason',
          'auditReason',
          'rejectReason',
        ].map((key) => value(info[key])).where((s) => s.isNotEmpty).firstOrNull,
      ),
      _ => _unclear,
    };
  }
}
