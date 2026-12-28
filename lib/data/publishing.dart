import 'accounts.dart';
import 'packages.dart';

// Synthetic capabilities for rehearsal only. Never use as live store policy.
extension Simulation on Market {
  String? reviewProblem(PublishAction action, String notes) {
    if (action == PublishAction.upload) return null;
    if (action == PublishAction.review ||
        action == PublishAction.manual && !manual) {
      return '请选择支持的上线方式';
    }
    final min = this == Market.vivo ? 5 : 1;
    if (notes.trim().runes.length < min || notes.runes.length > noteLimit) {
      return '模拟提审的更新说明需 $min 至 $noteLimit 个字符';
    }
    return null;
  }

  bool get dual => this == Market.xiaomi || this == Market.oppo;
  bool get manual =>
      this == Market.apple || this == Market.honor || this == Market.huawei;
  int get noteLimit => switch (this) {
    Market.apple => 4000,
    Market.vivo => 200,
    _ => 500,
  };
}

enum PublishAction {
  upload('仅上传'),
  review('上传并提审 · 待选上线方式'),
  manual('上传并提审 · 手动上架'),
  automatic('上传并提审 · 审核通过后自动上架');

  const PublishAction(this.label);
  final String label;
}

class DraftTarget {
  DraftTarget({
    required this.linkId,
    required this.market,
    required this.identifier,
    required this.accountId,
    required this.accountRevision,
    required this.remoteId,
    this.origin,
    this.packageOverride = false,
    this.actionOverride = false,
    this.dual = false,
    this.first,
    this.second,
    this.notes,
    this.action = PublishAction.upload,
    Map<String, String>? extras,
  }) : extras = extras ?? {};
  final Map<String, String> extras;

  final int? origin;
  final int linkId, accountId, accountRevision;
  final Market market;
  final String identifier, remoteId;
  bool dual, packageOverride, actionOverride;
  String? first, second, notes;
  PublishAction action;

  Identity get identity => (platform: market.platform, identifier: identifier);
  String get label => '${market.label} · $identifier';
  List<String?> get hashes => [first, if (dual) second];

  factory DraftTarget.select(AppLink link, Account account, Library library) {
    final row = DraftTarget(
      linkId: link.id,
      market: account.market,
      identifier: link.target.identity.identifier,
      accountId: account.id,
      accountRevision: account.revision,
      remoteId: link.remote.remoteId,
    );
    final options = row.candidates(library, link.target.appId);
    row.dual =
        account.market.dual &&
        options.length == 2 &&
        options.any((p) => p.info.apkKind == ApkKind.arm32) &&
        options.any((p) => p.info.apkKind == ApkKind.arm64) &&
        options.first.info.version == options.last.info.version;
    row.suggest(library, link.target.appId);
    return row;
  }

  List<LocalPackage> candidates(Library library, int appId) => library
      .forApp(appId)
      .where(
        (p) =>
            p.cached &&
            p.info.identity == identity &&
            !p.info.signature.status.blocked,
      )
      .toList();

  void suggest(Library library, int appId) {
    final options = candidates(library, appId);
    String? only(ApkKind kind) {
      final matches = options.where((p) => p.info.apkKind == kind);
      return matches.length == 1 ? matches.single.hash : null;
    }

    first = dual
        ? only(ApkKind.arm32)
        : options.length == 1
        ? options.single.hash
        : null;
    second = dual ? only(ApkKind.arm64) : null;
  }
}

class PublishDraft {
  PublishDraft(
    this.appId, {
    this.live = false,
    this.revision = 0,
    this.notes = '',
    List<DraftTarget>? rows,
  }) : rows = rows ?? [];
  final bool live;
  final int appId;
  int revision;
  String notes;
  final List<DraftTarget> rows;
}

class DraftError implements Exception {
  const DraftError(this.message);
  final String message;
}
