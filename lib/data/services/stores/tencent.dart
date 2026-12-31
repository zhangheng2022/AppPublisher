part of 'store_client.dart';

extension _TencentStore on StoreClient {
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

  Future<Listing> _tencentListing(String package) async {
    final info = await _qq('query_app_detail', package);
    final state = await _qq('query_app_update_status', package);
    final build = info['VersionCode'] ?? info['version_code'];
    final pending = state['version_code'] ?? state['VersionCode'];
    return _androidListing(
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
  }

  Future<String> _uploadTencent(ReleaseTask j, PackageBody body) async {
    final f = body.file;
    final config = await _qq('get_file_upload_info', j.identifier, {
      'file_type': 'apk',
      'file_name': f.name,
    });
    final serial = requiredValue(config['serial_number']);
    await put(requiredValue(config['pre_sign_url']), {}, body.read(), f.size);
    return serial;
  }

  Future<String?> _submitTencent(
    ReleaseTask j,
    Listing info,
    List<PackageBody> bodies,
    Fields extra,
    String? time,
  ) async {
    final fields = {
      'feature': j.notes,
      ...info.changes(extra, ['one_word_summary', 'introduce']),
      'deploy_type': time != null ? '2' : '1',
      if (time != null)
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
  }

  Future<bool> _checkTencent(ReleaseTask j, String version) async {
    final info = await inspect(j.identifier, remote: j.remote);
    return info.build == version &&
        value(info.data['pending']) == version &&
        {'1', '3'}.contains(value(info.data['audit']));
  }

  Future<Observation> _tencentReview(ReleaseTask job) async {
    final pkg = job.identifier;
    if (job.remote != account.scope) return _unclear;
    final state = await _qq('query_app_update_status', pkg);
    final info = await _qq('query_app_detail', pkg);
    if (info['pkg_name'] != pkg ||
        (state['pkg_name'] != null && state['pkg_name'] != pkg)) {
      return _unclear;
    }
    final code = state['version_code'] ?? state['VersionCode'];
    if (code != null && !_sameBuild(job, code)) return _unclear;
    if (value(state['audit_status']) == '3' &&
        _sameBuild(job, info['VersionCode'] ?? info['version_code'])) {
      return _listed;
    }
    final reason = state['audit_reason'] ?? state['audit_msg'];
    if (code == null) {
      final hint = switch (value(state['audit_status'])) {
        '1' => '审核中',
        '2' => '审核不通过 · ${_rejected(reason).detail}',
        '8' => '已撤回',
        _ => '',
      };
      return hint.isEmpty
          ? _unclear
          : Observation(ReviewStage.unknown, '商店当前状态为$hint，未确认属于本次构建');
    }
    return switch (value(state['audit_status'])) {
      '1' => _reviewing,
      '2' => _rejected(reason),
      '8' => const Observation(ReviewStage.withdrawn),
      '3' => _processing,
      _ => _unclear,
    };
  }
}
