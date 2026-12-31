import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../models/accounts.dart';
import '../../models/packages.dart';
import '../../models/publishing.dart';
import '../../models/release_tasks.dart';
import '../../models/review.dart';
import '../../services/packages/package_reader.dart';
import '../../services/database/package_store.dart';
import '../../services/stores/store_client.dart';
import '../../services/stores/validation.dart';

typedef Materials = ({Fields store, Fields history, Fields translations});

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

class PublishRepository {
  PublishRepository(this._store, this._reader, {required this._live});
  final StoreAccess? _live;
  final PackageStore _store;
  final Future<PackageInfo> Function(String, String) _reader;
  Accounts get accounts => _store.accounts.snapshot({});
  Library get library => _store.snapshot();
  Set<int> get draftIds => _store.drafts.appIds;
  bool has(int id) => _store.drafts.has(id);
  PublishDraft read(int id) => _store.drafts.read(id);

  bool isUnsaved(PublishDraft draft) => _store.drafts.unsaved.contains(draft);
  void markEdited(PublishDraft draft) => _store.drafts.unsaved.add(draft);
  void discardEdits(PublishDraft draft) => _store.drafts.unsaved.remove(draft);

  void _writeDraft(PublishDraft draft, {bool notesOnly = false}) {
    if (draft.rows.any((row) => unsafeTestNote(row.extras['test_desc']))) {
      throw const DraftError(unsafeTestNoteMessage);
    }
    _store.drafts.write(draft, notesOnly: notesOnly);
  }

  void save(PublishDraft draft, {bool notesOnly = false}) {
    _store.transaction(() => _writeDraft(draft, notesOnly: notesOnly));
    draft.revision++;
    discardEdits(draft);
  }

  Materials resolveMaterials(
    int appId,
    DraftTarget row,
    Fields defaults,
    Fields translations,
    String language,
  ) => (
    store: {
      for (final e in defaults.entries)
        // Keep Xiaomi's URL in the remote fingerprint, but only send a draft override.
        if (e.key != 'privacyUrl' && e.value.trim().isNotEmpty) e.key: e.value,
    },
    history: _store.tasks.lastMaterials(appId, row, language),
    translations: translations,
  );

  Future<Materials> materials(int appId, DraftTarget row) async {
    final current = accounts;
    final account = current.find(row.accountId);
    final link = current.links.where((l) => l.id == row.linkId).firstOrNull;
    if (account == null ||
        !account.online ||
        !account.usable ||
        account.revision != row.accountRevision ||
        account.market != row.market ||
        _live == null ||
        link == null ||
        !link.matched ||
        link.accountId != account.id ||
        link.target.appId != appId ||
        link.target.identity != row.identity ||
        link.remote.remoteId != row.remoteId ||
        !_store.accounts.owns(link.target)) {
      throw const DraftError('请先核实账号与应用绑定');
    }
    try {
      final info = await _live.lookup(
        account,
        row.identifier,
        remote: row.remoteId,
        honorLanguage: row.extras['languageId'],
      );
      return resolveMaterials(
        appId,
        row,
        info.defaults,
        info.translations,
        value(info.data['language']),
      );
    } on StoreFailure catch (e) {
      throw DraftError(e.message);
    }
  }

  PublishDraft repair(
    int id, {
    required int revision,
    required int reviewRevision,
    required bool replace,
  }) {
    final j = _store.tasks.job(id);
    final draft = read(j.app);
    if (j.review?.stage != ReviewStage.rejected ||
        j.review?.resolution != null ||
        j.review?.revision != reviewRevision ||
        draft.revision != revision) {
      throw const DraftError('审核状态或草稿已更新，请重新查看');
    }
    final data = accounts;
    final link = data.current((
      appId: j.app,
      identity: (platform: j.market.platform, identifier: j.identifier),
    ), j.market);
    final account = link == null ? null : data.find(link.accountId);
    if (link == null ||
        account == null ||
        !account.usable ||
        !link.matched ||
        !account.online ||
        link.remote.remoteId != j.remote ||
        account.id != j.account ||
        account.revision != j.input['revision']) {
      throw const DraftError('账号或绑定已变化，请重新核验后手动添加目标');
    }
    bool matches(DraftTarget row) =>
        row.market == j.market && row.identifier == j.identifier;
    if (draft.rows.any(matches) && !replace) {
      throw const DraftError('已保留草稿中的同一目标');
    }
    draft.rows.removeWhere(matches);
    final current = library;
    String? hash(int i) {
      final f = j.files[i];
      final p = current.find(f.hash);
      return p != null &&
              p.appId == j.app &&
              p.cached &&
              _store.copy(f.hash).existsSync()
          ? f.hash
          : null;
    }

    draft.rows.add(
      DraftTarget(
        origin: id,
        packageOverride: true,
        actionOverride: true,
        linkId: link.id,
        market: j.market,
        identifier: j.identifier,
        accountId: j.account,
        accountRevision: account.revision,
        remoteId: j.remote,
        dual: j.files.length == 2,
        first: hash(0),
        second: j.files.length == 2 ? hash(1) : null,
        notes: j.notes == draft.notes ? null : j.notes,
        action: j.action,
        extras: {
          for (final e in j.extras.entries)
            if (reusableTestNote(e) &&
                e.key != scheduleVerifiedKey &&
                (j.input['manualKeys'] as List<dynamic>?)?.contains(e.key) !=
                    false)
              e.key: e.value,
        },
      ),
    );
    _store.transaction(() {
      _writeDraft(draft);
      _store.tasks.log(
        id,
        DateTime.now().millisecondsSinceEpoch,
        '已带回草稿，修复后需重新预检和确认',
      );
    });
    draft.revision++;
    return draft;
  }

