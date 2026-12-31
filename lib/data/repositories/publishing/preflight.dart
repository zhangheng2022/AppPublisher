part of 'publish_repository.dart';

enum RepairTarget { summary, account, package, notes, action, materials }

class TargetCheck {
  RepairTarget repair = RepairTarget.summary;
  TargetCheck(
    this.target,
    this.account,
    this.link,
    this.files,
    this.notes,
    this.errors,
    this.skip,
    this.unverified,
  );
  Listing? listing;
  ReleaseTask? repeat;
  int? get origin => repeat?.id ?? target.origin;
  bool apkIcon = false;
  Map<String, String> extras = {};
  final DraftTarget target;
  final Account? account;
  final AppLink? link;
  final List<LocalPackage> files;
  final String notes;
  final List<String> errors;
  final bool skip, unverified;
  final _imageDigests = <String, ({String data, String digest})>{};

  String imageDigest(String key) {
    final data = extras[key]!;
    final cached = _imageDigests[key];
    if (cached != null && cached.data == data) return cached.digest;
    try {
      final digest = sha256.convert(base64Decode(data)).toString();
      _imageDigests[key] = (data: data, digest: digest);
      return digest;
    } on FormatException {
      return '图片损坏，请重新选择';
    }
  }

  String? get reuseBuild =>
      listing?.data['draftNumber'] != null &&
          listing!.data['draftNumber'] == files.first.info.build
      ? listing!.data['draftBuild'] as String
      : null;
  bool get eligible => errors.isEmpty && !skip;

  Map<String, Object?> toJson() => {
    'origin': ?origin,
    'repeatRevision': ?repeat?.review?.revision,
    'market': target.market.name,
    'binding': target.linkId,
    'identifier': target.identifier,
    'platform': target.market.platform,
    'account': target.accountId,
    'revision': target.accountRevision,
    'alias': account?.alias,
    'remoteId': target.remoteId,
    'title': link?.remote.name,
    'action': target.action.name,
    'notes': notes,
    'signatureRisk': unverified,
    if (listing != null) ...{
      'stamp': listing!.stamp,
      'reuseBuild': ?reuseBuild,
      if (listing!.data['draftId'] != null)
        'resumeDraft': listing!.data['draftId'],
      'extras': extras,
      'manualKeys': target.extras.keys.toList(),
      'storeKeys': [
        for (final e in extras.entries)
          if (listing!.defaults[e.key] == e.value) e.key,
      ],
      'language': ?listing!.data['language'],
      if (apkIcon) 'apkIcon': true,
      'arm64': const {
        ApkKind.arm64,
        ApkKind.only64,
      }.contains(files.first.info.apkKind),
      'onlineBuild': listing!.onlineBuild,
      'onlineVersion': listing!.onlineVersion,
      if (target.market == Market.xiaomi && listing!.onlineBuild.isNotEmpty)
        'queryLive': true,
    },
    'files': [
      for (final (index, file) in files.indexed)
        {
          'role': target.dual ? (index == 0 ? '32' : '64') : 'single',
          'hash': file.hash,
          'filename': file.filename,
          'version': file.info.version,
          'build': file.info.build,
          'signature': file.info.signature.status.name,
          'signer': file.info.signature.signer,
        },
    ],
  };
}

class Preflight {
  Preflight._(this.appId, this.revision, this.results)
    : _fingerprint = jsonEncode([
        for (final r in results) [r.toJson(), r.errors, r.skip],
      ]);
  final int appId, revision;
  final List<TargetCheck> results;
  Iterable<TargetCheck> get included => results.where((r) => r.eligible);
  bool get resumesDraft =>
      included.any((r) => r.listing?.data['draftId'] != null);
  bool get usesApkIcon => included.any((r) => r.apkIcon);
  bool get signatureRisk => included.any((r) => r.unverified);
  bool get versionRisk {
    final versions = <String>{};
    final builds = <String, String>{};
    for (final r in included) {
      final info = r.files.first.info;
      versions.add(info.version);
      final platform = info.identity.platform;
      final codes = r.files.map((file) => file.info.build).join(' / ');
      if (builds.putIfAbsent(platform, () => codes) != codes) return true;
    }
    return versions.length > 1;
  }

