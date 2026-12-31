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

part 'preflight.dart';

typedef Materials = ({Fields store, Fields history, Fields translations});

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
      await _checkStore(appId, r);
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
