part of 'store_client.dart';

const _unclear = Observation(ReviewStage.unknown, '当前记录无法证明本次版本状态，请在商店后台核实');
const _reviewing = Observation(ReviewStage.reviewing);
const _listed = Observation(ReviewStage.listed);
const _processing = Observation(ReviewStage.processing);

Observation _rejected([Object? reason]) {
  final text = value(reason);
  return Observation(
    ReviewStage.rejected,
    safeReviewText(text) ? text : '请在商店后台查看驳回原因',
  );
}

extension StoreReview on StoreClient {
  Future<Observation> reviewStatus(ReleaseTask job) async {
    require(account.id == job.account && market == job.market && job.live);
    final pkg = job.identifier;
    // A single reported version code cannot establish both Android artifacts.
    bool same(Object? version) =>
        job.files.every((file) => file.build == value(version));
    final app = {'appId': job.remote};
    switch (market) {
      case Market.apple:
        return _appleStatus(job);
      case Market.huawei:
        final apps = rows(
          (await _hw('appid-list', {'packageName': pkg}))['appids'],
        );
        if (apps.length != 1 || value(apps.single['value']) != job.remote) {
          return _unclear;
        }
        final data = object((await _hw('app-info', app))['appInfo']);
        final state = value(data['releaseState']);
        if (same(data['onShelfVersionCode']) && state == '0') return _listed;
        if (!same(data['versionCode'])) return _unclear;
        return switch (state) {
          '4' || '5' => _reviewing,
          '1' || '8' => _rejected(data['auditReason']),
          '3' => _processing,
          _ => _unclear,
        };
      case Market.honor:
        final release = object(
          (await _hon('get-app-current-release', app))['data'],
        );
        final id = checkpoints['review'] ?? job.receipt;
        if (id == null ||
            value(release['releaseId']) != id ||
            !same(release['versionCode'])) {
          return _unclear;
        }
        final details = object((await _hon('get-app-detail', app))['data']);
        final basic = object(details['basicInfo']);
        if (basic['packageName'] != pkg ||
            value(basic['appId']) != job.remote) {
          return _unclear;
        }
        return switch (value(release['auditResult'])) {
          '0' => _reviewing,
          '1' =>
            same(object(details['releaseInfo'])['versionCode'])
                ? _listed
                : _processing,
          '2' => _rejected(release['auditReason']),
          _ => _unclear,
        };
      case Market.oppo:
        if (!await checkAndroid(job)) return _unclear;
        final info = object((await _op('app/info', {'pkg_name': pkg}))['data']);
        if (info['pkg_name'] != pkg || !same(info['version_code'])) {
          return _unclear;
        }
        if (value(info['audit_status']) == '111' &&
            value(info['update_info_check']) != '1') {
          return _listed;
        }
        return _unclear;
      case Market.vivo:
        final info = object(
          (await _vivo('app.query.details', {'packageName': pkg}))['data'],
        );
        if (info['packageName'] != pkg || !same(info['versionCode'])) {
          return _unclear;
        }
        return switch (value(info['status'])) {
          '2' => _reviewing,
          '3' => value(info['saleStatus']) == '1' ? _listed : _unclear,
          '4' => _rejected(info['auditReason'] ?? info['rejectReason']),
          _ => _unclear,
        };
      case Market.tencent:
        if (job.remote != account.scope) return _unclear;
        final state = await _qq('query_app_update_status', pkg);
        final info = await _qq('query_app_detail', pkg);
        if (info['pkg_name'] != pkg ||
            (state['pkg_name'] != null && state['pkg_name'] != pkg)) {
          return _unclear;
        }
        final code = state['version_code'] ?? state['VersionCode'];
        if (code != null && !same(code)) return _unclear;
        if (value(state['audit_status']) == '3' && same(info['VersionCode'])) {
          return _listed;
        }
        if (code == null) return _unclear;
        return switch (value(state['audit_status'])) {
          '1' => _reviewing,
          '2' => _rejected(state['audit_msg']),
          '3' => _processing,
          _ => _unclear,
        };
      case Market.xiaomi:
        return _unclear;
    }
  }

  Future<Observation> _appleStatus(ReleaseTask j) async {
    final version = checkpoints['version'],
        build = checkpoints['build'],
        review = checkpoints['review'];
    if (version == null || build == null || review == null) return _unclear;
    final apps = await _list('apps', {'filter[bundleId]': j.identifier});
    if (apps.length != 1 ||
        _id(apps.single) != j.remote ||
        _attrs(apps.single)['bundleId'] != j.identifier) {
      return _unclear;
    }
    final versions = await _list('apps/${j.remote}/appStoreVersions', {
      'filter[id]': version,
      'filter[platform]': 'IOS',
      'include': 'build',
    });
    if (versions.length != 1 || _id(versions.single) != version) {
      return _unclear;
    }
    final v = versions.single, attrs = _attrs(v);
    if (attrs['platform'] != 'IOS' ||
        attrs['versionString'] != j.version ||
        _linkedId(v, 'build') != build) {
      return _unclear;
    }
    final items = await _list('reviewSubmissions/$review/items', {
      'include': 'appStoreVersion',
    });
    if (items.length != 1 ||
        _linkedId(items.single, 'appStoreVersion') != version ||
        (checkpoints['item'] != null &&
            _id(items.single) != checkpoints['item'])) {
      return _unclear;
    }
    final itemState = _attrs(items.single)['state'];
    if (itemState == 'REMOVED') return _unclear;
    final state = attrs['appVersionState'];
    if ({'REJECTED', 'METADATA_REJECTED', 'INVALID_BINARY'}.contains(state)) {
      return _rejected();
    }
    if (itemState == 'REJECTED') return _rejected();
    if (!{'ACCEPTED', 'APPROVED', 'READY_FOR_REVIEW'}.contains(itemState)) {
      return _unclear;
    }
    if (state == 'PENDING_DEVELOPER_RELEASE') {
      return j.action == PublishAction.manual &&
              attrs['releaseType'] == 'MANUAL' &&
              itemState == 'APPROVED'
          ? const Observation(ReviewStage.ready)
          : _unclear;
    }
    if (state == 'READY_FOR_DISTRIBUTION') {
      if (attrs['downloadable'] == false) return _unclear;
      final availability = await _apple(
        'apps/${j.remote}/appAvailabilityV2',
        query: {'include': 'territoryAvailabilities'},
      );
      final available = rows(availability['included']).any((entry) {
        if (entry['type'] != 'territoryAvailabilities') return false;
        final region = _attrs(entry);
        return region['available'] == true &&
            (region['contentStatuses'] as List<dynamic>?)?.contains(
                  'AVAILABLE',
                ) ==
                true;
      });
      return available ? _listed : _unclear;
    }
    return switch (state) {
      'WAITING_FOR_REVIEW' || 'IN_REVIEW' || 'ACCEPTED' => _reviewing,
      'PROCESSING_FOR_DISTRIBUTION' || 'PENDING_APPLE_RELEASE' => _processing,
      _ => _unclear,
    };
  }
}