  final String _fingerprint;
}

typedef _Inspection = ({LocalPackage? file, String? error});

extension _PreflightChecks on PublishRepository {
  TargetCheck _validate(
    PublishDraft draft,
    DraftTarget row,
    Accounts metadata,
    Library current,
    Map<String, _Inspection> checks,
  ) {
    final errors = <String>[];
    if (_store.tasks.reviewing(row.market.name, row.identifier, row.remoteId)) {
      errors.add(
        row.market == Market.tencent
            ? '应用宝仍有未结束的审核或上架记录。请在后台核对版本，再到发布记录刷新或记录核实结果'
            : '此目标有未结束的审核或上架记录，请先核实',
      );
    }
    if (row.origin case final int origin) {
      final prior = _store.tasks.job(origin);
      if (prior.app != draft.appId ||
          prior.market != row.market ||
          prior.identifier != row.identifier ||
          prior.review?.resolution?.batch != null ||
          prior.review?.stage != ReviewStage.rejected) {
        errors.add('原驳回记录已变化，请重新选择目标');
      }
    }
    var repair = errors.isEmpty ? RepairTarget.account : RepairTarget.summary;
    final a = metadata.find(row.accountId);
    final link = metadata.links.where((l) => l.id == row.linkId).firstOrNull;
    if (a == null || !a.usable) {
      errors.add('账号已停用或删除，请检查渠道账号');
    } else if (!a.online || _live == null) {
      errors.add('请重新核验渠道账号');
    } else if (a.market != row.market || a.revision != row.accountRevision) {
      errors.add('账号已变更，请重新选择目标');
    }
    if (link == null ||
        link.target.appId != draft.appId ||
        link.accountId != row.accountId ||
        link.target.identity != row.identity ||
        link.remote.remoteId != row.remoteId ||
        !_store.accounts.owns(link.target)) {
      errors.add('绑定已变化，请重新选择目标');
    } else if (!link.matched) {
      errors.add('请在渠道配置中核验应用');
    }

    if (errors.isEmpty) repair = RepairTarget.package;
    final files = <LocalPackage>[];
    for (final (index, hash) in row.hashes.indexed) {
      final role = row.dual ? (index == 0 ? '32 位' : '64 位') : '';
      if (hash == null) {
        errors.add('请选择$role安装包');
        continue;
      }
      final result = checks[hash];
      final p = result?.file;
      final latest = current.find(hash);
      if (p == null ||
          latest == null ||
          latest.appId != draft.appId ||
          !latest.cached ||
          latest.info.signature.status.blocked) {
        errors.add('$role${result?.error ?? "副本不可用，请重新选包"}');
        continue;
      }
      files.add(p);
      if (p.info.identity != row.identity) errors.add('平台或包标识不一致');
      if (row.dual &&
          p.info.apkKind != (index == 0 ? ApkKind.arm32 : ApkKind.arm64)) {
        errors.add('$role包架构不匹配');
      }
    }
    if (row.dual) {
      if (!row.market.liveDual) {
        errors.add('该渠道未启用双包');
      }
      if (files.length == 2) {
        final x = files.first.info, y = files.last.info;
        if (row.first == row.second) errors.add('双包不能使用同一文件');
        if (x.version != y.version) errors.add('双包版本名称不一致');
        if (x.signature.signer != null &&
            y.signature.signer != null &&
            x.signature.signer != y.signature.signer) {
          errors.add('双包签名身份不一致');
        }
      }
    }
    final notes = row.notes ?? draft.notes;
    final upload = row.action == PublishAction.upload;
    final problem = row.market.liveProblem(row.action, notes);
    if (errors.isEmpty) {
      repair = problem == null
          ? (upload && row.market == Market.xiaomi
                ? RepairTarget.action
                : RepairTarget.summary)
          : row.market.supportsAction(row.action)
          ? RepairTarget.notes
          : RepairTarget.action;
    }
    if (problem != null) errors.add(problem);
    return TargetCheck(
      row,
      a,
      link,
      files,
      notes,
      errors,
      upload && row.market == Market.xiaomi,
      files.any(
        (p) =>
            p.info.signature.status == Signature.detected ||
            row.dual && p.info.signature.signer == null,
      ),
    )..repair = repair;
  }

