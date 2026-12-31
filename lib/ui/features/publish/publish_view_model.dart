import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/packages.dart';
import '../../../data/models/publishing.dart';
import '../../../data/repositories/publishing/publish_repository.dart';
import '../../../app/local_repositories.dart';

final openDrafts = Provider((_) => <PublishViewModel>{});

PublishViewModel? saveOpenDrafts(Iterable<PublishViewModel> drafts) {
  PublishViewModel? blocked;
  for (final draft in drafts) {
    if (!draft.busy && draft.unsaved) draft.save();
    if (draft.busy || draft.unsaved) blocked ??= draft;
  }
  return blocked;
}

// Keep unsaved input available after a route change, including a failed write.
final publishProvider = Provider.family<PublishViewModel, int>((ref, id) {
  final local = ref.watch(localRepositories).requireValue;
  final model = PublishViewModel(
    local.publishing,
    id,
    () => local.packages.changed?.call(),
  );
  final drafts = ref.watch(openDrafts)..add(model);
  ref.onDispose(() {
    drafts.remove(model);
    model.dispose();
  });
  return model;
});

class PublishViewModel extends ChangeNotifier {
  PublishViewModel(this.repo, this.appId, this._changed)
    : draft = repo.read(appId);
  final PublishRepository repo;
  final int appId;
  final VoidCallback _changed;
  late Library library;
  late Accounts accounts;
  PublishDraft draft;
  Preflight? report;
  String? error, message;
  int? lastBatch;
  bool get unsaved => repo.isUnsaved(draft);
  bool busy = false, signature = false, versions = false, resumeDraft = false;
  bool apkIcon = false;
  bool _closed = false;
  int _visit = 0;
  Timer? _pending;

  ({PublishDraft draft, DraftTarget? existing}) previewRepair(
    Market market,
    String identifier,
  ) {
    if (unsaved || busy) throw const DraftError('草稿正在保存或预检，请先完成当前编辑');
    final saved = repo.read(appId);
    final existing = saved.rows
        .where((t) => t.market == market && t.identifier == identifier)
        .firstOrNull;
    return (draft: saved, existing: existing);
  }

  void restoreRejected(
    int id, {
    required int revision,
    required int reviewRevision,
    required bool replace,
  }) {
    if (busy || unsaved) throw const DraftError('请先完成当前草稿保存或预检');
    final restored = repo.repair(
      id,
      revision: revision,
      reviewRevision: reviewRevision,
      replace: replace,
    );
    _visit++;
    materials.clear();
    draft = restored;
    lastBatch = null;
    signature = false;
    versions = resumeDraft = apkIcon = false;
    message = '已将被驳回的版本放回草稿，请修复后重新预检。';
    error = null;
    report = null;
    refresh();
    _changed();
    notifyListeners();
  }

  final materials = <DraftTarget, Materials>{};
  bool hasHonorText(DraftTarget row) => const [
    'intro',
    'briefIntro',
  ].any((key) => row.extras[key]?.trim().isNotEmpty == true);

  Future<void> selectHonorLanguage(DraftTarget row, String code) async {
    if (busy || hasHonorText(row) || row.extras['languageId'] == code) return;
    edit(() {
      row.extras['languageId'] = code;
      materials.remove(row);
    });
    await loadMaterials(row);
  }

  Future<void> loadMaterials(DraftTarget row) => _run(() async {
    final fields = await repo.materials(appId, row);
    if (!_closed && draft.rows.contains(row)) materials[row] = fields;
  });