  Future<void> backfill(int appId) async {
    for (final p in library.forApp(appId)) {
      if (!p.cached ||
          p.info.identity.platform != 'Android' ||
          p.info.apkKind != null) {
        continue;
      }
      final checked = await _inspect(p);
      final kind = checked.file?.info.apkKind;
      if (kind != null) _store.setKind(p.hash, kind);
    }
  }

  Future<_Inspection> _inspect(LocalPackage p) async {
    if (!p.cached) return (file: null, error: '缓存已清理，请重新导入原包');
    if (p.info.signature.status.blocked) {
      return (file: null, error: p.info.signature.status.label);
    }
    try {
      final f = _store.copy(p.hash);
      if (await FileSystemEntity.type(f.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await f.length() != p.size ||
          (await sha256.bind(f.openRead()).single).toString() != p.hash) {
        return (file: null, error: '缓存缺失或摘要变化，请重新导入原包');
      }
      final info = await _reader(
        f.path,
        p.info.identity.platform == 'Android' ? '.apk' : '.ipa',
      );
      if (info.identity != p.info.identity ||
          info.version != p.info.version ||
          info.build != p.info.build) {
        return (file: null, error: '安装包信息与本地索引不符');
      }
      if (info.signature.status.blocked) {
        return (file: null, error: info.signature.status.label);
      }
      if (info.signature.signer != null &&
          p.info.signature.signer != null &&
          info.signature.signer != p.info.signature.signer) {
        return (file: null, error: '签名身份与导入记录不一致');
      }
      return (
        file: LocalPackage(
          hash: p.hash,
          filename: p.filename,
          size: p.size,
          info: info,
          appId: p.appId,
          cached: true,
          used: p.used,
        ),
        error: null,
      );
    } on ImportFailure catch (e) {
      return (file: null, error: e.message);
    } catch (_) {
      return (file: null, error: '无法读取或校验副本，请重新导入');
    }
  }

  Future<Preflight> check(int appId) async {
    final draft = read(appId);
    final before = library;
    if (!before.apps.containsKey(appId) || draft.rows.isEmpty) {
      throw const DraftError('请先选择发布目标');
    }
    final checks = <String, _Inspection>{};
    for (final hash
        in draft.rows.expand((t) => t.hashes).whereType<String>().toSet()) {
      final p = before.find(hash);
      if (p != null && p.appId == appId) checks[hash] = await _inspect(p);
    }
    if (_store.drafts.revision(appId) != draft.revision) {
      throw const DraftError('预检期间草稿已变化，请重新检查');
    }
    final metadata = accounts;
    final current = library;
    final results = [
      for (final row in draft.rows)
        _validate(draft, row, metadata, current, checks),
    ];
    for (final r in results.where((r) => r.eligible)) {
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
        checkSchedule(
          t.action,
          r.extras,
          DateTime.now().millisecondsSinceEpoch,
        );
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
    if (_store.drafts.revision(appId) != draft.revision) {
      throw const DraftError('预检期间草稿已变化');
    }
    final latest = accounts;
    for (final r in results.where((r) => r.eligible)) {
      final account = latest.find(r.target.accountId);
      if (account?.revision != r.target.accountRevision ||
          account?.online != true ||
          !latest.links.any((l) => l.id == r.target.linkId && l.matched)) {
        throw const DraftError('真实账号或绑定已变化');
      }
    }
    return Preflight._(appId, draft.revision, results);
  }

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

  Future<int> confirm(
    Preflight reviewed, {
    required bool acceptSignature,
    required bool acceptVersion,
    bool acceptDraft = false,
    bool acceptApkIcon = false,
  }) async {
    final fresh = await check(reviewed.appId);
    if (fresh.revision != reviewed.revision ||
        fresh._fingerprint != reviewed._fingerprint) {
      throw const DraftError('预检结果已变化，请重新预检并核对');
    }
    final included = fresh.included.toList();
    if (included.isEmpty ||
        fresh.resumesDraft && !acceptDraft ||
        fresh.usesApkIcon && !acceptApkIcon ||
        fresh.signatureRisk && !acceptSignature ||
        fresh.versionRisk && !acceptVersion ||
        included.length != fresh.results.length) {
      throw const DraftError('确认条件未满足，请核对风险与发布范围');
    }
    final draft = read(fresh.appId);
    final targets = included.map((r) => r.toJson()).toList();
    final payload = jsonEncode({
      'environment': 'live',
      'app': fresh.appId,
      'revision': fresh.revision,
      'acceptedVersionDifference': fresh.versionRisk,
      'acceptedSignatureRisk': fresh.signatureRisk,
      'acceptedDraft': fresh.resumesDraft,
      'acceptedApkIcon': fresh.usesApkIcon,
      'partial': false,
      'targets': targets,
    });
    draft.rows.clear();
    final batch = _store.transaction(() {
      final id = _store.drafts.record(draft, payload);
      _store.tasks.enqueue(fresh.appId, id, targets);
      _store.drafts.write(draft);
      return id;
    });
    _store.tasks.onQueued?.call();
    return batch;
  }
}