  Future<void> _checkStore(int appId, TargetCheck r) async {
    final t = r.target;
    var source = RepairTarget.summary;
    try {
      final repeat = _store.tasks.rejectedBuild(appId, r.toJson());
      r.repeat = repeat;
      source = RepairTarget.account;
      final listing = await _live!.lookup(
        r.account!,
        t.identifier,
        remote: t.remoteId,
        honorLanguage: t.extras['languageId'],
      );
      source = RepairTarget.summary;
      r.listing = listing;
      final materials = resolveMaterials(
        appId,
        t,
        listing.defaults,
        listing.translations,
        value(listing.data['language']),
      );
      r.extras = {...materials.history, ...materials.store, ...t.extras};
      if (t.market == Market.xiaomi && !r.extras.containsKey('icon')) {
        for (final file in r.files) {
          final icon = await xiaomiIcon(file.info.icon);
          if (icon != null) {
            r.extras['icon'] = icon;
            r.apkIcon = true;
            break;
          }
        }
      }
      listing.requireReady(
        t.market,
        t.action,
        r.origin == null ? null : _store.tasks.job(r.origin!),
        t.accountId,
        t.accountRevision,
        r.extras,
      );
      source = RepairTarget.package;
      final first = r.files.first.info;
      if (t.market == Market.apple) {
        if (repeat != null) {
          final original = _store.tasks.steps(repeat.id);
          require(
            r.reuseBuild != null &&
                r.reuseBuild == original['build'] &&
                listing.data['draftId'] == original['version'] &&
                repeat.files.single.hash == r.files.single.hash,
            '请选用原 IPA 并核对 Apple 草稿绑定的构建，换包时请使用新构建号',
          );
        }
        if (listing.data['draftId'] != null) {
          require(
            t.action != PublishAction.upload &&
                listing.data['draftVersion'] == first.version,
            'Apple 有可编辑草稿，请选择对应版本并明确提审，或先在后台处理',
          );
          require(
            listing.data['draftNumber'] != first.build ||
                listing.data['draftUsable'] == true,
            'Apple 同号构建正在处理、已失效或过期，请核对后再提审',
          );
        }
        final local = iosVersion(first.version),
            published = iosVersion(listing.version);
        require(
          local != null &&
              published != null &&
              compareParts(local, published) > 0,
          'iOS 版本须高于已上架版本 ${listing.version}',
        );
      } else {
        for (final file in r.files) {
          listing.requireUpgrade(t.market, file.info.build, repeat != null);
        }
      }
      source = RepairTarget.materials;
      checkSchedule(t.action, r.extras, DateTime.now().millisecondsSinceEpoch);
      if (t.extras.containsKey('electronic_cert_url') &&
          !t.extras.containsKey('copyright_url') &&
          (listing.defaults['copyright_url'] ?? '').isEmpty) {
        r.extras['copyright_url'] = t.extras['electronic_cert_url']!;
      }
      if (t.action != PublishAction.upload) {
        checkExtra(t.market, r.extras, store: listing.defaults);
        if (t.market.fieldsForUpdate.containsKey(localizedNotes)) {
          listing.notesByLocale(r.notes, r.extras, t.market.noteLimit);
        }
      }
    } on DraftError catch (e) {
      r.repair = source;
      r.errors.add(e.message);
    } on StoreFailure catch (e) {
      r.repair = source;
      r.errors.add(e.message);
    } catch (_) {
      r.errors.add('无法核对线上版本或资料');
    }
  }
}
