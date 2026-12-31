part of 'store_client.dart';

String _id(Json record) {
  final id = requiredValue(record['id']);
  require(RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id));
  return id;
}

Json _attrs(Json record) => object(record['attributes']);
String _linkedId(Json row, String key) =>
    _id(object(object(object(row['relationships'])[key])['data']));

Json _relation(String type, String id) => {
  'data': {'type': type, 'id': id},
};

Json _latestPublishedIos(List<Json> versions) {
  require(versions.isNotEmpty, 'Apple 未找到已上架的 iOS 版本');
  // Apple can keep older versions in READY_FOR_DISTRIBUTION.
  var latest = versions.first;
  List<int>? highest;
  var tied = false;
  for (final version in versions) {
    final attrs = _attrs(version);
    require(
      attrs['platform'] == 'IOS' &&
          attrs['appVersionState'] == 'READY_FOR_DISTRIBUTION',
      'Apple 返回的平台或版本状态不一致，请在 App Store Connect 核对',
    );
    final parts = iosVersion(requiredValue(attrs['versionString']));
    if (parts == null) {
      throw const StoreFailure('Apple 返回的 iOS 版本号无法比较，请核对版本记录');
    }
    final order = highest == null ? 1 : compareParts(parts, highest);
    if (order > 0) {
      highest = parts;
      latest = version;
      tied = false;
    } else if (order == 0) {
      tied = true;
    }
  }
  require(!tied, 'Apple 返回了多条相同的最高版本，请在 App Store Connect 核对');
  return latest;
}

extension AppleStore on StoreClient {
  static const _api = 'https://api.appstoreconnect.apple.com/v1';
  static const _apiV2 = 'https://api.appstoreconnect.apple.com/v2';

  Future<Json> _apple(
    String path, {
    String api = _api,
    Fields? query,
    String? type,
    String? id,
    Json? attrs,
    Json? links,
  }) async {
    require(market == Market.apple);
    return request(
      '$api/$path',
      method: type == null
          ? 'GET'
          : id == null
          ? 'POST'
          : 'PATCH',
      headers: {'Authorization': 'Bearer ${await token()}'},
      query: query,
      write: type != null,
      json: type == null
          ? null
          : {
              'data': {
                'type': type,
                'id': ?id,
                'attributes': ?attrs,
                'relationships': ?links,
              },
            },
    );
  }

  Future<List<Json>> _list(
    String path, [
    Fields? query,
    String api = _api,
  ]) async {
    final records = <Json>[];
    final cursors = <String>{};
    var params = query;
    int? total;
    while (true) {
      final result = await _apple(path, query: params, api: api);
      records.addAll(rows(result['data']));
      final paging = (result['meta'] as Json?)?['paging'] as Json?;
      total ??= paging?['total'] as int?;
      final next = (result['links'] as Json?)?['next'] as String?;
      var cursor = paging?['nextCursor'] as String?;
      if (next != null) {
        // Only take the cursor. Keep credentials and filters on the original endpoint.
        final endpoint = Uri.parse('$api/$path');
        final uri = endpoint.resolve(next);
        final values = uri.queryParametersAll['cursor'];
        require(
          uri.scheme == endpoint.scheme &&
              uri.authority == endpoint.authority &&
              uri.path == endpoint.path &&
              !uri.hasFragment &&
              values?.length == 1,
          'Apple 分页链接异常，请稍后重试',
        );
        cursor = values!.single;
      }
      if (cursor == null) {
        require(
          total == null || records.length == total,
          'Apple 返回的记录数不完整，请重新查询',
        );
        return records;
      }
      require(
        cursor.trim().isNotEmpty && cursors.add(cursor) && cursors.length < 20,
        'Apple 分页异常或页数过多，请稍后重试',
      );
      params = {...?query, 'cursor': cursor};
    }
  }

