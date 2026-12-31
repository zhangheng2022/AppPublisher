part of 'store_client.dart';

const _honor =
    'https://appmarket-openapi-drcn.cloud.honor.com/openapi/v1/publish';

extension _HonorStore on StoreClient {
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

  Future<Listing> _honorListing(String package, String? honorLanguage) async {
    final id = requiredValue(
      rows((await _hon('get-app-id', {'pkgName': package}))['data'])
          .singleWhere((r) => r['packageName'] == package)['appId'],
    );
    final data = object((await _hon('get-app-detail', {'appId': id}))['data']);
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
        honorLanguage ?? (locales.length == 1 ? byLanguage.keys.single : null);
    final locale = byLanguage[language];
    final languages = byLanguage.keys.toList()..sort();
    final current = object(
      (await _hon('get-app-current-release', {'appId': id}))['data'],
    );
    final audit = value(current['auditResult']);
    final currentBuild = value(current['versionCode']);
    final currentName = value(current['versionName']);
    final editing = audit == '4';
    final approved = audit == '1';
    final rejected = audit == '2';
    var block = switch (audit) {
      '0' => '荣耀正在审核，请等待审核结束后重新预检',
      '1' || '2' || '4' => '',
      _ => '无法确认荣耀当前申请状态，请在荣耀后台核实',
    };
    if (approved || rejected) {
      require((int.tryParse(currentBuild) ?? 0) > 0, '无法核对荣耀当前申请的版本码');
    }
    if (approved) {
      final publish = object(data['publishInfo']);
      final type = value(publish['releaseType']);
      require({'1', '2', '3'}.contains(type), '无法核对荣耀发布方式');
      if (type == '2') {
        final time = DateTime.tryParse(value(publish['releaseTime']));
        require(time != null && time.isUtc, '无法核对荣耀定时发布时间');
        if (time!.millisecondsSinceEpoch > now) {
          block = '荣耀已有定时待发布版本，请等待发布后重新预检';
        }
      }
    }
    if (block.isEmpty) {
      final phase = (await _hon('get-phased-release-info', {
        'appId': id,
      }))['data'];
      if (phase != null) {
        block = switch (value(object(phase)['releaseStatus'])) {
          '1' => '荣耀已有待分阶段发布的版本，请等待全网发布后重新预检',
          '2' => '荣耀正在分阶段发布，请等待全网发布后重新预检',
          '3' => '荣耀分阶段发布已暂停，请先在荣耀后台处理',
          '4' => '',
          _ => '无法核对荣耀分阶段发布状态，请在荣耀后台核实',
        };
      }
    }
    final retry = rejected && block.isEmpty;
    if (retry) block = '荣耀构建 $currentBuild 审核不通过，请从发布记录核实后重提';
    String? draftHash;
    if (editing && data['fileInfo'] != null) {
      final apks = rows(data['fileInfo'])
          .where((f) => value(f['fileType']) == '100');
      require(apks.length <= 1, '荣耀草稿绑定了多个 APK，请在荣耀后台核实');
      final hash = value(apks.firstOrNull?['fileSha256']);
      if (hash.isNotEmpty) draftHash = hash.toLowerCase();
    }
    return _androidListing(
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
        'release': requiredValue(current['releaseId']),
        if (!approved || currentBuild != value(released['versionCode'])) ...{
          'currentBuild': currentBuild,
          'currentVersion': currentName,
          'auditResult': audit,
        },
        'draftHash': ?draftHash,
        if (retry) 'rejected': current['versionCode'],
        'files': data['fileInfo'],
      },
      defaults: {
        if (locale != null) ...{
          'languageId': language!,
          for (final k in ['intro', 'briefIntro']) k: value(locale[k]),
        },
      },
      block: block,
    );
  }

  Future<String> _uploadHonor(ReleaseTask j, PackageBody body) async {
    final f = body.file;
    final id = {'appId': j.remote};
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
  }

  Future<String?> _submitHonor(
    ReleaseTask j,
    Listing info,
    Fields extra,
    String? isoTime,
  ) async {
    final f = j.files.first;
    final id = {'appId': j.remote};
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
        'releaseType': isoTime != null ? 2 : 1,
        'releaseTime': ?isoTime,
      }))['data'],
    );
    remember('review', receipt);
    return receipt;
  }

  Future<bool> _checkHonor(ReleaseTask j, String version) async {
    final r = object(
      (await _hon('get-app-current-release', {'appId': j.remote}))['data'],
    );
    final id = checkpoints['review'] ?? j.receipt;
    return id != null &&
        id.isNotEmpty &&
        value(r['releaseId']) == id &&
        value(r['versionCode']) == version &&
        {'0', '1'}.contains(value(r['auditResult']));
  }

  Future<Observation> _honorReview(ReleaseTask job) async {
    final app = {'appId': job.remote};
    final pkg = job.identifier;
    final release = object(
      (await _hon('get-app-current-release', app))['data'],
    );
    final id = checkpoints['review'] ?? job.receipt;
    if (id == null) return _unclear;
    final current = value(release['releaseId']) == id;
    if (current &&
        (!_sameBuild(job, release['versionCode']) ||
            !{'0', '1', '2'}.contains(value(release['auditResult'])))) {
      return _unclear;
    }
    final approved = checkpoints['approved'] == id;
    Json? audit;
    if (!approved) {
      final matches = rows(
        (await _hon('get-audit-result', {}, {
          'appId': [
            {'appId': int.parse(job.remote), 'releaseId': id},
          ],
        }))['data'],
      ).where((e) => value(e['releaseId']) == id);
      if (matches.length != 1) return _unclear;
      audit = matches.single;
      if ((audit['appId'] != null && value(audit['appId']) != job.remote) ||
          (audit['versionCode'] != null &&
              !_sameBuild(job, audit['versionCode']))) {
        return _unclear;
      }
    }
    final verdict = approved ? '1' : value(audit?['auditResult']);
    if (current && value(release['auditResult']) != verdict && verdict == '1') {
      return _unclear;
    }
    if (!current && verdict != '2') return _unclear;
    final details = object((await _hon('get-app-detail', app))['data']);
    final basic = object(details['basicInfo']);
    if (basic['packageName'] != pkg || value(basic['appId']) != job.remote) {
      return _unclear;
    }
    if (verdict == '1' && !approved) remember('approved', id);
    return switch (verdict) {
      '0' => _reviewing,
      '1' =>
        _sameBuild(job, object(details['releaseInfo'])['versionCode'])
            ? _listed
            : _processing,
      '2' => _rejected(
        audit?['auditMessage'] ??
            (current
                ? release['auditMessage'] ?? release['auditReason']
                : null),
      ),
      _ => _unclear,
    };
  }
}
