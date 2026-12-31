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

extension StoreReview on StoreClient {
  Future<Observation> reviewStatus(ReleaseTask job) async {
    require(account.id == job.account && market == job.market);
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
        final response = await _hw('app-info', app);
        final data = object(response['appInfo']);
        final state = value(data['releaseState']);
        if (same(data['onShelfVersionCode']) && state == '0') return _listed;
        if (!same(data['versionCode'])) return _unclear;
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
      case Market.honor:
        final release = object(
          (await _hon('get-app-current-release', app))['data'],
        );
        final id = checkpoints['review'] ?? job.receipt;
        if (id == null) return _unclear;
        final current = value(release['releaseId']) == id;
        if (current &&
            (!same(release['versionCode']) ||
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
              (audit['versionCode'] != null && !same(audit['versionCode']))) {
            return _unclear;
          }
        }
        final verdict = approved ? '1' : value(audit?['auditResult']);
        if (current &&
            value(release['auditResult']) != verdict &&
            verdict == '1') {
          return _unclear;
        }
        if (!current && verdict != '2') return _unclear;
        final details = object((await _hon('get-app-detail', app))['data']);
        final basic = object(details['basicInfo']);
        if (basic['packageName'] != pkg ||
            value(basic['appId']) != job.remote) {
          return _unclear;
        }
        if (verdict == '1' && !approved) remember('approved', id);
        return switch (verdict) {
          '0' => _reviewing,
          '1' =>
            same(object(details['releaseInfo'])['versionCode'])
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
      case Market.oppo:
        if (job.files.length == 2) {
          final multi = object(
            (await _op('app/multi-info', {'pkg_name': pkg}))['data'],
          );
          if (multi['pkg_name'] != pkg || value(multi['pkg_symbol']) != '1') {
            return _unclear;
          }
          final versions = object(multi['apk_info']).values
              .map(object)
              .toList();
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
        if (info['pkg_name'] != pkg || !same(info['version_code'])) {
          return _unclear;
        }
        return _oppoStatus(info);
      case Market.vivo:
        final info = object(
          (await _vivo('app.query.details', {'packageName': pkg}))['data'],
        );
        if (info['packageName'] != pkg || !same(info['versionCode'])) {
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
            ['unPassReason', 'auditReason', 'rejectReason']
                .map((key) => value(info[key]))
                .where((s) => s.isNotEmpty)
                .firstOrNull,
          ),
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
        if (value(state['audit_status']) == '3' &&
            same(info['VersionCode'] ?? info['version_code'])) {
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
      case Market.xiaomi:
        final package = object(
          (await _mi({'packageName': pkg}))['packageInfo'],
        );
        if (package['packageName'] != pkg || job.remote != pkg) return _unclear;
        final online = value(package['onlineVersionCode']);
        if ((int.tryParse(online) ?? 0) <= 0) return _unclear;
        return Observation(
          ReviewStage.unknown,
          '小米查询返回构建 $online，无法证明本次版本已在架，请在后台核对',
        );
    }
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
