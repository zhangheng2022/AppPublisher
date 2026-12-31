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

  void _markEdited({bool typing = false, bool notesOnly = false}) {
    // Never skip an earlier target edit that is pending or failed to save.
    _notesOnly = notesOnly && (!unsaved || _notesOnly);
    signature = versions = resumeDraft = apkIcon = false;
    message = null;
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
        final shared =
            old ??
            draft.rows
                .where(
                  (r) =>
                      r.identity == link.target.identity &&
                      !r.packageOverride &&
                      (!r.dual || a.market.liveDual),
                )
                .firstOrNull;
        final unified =
            old ?? draft.rows.where((r) => !r.actionOverride).firstOrNull;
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

  void select(AppLink link, Account account) {
    if (selectedTarget(account.market, link.target.identity) != null) return;
    edit(() => draft.rows.add(DraftTarget.select(link, account, library)));
  }

  List<String> applyGroup({
    required Identity identity,
    required Set<int> selected,
    required List<String> hashes,
    required PublishAction? action,
    Set<int> followPackage = const {},
    Set<int> followAction = const {},
  }) {
    if (busy || selected.isEmpty) return [];
    refresh();
    final messages = <String>[];
    final files = hashes.map(library.find).nonNulls.toList();
    final pair = hashes.length == 2;
    if (files.length != hashes.length ||
        hashes.length > 2 ||
        files.any(
          (p) =>
              p.appId != appId ||
              !p.cached ||
              p.info.identity != identity ||
              p.info.signature.status.blocked,
        )) {
      return ['副本不可用或归属已变化，请重新导入或选包'];
    }
    if (pair) {
      final a = files.first.info, b = files.last.info;
      if (a.apkKind != ApkKind.arm32 ||
          b.apkKind != ApkKind.arm64 ||
          a.version != b.version ||
          a.signature.signer != null &&
              b.signature.signer != null &&
              a.signature.signer != b.signature.signer) {
        return ['双包架构、版本或签名不匹配，请重新选择'];
      }
    }
    var changed = false;
    for (final id in selected) {
      final link = accounts.links.where((l) => l.id == id).firstOrNull;
      final account = link == null ? null : accounts.find(link.accountId);
      if (link == null ||
          link.target.appId != appId ||
          link.target.identity != identity ||
          account == null ||
          !account.usable ||
          !link.matched ||
          !account.online) {
        messages.add('目标 #$id 已跳过，请重新核对账号与绑定');
        continue;
      }
      final market = account.market;
      final old = selectedTarget(market, identity);
      if (old != null &&
          (old.linkId != id ||
              old.accountId != account.id ||
              old.accountRevision != account.revision ||
              old.remoteId != link.remote.remoteId)) {
        messages.add('${market.label} · 绑定已变化，请重新选择目标');
        continue;
      }
      final row = old ?? DraftTarget.select(link, account, library);
      final info = <String>[];
      final setPackage =
          hashes.isNotEmpty &&
          (!row.packageOverride || followPackage.contains(id));
      final setAction =
          action != null && (!row.actionOverride || followAction.contains(id));
      if (setPackage &&
          row.dual &&
          !pair &&
          (files.single.info.apkKind == ApkKind.arm32 ||
              files.single.info.apkKind == ApkKind.arm64)) {
        messages.add('${market.label} · 已保留双包，请补选另一架构或选择通用包');
        continue;
      }
      if (setPackage && pair && !market.liveDual) {
        messages.add('${market.label} · 不支持双包，已跳过此目标');
        continue;
      }
      if (setAction &&
          (action == PublishAction.review ||
              action == PublishAction.manual && !market.liveManual)) {
        messages.add('${market.label} · 不支持该上架方式，已跳过此目标');
        continue;
      }
      if (old == null) {
        draft.rows.add(row);
        info.add('已加入');
        changed = true;
      }
      if (setPackage) {
        row
          ..dual = pair
          ..first = hashes.first
          ..second = pair ? hashes.last : null
          ..packageOverride = false;
        info.add('已换包');
        changed = true;
      } else if (hashes.isNotEmpty) {
        info.add('保留独立安装包');
      }
      if (setAction) {
        row
          ..action = action
          ..actionOverride = false;
        info.add('已更新发布方式');
        changed = true;
      } else if (action != null) {
        info.add('保留单独设置的发布方式');
      }
      info.add(
        row.action == PublishAction.upload && market == Market.xiaomi
            ? '小米不支持仅上传，请改选提审或移出本次发布'
            : row.action.label,
      );
      messages.add('${market.label} · ${info.join(" · ")}');
    }
    if (changed) _markEdited();
    return messages;
  }

  void remove(DraftTarget row) => edit(() => draft.rows.remove(row));
  void clear() => edit(() {
    draft.rows.clear();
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