  Future<void> image(DraftTarget row, String field) async {
    final f = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'PNG 图片', extensions: ['png']),
      ],
    );
    if (f == null || _closed) return;
    await _run(() async {
      final mb = field == 'icon' ? 1 : 5;
      if (await f.length() > mb * 1048576) {
        throw DraftError('请选择 $mb MB 以内的 PNG');
      }
      final data = await f.readAsBytes();
      if (_closed || !draft.rows.contains(row)) return;
      row.extras[field] = base64Encode(data);
      _markEdited();
    });
  }

  void refresh() {
    library = repo.library;
    accounts = repo.accounts;
  }

  void leave() {
    _pending?.cancel();
    _visit++;
    report = null;
    if (unsaved) {
      scheduleMicrotask(() {
        if (!_closed) save();
      });
    }
  }

  void acknowledge({
    bool? signatureRisk,
    bool? versionRisk,
    bool? draftRisk,
    bool? iconRisk,
  }) {
    if (busy) return;
    apkIcon = iconRisk ?? apkIcon;
    resumeDraft = draftRisk ?? resumeDraft;
    signature = signatureRisk ?? signature;
    versions = versionRisk ?? versions;
    notifyListeners();
  }

  Future<void> prepare() async {
    refresh();
    if (library
        .forApp(appId)
        .any(
          (p) =>
              p.cached &&
              p.info.identity.platform == 'Android' &&
              p.info.apkKind == null,
        )) {
      await _run(() async {
        await repo.backfill(appId);
        refresh();
      });
    }
  }

  void edit(void Function() change, {bool typing = false}) {
    if (busy) return;
    change();
    _markEdited(typing: typing);
  }

  bool _notesOnly = false;
  void editNotes(String notes) {
    if (busy || notes == draft.notes) return;
    draft.notes = notes;
    _markEdited(typing: true, notesOnly: true);
  }

  void _markEdited({
    bool typing = false,
    bool notesOnly = false,
    String? feedback,
  }) {
    // Never skip an earlier target edit that is pending or failed to save.
    _notesOnly = notesOnly && (!unsaved || _notesOnly);
    signature = versions = resumeDraft = apkIcon = false;
    message = feedback;
    report = null;
    repo.markEdited(draft);
    _pending?.cancel();
    if (typing) {
      _pending = Timer(const Duration(milliseconds: 300), save);
      notifyListeners();
    } else {
      save();
    }
  }

  void save() {
    _pending?.cancel();
    if (!unsaved) return;
    try {
      repo.save(draft, notesOnly: _notesOnly);
      error = null;
      _changed();
    } catch (e) {
      error = e is DraftError ? e.message : '保存失败，输入已保留，请检查磁盘后重试';
    }
    notifyListeners();
  }

  DraftTarget? selectedTarget(Market market, Identity identity) => draft.rows
      .where((r) => r.market == market && r.identity == identity)
      .firstOrNull;

  void useVerified(
    List<AppLink> links, [
    Map<Channel, Lookup> results = const {},
  ]) {
    materials.clear();
    refresh();
    final rows = <DraftTarget>[];
    for (final link in links) {
      final a = accounts.find(link.accountId)!;
      final old = selectedTarget(a.market, link.target.identity);
      if (old != null &&
          old.linkId == link.id &&
          old.accountRevision == a.revision &&
          old.accountId == a.id &&
          old.remoteId == link.remote.remoteId) {
        rows.add(old);
      } else {
        final shared = old ?? _sharedPackage(link.target.identity, a.market);
        final unified = old ?? _unifiedAction;
        rows.add(
          DraftTarget(
            linkId: link.id,
            market: a.market,
            identifier: link.target.identity.identifier,
            accountId: a.id,
            accountRevision: a.revision,
            remoteId: link.remote.remoteId,
            first: shared?.first,
            second: shared?.second,
            dual: shared?.dual ?? false,
            packageOverride: old?.packageOverride ?? false,
            actionOverride: old?.actionOverride ?? false,
            action: unified?.action ?? PublishAction.upload,
            extras: {releaseTimeKey: ?old?.extras[releaseTimeKey]},
          ),
        );
      }
    }
    for (final row in rows) {
      final source = results[(market: row.market, identity: row.identity)];
      if (source != null &&
          source.account.id == row.accountId &&
          source.account.revision == row.accountRevision &&
          source.target.appId == appId &&
          source.candidates.single.remoteId == row.remoteId) {
        materials[row] = repo.resolveMaterials(
          appId,
          row,
          source.defaults,
          source.translations,
          source.language,
        );
      }
    }
    if (!listEquals(rows, draft.rows)) {
      edit(() {
        draft.rows
          ..clear()
          ..addAll(rows);
      });
    }
  }

  DraftTarget? _sharedPackage(Identity id, Market market) => draft.rows
      .where(
        (r) =>
            r.identity == id &&
            !r.packageOverride &&
            (!r.dual || market.liveDual),
      )
      .firstOrNull;

  DraftTarget? get _unifiedAction =>
      draft.rows.where((r) => !r.actionOverride).firstOrNull;

  void followPackage(DraftTarget row) => edit(() {
    final shared = _sharedPackage(row.identity, row.market);
    row
      ..packageOverride = false
      ..dual = shared?.dual ?? false
      ..first = shared?.first
      ..second = shared?.second;
  });

  void setPackageMode(DraftTarget row, bool dual) => edit(() {
    row.packageOverride = true;
    if (row.dual == dual) return;
    row.dual = dual;
    row.suggest(library, appId);
  });

  void selectPackage(DraftTarget row, int index, String hash) => edit(() {
    row.packageOverride = true;
    if (index == 0) {
      row.first = hash;
    } else {
      row.second = hash;
    }
  });

  void setTargetAction(DraftTarget row, PublishAction? action) => edit(() {
    row.action = action == null
        ? _unifiedAction?.action ?? PublishAction.upload
        : row.market.liveManual && action == PublishAction.review
        ? PublishAction.manual
        : action;
    row.actionOverride = action != null;
  });

  void toggleTargetNotes(DraftTarget row) => edit(() {
    row.notes = row.notes == null ? draft.notes : null;
  });

  void editTargetNotes(DraftTarget row, String text) {
    if (text != row.notes) edit(() => row.notes = text, typing: true);
  }

  void setMaterial(
    DraftTarget row,
    String field,
    String? value, {
    String? original,
    bool typing = false,
  }) => edit(() {
    final text = value?.trim();
    if (text == null || text.isEmpty || text == original?.trim()) {
      row.extras.remove(field);
    } else {
      row.extras[field] = text;
    }
  }, typing: typing);

  void setAction(PublishAction action) => edit(() {
    for (final row in draft.rows) {
      if (!row.actionOverride) row.action = action;
    }
  });

  void assign(List<String> hashes) {
    if (busy || hashes.isEmpty) return;
    refresh();
    final messages = <String>[];
    final matches = <Identity, List<LocalPackage>>{};
    for (final hash in hashes.toSet()) {
      final p = library.find(hash);
      if (p == null || !p.cached || p.info.signature.status.blocked) {
        messages.add('副本不可用或归属已变化，请重新导入或选包');
        continue;
      }
      if (p.appId != appId ||
          !draft.rows.any((r) => r.identity == p.info.identity)) {
        messages.add('${p.filename} 与所选渠道或已确认签名不匹配，请检查归属');
        continue;
      }
      (matches[p.info.identity] ??= []).add(p);
    }
    var changed = false;
    for (final entry in matches.entries) {
      final files = entry.value;
      final pair = files.length == 2;
      if (files.length > 1) {
        if (!pair ||
            !files.map((p) => p.info.apkKind).toSet().containsAll([
              ApkKind.arm32,
              ApkKind.arm64,
            ])) {
          messages.add('${entry.key.identifier} 有多个安装包，请从历史包中选择或展开渠道单独选包');
          continue;
        }
        if (files.first.info.apkKind == ApkKind.arm64) {
          files.add(files.removeAt(0));
        }
        final a = files.first.info, b = files.last.info;
        if (a.version != b.version ||
            a.signature.signer != null &&
                b.signature.signer != null &&
                a.signature.signer != b.signature.signer) {
          messages.add('双包架构、版本或签名不匹配，请重新选择');
          continue;
        }
      }
      final targets = draft.rows
          .where((row) => row.identity == entry.key)
          .toList();
      for (final row in targets) {
        final link = accounts.links
            .where((l) => l.id == row.linkId)
            .firstOrNull;
        final account = accounts.find(row.accountId);
        if (link == null ||
            link.target.appId != appId ||
            link.target.identity != entry.key ||
            !link.matched ||
            link.accountId != row.accountId ||
            link.remote.remoteId != row.remoteId ||
            account == null ||
            !account.usable ||
            !account.online ||
            account.market != row.market ||
            account.revision != row.accountRevision) {
          messages.add('${row.market.label} · 绑定已变化，请重新选择目标');
        } else if (targets.length > 1 && row.packageOverride) {
          messages.add('${row.market.label} · 保留独立安装包');
        } else if (row.dual &&
            !pair &&
            [ApkKind.arm32, ApkKind.arm64].contains(files.first.info.apkKind)) {
          messages.add('${row.market.label} · 已保留双包，请补选另一架构或选择通用包');
        } else if (pair && !row.market.liveDual) {
          messages.add('${row.market.label} · 不支持双包，已跳过此目标');
        } else {
          row
            ..dual = pair
            ..first = files.first.hash
            ..second = pair ? files.last.hash : null
            ..packageOverride = false;
          changed = true;
        }
      }
    }
    final feedback = messages.isEmpty ? null : messages.join('\n');
    if (changed) return _markEdited(feedback: feedback);
    message = feedback;
    notifyListeners();
  }

  void remove(DraftTarget row) => edit(() {
    draft.rows.remove(row);
    materials.remove(row);
  });
  void clear() => edit(() {
    draft.rows.clear();
    materials.clear();
    draft.notes = '';
  });

  void back() {
    if (busy) return;
    report = null;
    signature = versions = resumeDraft = apkIcon = false;
    error = null;
    refresh();
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy) return;
    busy = true;
    error = null;
    message = null;
    notifyListeners();
    try {
      await work();
    } catch (e) {
      report = null;
      error = e is DraftError ? e.message : '操作未完成，请检查本地库后重新预检';
    } finally {
      busy = false;
      if (!_closed) notifyListeners();
    }
  }

  Future<void> check() async {
    save();
    if (unsaved || busy) return;
    final visit = _visit;
    await _run(() async {
      signature = false;
      versions = resumeDraft = apkIcon = false;
      final checked = await repo.check(appId);
      if (visit == _visit) report = checked;
    });
  }

  bool get canConfirm {
    final r = report;
    return !busy &&
        r != null &&
        r.included.isNotEmpty &&
        r.included.length == r.results.length &&
        (!r.usesApkIcon || apkIcon) &&
        (!r.signatureRisk || signature) &&
        (!r.resumesDraft || resumeDraft) &&
        (!r.versionRisk || versions);
  }

  Future<void> confirm() async {
    final r = report;
    if (r == null || !canConfirm) return;
    lastBatch = null;
    await _run(() async {
      final id = await repo.confirm(
        r,
        acceptSignature: signature,
        acceptVersion: versions,
        acceptDraft: resumeDraft,
        acceptApkIcon: apkIcon,
      );
      report = null;
      materials.clear();
      draft = repo.read(appId);
      lastBatch = id;
      refresh();
      message =
          '真实发布 #$id · ${r.included.length} 个目标已加入队列，草稿剩余 ${draft.rows.length} 个。';
      _changed();
    });
  }

  @override
  void dispose() {
    _closed = true;
    repo.discardEdits(draft);
    _pending?.cancel();
    super.dispose();
  }
}
