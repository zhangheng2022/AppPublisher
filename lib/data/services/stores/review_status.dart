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

// A single reported version code cannot establish both Android artifacts.
bool _sameBuild(ReleaseTask job, Object? version) =>
    job.files.every((file) => file.build == value(version));

extension StoreReview on StoreClient {
  Future<Observation> reviewStatus(ReleaseTask job) async {
    require(account.id == job.account && market == job.market);
    return switch (market) {
      Market.huawei => _huaweiReview(job),
      Market.honor => _honorReview(job),
      Market.oppo => _oppoReview(job),
      Market.vivo => _vivoReview(job),
      Market.tencent => _tencentReview(job),
      Market.xiaomi => _xiaomiReview(job),
      Market.apple => _appleStatus(job),
    };
  }

  Future<Observation> _appleStatus(ReleaseTask j) async {
    final version = checkpoints['version'],
        build = checkpoints['build'],
        review = checkpoints['review'];
    if (version == null || build == null || review == null) return _unclear;
    final apps = await _appsForBundle(j.identifier);
    if (apps.length != 1 || _id(apps.single) != j.remote) {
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
    final state = attrs['appVersionState'];
    final itemState = _attrs(items.single)['state'];
    if (itemState == 'REMOVED' || state == 'DEVELOPER_REJECTED') {
      return const Observation(ReviewStage.withdrawn);
    }
    if (state == 'WAITING_FOR_EXPORT_COMPLIANCE') {
      return const Observation(
        ReviewStage.compliance,
        '请在 App Store Connect 核实出口合规声明',
      );
    }
    if ({'REJECTED', 'METADATA_REJECTED', 'INVALID_BINARY'}.contains(state)) {
      if (j.repeatsBuild && itemState != 'REJECTED') return _unclear;
      return _rejected();
    }
    if (itemState == 'REJECTED') return _rejected();
    if (!{'ACCEPTED', 'APPROVED', 'READY_FOR_REVIEW'}.contains(itemState)) {
      return _unclear;
    }
    if (state == 'PENDING_DEVELOPER_RELEASE') {
      if (j.action == PublishAction.scheduled &&
          itemState == 'APPROVED' &&
          attrs['releaseType'] == 'SCHEDULED') {
        final confirmed = DateTime.tryParse(
          value(attrs['earliestReleaseDate']),
        );
        return confirmed != null &&
                confirmed.toUtc() == releaseInstant(j.extras[releaseTimeKey])
            ? _processing
            : _unclear;
      }
      return j.action == PublishAction.manual &&
              attrs['releaseType'] == 'MANUAL' &&
              itemState == 'APPROVED'
          ? const Observation(ReviewStage.ready)
          : _unclear;
    }
    if (state == 'READY_FOR_DISTRIBUTION') {
      if (itemState != 'APPROVED' || attrs['downloadable'] != true) {
        return _unclear;
      }
      // The v1 include is capped at 50 territories. Read the paginated v2 collection.
      final availability = await _apple('apps/${j.remote}/appAvailabilityV2');
      final id = _id(object(availability['data']));
      final territories = await _list(
        'appAvailabilities/$id/territoryAvailabilities',
        {'limit': '200'},
        AppleStore._apiV2,
      );
      final available = territories.any((entry) {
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