  Future<List<Json>> _appsForBundle(String package) async {
    final apps = await _list('apps', {'filter[bundleId]': package});
    // The server can also return apps with similar bundle identifiers.
    return apps.where((app) => _attrs(app)['bundleId'] == package).toList();
  }

  Future<Listing> appleListing(String package, {String? remote}) async {
    final numericId = RegExp(r'^[0-9]+$');
    require(
      remote == null || numericId.hasMatch(remote),
      '请填写 App Store Connect 中的数字 Apple ID，或留空按 Bundle ID 查询',
    );
    final apps = remote == null
        ? await _appsForBundle(package)
        : await _list('apps', {'filter[id]': remote});
    require(
      apps.isNotEmpty,
      remote == null
          ? '当前账号未查到此 Bundle ID。请核对应用访问权限，或填写数字 Apple ID 查询。'
          : '当前账号未查到此 Apple ID。请核对数字 ID 和应用访问权限。',
    );
    require(apps.length == 1, 'Apple 返回多个应用，请核对数字 Apple ID 和 Bundle ID');
    final app = apps.single;
    final id = _id(app), info = _attrs(app);
    require(numericId.hasMatch(id), 'Apple 应用 ID 无效');
    require(remote == null || remote == id, '商店返回的 Apple ID 与指定的应用不一致');
    require(info['bundleId'] == package, '商店应用的 Bundle ID 与所选安装包不一致');
    final published = _latestPublishedIos(
      await _list('apps/$id/appStoreVersions', {
        'filter[platform]': 'IOS',
        'filter[appVersionState]': 'READY_FOR_DISTRIBUTION',
        'fields[appStoreVersions]': 'platform,versionString,appVersionState',
        'limit': '200',
      }),
    );
    final active = await _list('reviewSubmissions', {
      'filter[app]': id,
      'filter[platform]': 'IOS',
      'filter[state]': 'READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING,COMPLETING',
    });
    final drafts = await _list('apps/$id/appStoreVersions', {
      'filter[platform]': 'IOS',
      'filter[appVersionState]': 'PREPARE_FOR_SUBMISSION,READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,ACCEPTED,INVALID_BINARY,PENDING_DEVELOPER_RELEASE,PENDING_APPLE_RELEASE,PROCESSING_FOR_DISTRIBUTION,WAITING_FOR_EXPORT_COMPLIANCE,REJECTED,METADATA_REJECTED,DEVELOPER_REJECTED',
      'include': 'build',
    });
    final draft = drafts.length == 1 && active.isEmpty ? drafts.single : null;
    final editable =
        draft != null &&
        _attrs(draft)['platform'] == 'IOS' &&
        {
          'PREPARE_FOR_SUBMISSION',
          'REJECTED',
          'METADATA_REJECTED',
          'DEVELOPER_REJECTED',
        }.contains(_attrs(draft)['appVersionState']);
    final blockedByCompliance = drafts.any(
      (d) => _attrs(d)['appVersionState'] == 'WAITING_FOR_EXPORT_COMPLIANCE',
    );
    final block = blockedByCompliance
        ? 'Apple 等待出口合规声明，请先在 App Store Connect 核实'
        : active.any((r) => r['attributes']?['state'] == 'UNRESOLVED_ISSUES')
        ? '请在 App Store Connect 处理原审核单中被拒的项目，核实后再刷新。不会创建新的审核单'
        : active.isNotEmpty || drafts.isNotEmpty && !editable
        ? 'Apple 已有待处理版本或审核项目，请先在后台核对'
        : '';
    final linked =
        editable &&
            object(object(draft['relationships'])['build'])['data'] != null
        ? _linkedId(draft, 'build')
        : '';
    Json? linkedAttributes;
    if (linked.isNotEmpty) {
      final builds = await _list('builds', {
        'filter[app]': id,
        'filter[id]': linked,
        'filter[preReleaseVersion.version]': requiredValue(
          _attrs(draft!)['versionString'],
        ),
        'filter[preReleaseVersion.platform]': 'IOS',
      });
      require(
        builds.length == 1 && _id(builds.single) == linked,
        'Apple 草稿构建归属无法核实',
      );
      linkedAttributes = _attrs(builds.single);
    }
    final localeVersion = editable ? _id(draft) : _id(published);
    final locales = await _list(
      'appStoreVersions/$localeVersion/appStoreVersionLocalizations',
    );
    return Listing(
      (identifier: package, remoteId: id, name: requiredValue(info['name'])),
      requiredValue(_attrs(published)['versionString']),
      '',
      {
        'language': requiredValue(info['primaryLocale']),
        'versionId': _id(published),
        'translations': {
          for (final l in locales)
            requiredValue(_attrs(l)['locale']): value(_attrs(l)['whatsNew']),
        },
        if (editable) ...{
          'draftId': _id(draft),
          'draftVersion': requiredValue(_attrs(draft)['versionString']),
          'draftState': _attrs(draft)['appVersionState'],
          'draftBuild': linked,
          if (linkedAttributes != null) ...{
            'draftNumber': requiredValue(linkedAttributes['version']),
            'draftUsable':
                linkedAttributes['expired'] == false &&
                linkedAttributes['processingState'] == 'VALID',
          },
        },
      },
      defaults: {
        for (final l in locales)
          if (_attrs(l)['locale'] == info['primaryLocale'])
            ..._available(_attrs(l), ['description']),
      },
      block: block,
    );
  }

