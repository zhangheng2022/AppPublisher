part of 'store_client.dart';

const _oppo = 'https://oop-openapi-cn.heytapmobi.com';

Observation _oppoStatus(Json info) {
  final label = value(info['audit_status_name']);
  final refusal = value(info['refuse_reason']);
  final status = value(info['audit_status']);
  if ({'撤销审核', '撤回审核', '已撤回', '已撤销'}.contains(label) ||
      (status == '444' || label.contains('不通过')) &&
          (refusal.contains('撤销审核') || refusal.contains('撤回审核'))) {
    return const Observation(ReviewStage.withdrawn);
  }
  if ({'下架', '已下架', '冻结', '已冻结', '下线'}.contains(label)) {
    return const Observation(ReviewStage.offline);
  }
  if (['下架', '冻结', '撤销', '撤回'].any(label.contains)) return _unclear;
  if (status == '444' || ['不通过', '驳回', '拒绝', '打回', '失败'].any(label.contains)) {
    return _rejected(refusal);
  }
  if (['待上架', '待上线', '预约发布', '定时发布', '审核通过'].any(label.contains)) {
    return _processing;
  }
  if (['审核中', '待审核', '送审中', '审查中'].any(label.contains)) return _reviewing;
  if (status == '111' &&
      value(info['update_info_check']) != '1' &&
      {'', '上线', '已上线', '已发布', '已上架'}.contains(label)) {
    return _listed;
  }
  return switch (status) {
    '1' || '4' || '00' => _reviewing,
    '2' || '6' || '7' || '11' => _processing,
    '3' || '5' || '-11' => _rejected(refusal),
    '22' || '222' => const Observation(ReviewStage.offline),
    _ => _unclear,
  };
}

extension _OppoStore on StoreClient {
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

  Future<Listing> _oppoListing(String package) async {
    final info = object((await _op('app/info', {'pkg_name': package}))['data']);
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
    defaults.removeWhere((k, v) => v.isEmpty && optionalOppo.containsKey(k));
    return _androidListing(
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
  }

  Future<String> _uploadOppo(PackageBody body) async {
    final f = body.file;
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
  }

  Future<String?> _submitOppo(
    ReleaseTask j,
    List<PackageBody> bodies,
    Fields extra,
    String? time,
  ) async {
    final f = j.files.first;
    final apks = <Json>[];
    for (final body in bodies) {
      apks.add({
        'url': body.file.receipt,
        'md5': await body.digest(),
        'cpu_code': body.file.role == 'single' ? 0 : int.parse(body.file.role),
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
      'online_type': time != null ? '2' : '1',
      if (time != null) 'sche_online_time': '$time:00',
    }, post: true);
    return null;
  }

  Future<bool> _oppoAccepted(ReleaseTask job) async {
    final observation = await reviewStatus(job);
    return {
      ReviewStage.reviewing,
      ReviewStage.processing,
      ReviewStage.listed,
    }.contains(observation.stage);
  }

  Future<bool> _checkOppo(ReleaseTask j, String version, bool timedOut) async {
    final pkg = j.identifier;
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
  }

  Future<Observation> _oppoReview(ReleaseTask job) async {
    final pkg = job.identifier;
    if (job.files.length == 2) {
      final multi = object(
        (await _op('app/multi-info', {'pkg_name': pkg}))['data'],
      );
      if (multi['pkg_name'] != pkg || value(multi['pkg_symbol']) != '1') {
        return _unclear;
      }
      final versions = object(multi['apk_info']).values.map(object).toList();
      final results = <Observation>[];
      for (final file in job.files) {
        final matches = versions.where(
          (v) =>
              value(v['cpu_code']) == file.role &&
              value(v['version_code']) == file.build,
        );
        if (matches.length != 1) return _unclear;
        final entry = matches.single;
        if (entry['app_id'] != null &&
                value(entry['app_id']) != value(multi['app_id']) ||
            entry['version_name'] != null &&
                value(entry['version_name']) != file.version) {
          return _unclear;
        }
        results.add(_oppoStatus(entry));
      }
      return results.first.stage == results.last.stage
          ? results.first
          : _unclear;
    }
    final info = object((await _op('app/info', {'pkg_name': pkg}))['data']);
    if (info['pkg_name'] != pkg || !_sameBuild(job, info['version_code'])) {
      return _unclear;
    }
    return _oppoStatus(info);
  }
}