  Future<String> uploadApple(String app, PackageBody body) async {
    final f = body.file;
    final upload = _id(
      object(
        (await _apple(
          'buildUploads',
          type: 'buildUploads',
          attrs: {
            'cfBundleShortVersionString': f.version,
            'cfBundleVersion': f.build,
            'platform': 'IOS',
          },
          links: {'app': _relation('apps', app)},
        ))['data'],
      ),
    );
    remember('upload', upload);
    final resource = object(
      (await _apple(
        'buildUploadFiles',
        type: 'buildUploadFiles',
        attrs: {
          'fileName': f.name,
          'fileSize': f.size,
          'uti': 'com.apple.ipa',
          'assetType': 'ASSET',
        },
        links: {'buildUpload': _relation('buildUploads', upload)},
      ))['data'],
    );
    final fileId = _id(resource);
    remember('asset', fileId);
    final ops = rows(_attrs(resource)['uploadOperations']).toList()
      ..sort((a, b) => (a['offset'] as int).compareTo(b['offset'] as int));
    var offset = 0;
    for (final op in ops) {
      final length = op['length'] as int;
      require(
        op['method'] == 'PUT' &&
            op['offset'] == offset &&
            length > 0 &&
            offset + length <= f.size,
        'Apple 上传分段异常',
      );
      final headers = {
        for (final h in rows(op['requestHeaders']))
          requiredValue(h['name']): requiredValue(h['value']),
      };
      await put(
        requiredValue(op['url']),
        headers,
        body.read(offset, offset + length),
        length,
      );
      offset += length;
    }
    require(offset == f.size, 'Apple 文件分段不完整');
    final confirmation = await _apple(
      'buildUploadFiles/$fileId',
      type: 'buildUploadFiles',
      id: fileId,
      attrs: {'uploaded': true},
    );
    final asset = object(confirmation['data']);
    final delivery = _attrs(asset)['assetDeliveryState'];
    require(
      _id(asset) == fileId &&
          (delivery == null ||
              {
                'UPLOAD_COMPLETE',
                'COMPLETE',
              }.contains(object(delivery)['state'])),
      'Apple 未确认当前文件已提交，请核实构建处理状态',
    );
    return upload;
  }

  Future<String?> appleBuild(
    String upload,
    String app,
    TransferFile file,
  ) async {
    final record = object(
      (await _apple(
        'buildUploads/$upload',
        query: {'include': 'build'},
      ))['data'],
    );
    final a = _attrs(record);
    require(
      _id(record) == upload &&
          a['cfBundleVersion'] == file.build &&
          a['cfBundleShortVersionString'] == file.version &&
          a['platform'] == 'IOS',
    );
    final state = object(a['state'])['state'];
    if (state == 'FAILED') {
      throw const StoreTaskFailed('Apple 构建上传处理失败，请检查构建');
    }
    if (state == 'AWAITING_UPLOAD' || state == 'PROCESSING') return null;
    require(state == 'COMPLETE', 'Apple 构建上传状态无法识别');
    final build = _linkedId(record, 'build');
    final matches = await _list('builds', {
      'filter[app]': app,
      'filter[id]': build,
      'filter[version]': file.build,
      'filter[preReleaseVersion.version]': file.version,
      'filter[preReleaseVersion.platform]': 'IOS',
    });
    if (matches.isEmpty) return null;
    final b = _attrs(matches.single);
    require(
      _id(matches.single) == build &&
          b['version'] == file.build &&
          b['expired'] == false &&
          {'PROCESSING', 'VALID'}.contains(b['processingState']),
      'Apple 构建无效或已过期',
    );
    return b['processingState'] == 'VALID' ? build : null;
  }

  Future<String> submitApple(
    ReleaseTask j,
    Listing listing,
    String build,
  ) async {
    require(
      j.action == PublishAction.manual ||
          j.action == PublishAction.automatic ||
          j.action == PublishAction.scheduled,
    );
    final app = _relation('apps', j.remote);
    final existing = listing.data['draftId'] as String?;
    if (existing != null) {
      require(
        existing == j.input['resumeDraft'] &&
            listing.data['draftVersion'] == j.version,
        'Apple 草稿已变更，请重新核验',
      );
    }
    final version = _id(
      object(
        (await _apple(
          existing == null ? 'appStoreVersions' : 'appStoreVersions/$existing',
          type: 'appStoreVersions',
          id: existing,
          attrs: {
            if (existing == null) 'platform': 'IOS',
            'versionString': j.version,
            if (j.action == PublishAction.scheduled) ...{
              'earliestReleaseDate': releaseInstant(j.extras[releaseTimeKey])!
                  .toIso8601String(),
              'releaseType': 'SCHEDULED',
            } else
              'releaseType': j.action == PublishAction.manual
                  ? 'MANUAL'
                  : 'AFTER_APPROVAL',
          },
          links: {
            if (existing == null) 'app': app,
            'build': _relation('builds', build),
          },
        ))['data'],
      ),
    );
    require(existing == null || version == existing, '草稿版本不匹配');
    remember('version', version);
    final locales = await _list(
      'appStoreVersions/$version/appStoreVersionLocalizations',
    );
    final selected = listing.notesByLocale(j.notes, j.extras, market.noteLimit);
    final ids = {
      for (final l in locales) requiredValue(_attrs(l)['locale']): _id(l),
    };
    require(selected.keys.every(ids.containsKey), 'Apple 草稿缺少选定语言，请在后台核实');
    for (final e in selected.entries) {
      final locale = ids[e.key]!;
      await _apple(
        'appStoreVersionLocalizations/$locale',
        type: 'appStoreVersionLocalizations',
        id: locale,
        attrs: {
          'whatsNew': e.value,
          if (e.key == listing.data['language'])
            ...listing.changes(j.extras, ['description']),
        },
      );
    }
    final review = _id(
      object(
        (await _apple(
          'reviewSubmissions',
          type: 'reviewSubmissions',
          attrs: {'platform': 'IOS'},
          links: {'app': app},
        ))['data'],
      ),
    );
    remember('review', review);
    final item = _id(
      object(
        (await _apple(
          'reviewSubmissionItems',
          type: 'reviewSubmissionItems',
          links: {
            'reviewSubmission': _relation('reviewSubmissions', review),
            'appStoreVersion': _relation('appStoreVersions', version),
          },
        ))['data'],
      ),
    );
    remember('item', item);
    require(await _reviewMatches(review, item, version), 'Apple 审核范围发生变化');
    await _verifyAppleTarget(j, version, build);
    submitting = true;
    final submitted = object(
      (await _apple(
        'reviewSubmissions/$review',
        type: 'reviewSubmissions',
        id: review,
        attrs: {'submitted': true},
      ))['data'],
    );
    require(_id(submitted) == review && _accepted(_attrs(submitted)['state']));
    return review;
  }

  Future<void> _verifyAppleTarget(
    ReleaseTask j,
    String version,
    String build,
  ) async {
    final latest = await _list('apps/${j.remote}/appStoreVersions', {
      'filter[id]': version,
      'filter[platform]': 'IOS',
      'include': 'build',
    });
    require(
      latest.length == 1 &&
          _id(latest.single) == version &&
          _linkedId(latest.single, 'build') == build,
      'Apple 送审前构建已变化',
    );
    final attrs = _attrs(latest.single);
    final releaseType = switch (j.action) {
      PublishAction.manual => 'MANUAL',
      PublishAction.scheduled => 'SCHEDULED',
      PublishAction.automatic => 'AFTER_APPROVAL',
      _ => '',
    };
    require(
      attrs['versionString'] == j.version &&
          attrs['platform'] == 'IOS' &&
          attrs['releaseType'] == releaseType &&
          (j.action != PublishAction.scheduled ||
              DateTime.tryParse(value(attrs['earliestReleaseDate']))?.toUtc() ==
                  releaseInstant(j.extras[releaseTimeKey])),
      'Apple 版本、发布方式或预约时间与确认不符，已停止提审',
    );
  }

  bool _accepted(Object? state) => {
    'WAITING_FOR_REVIEW',
    'IN_REVIEW',
    'COMPLETING',
    'COMPLETE',
    'UNRESOLVED_ISSUES',
  }.contains(state);
  Future<bool> _reviewMatches(
    String review,
    String item,
    String version,
  ) async {
    final items = await _list('reviewSubmissions/$review/items', {
      'include': 'appStoreVersion',
    });
    return items.length == 1 &&
        _id(items.single) == item &&
        _linkedId(items.single, 'appStoreVersion') == version;
  }

  Future<bool> appleAccepted(ReleaseTask j, String review) async {
    final build = checkpoints['build'];
    final item = checkpoints['item'], version = checkpoints['version'];
    if (build == null ||
        item == null ||
        version == null ||
        !await _reviewMatches(review, item, version)) {
      return false;
    }
    await _verifyAppleTarget(j, version, build);
    final r = object((await _apple('reviewSubmissions/$review'))['data']);
    return _id(r) == review && _accepted(_attrs(r)['state']);
  }

  Future<String> releaseApple(
    String app,
    String version, {
    required String build,
    required bool confirmed,
  }) async {
    require(confirmed && RegExp(r'^[0-9]+$').hasMatch(app));
    final records = await _list('apps/$app/appStoreVersions', {
      'filter[platform]': 'IOS',
      'filter[appVersionState]': 'PENDING_DEVELOPER_RELEASE',
      'include': 'build',
    });
    require(
      records.length == 1 &&
          _id(records.single) == version &&
          _linkedId(records.single, 'build') == build &&
          _attrs(records.single)['releaseType'] == 'MANUAL' &&
          _attrs(records.single)['appVersionState'] ==
              'PENDING_DEVELOPER_RELEASE',
    );
    return _id(
      object(
        (await _apple(
          'appStoreVersionReleaseRequests',
          type: 'appStoreVersionReleaseRequests',
          links: {'appStoreVersion': _relation('appStoreVersions', version)},
        ))['data'],
      ),
    );
  }
}
