import 'accounts.dart';
import 'packages.dart';

const xiaomiDevices = {'0': '手机', '1': '平板', '2': '手机和平板'};

const localizedNotes = 'localizedNotes';
const _otherLanguages = {localizedNotes: '其他语言更新说明（每行一种，例如 en-US=Bug fixes）'};
const screenshots = {
  'screenshot_1': '截图 1',
  'screenshot_2': '截图 2',
  'screenshot_3': '截图 3',
  'screenshot_4': '截图 4',
  'screenshot_5': '截图 5',
};

bool isListingImage(String key) =>
    key == 'icon' || screenshots.containsKey(key);

const unsafeTestNoteMessage = '测试说明中可能含有凭证，请移除密码、密钥或临时链接后再保存';
final _sensitiveNote = RegExp(
  r'(?:密码|口令|密钥|验证码|password|passwd|secret|token|api[_-]?key)\s*[:：=]\s*\S|bearer\s+\S|https?://\S+\?\S|-----BEGIN .*PRIVATE KEY',
  caseSensitive: false,
);
bool reusableTestNote(MapEntry<String, String> field) =>
    field.key != 'test_desc' || field.value == '无需测试账号';

bool unsafeTestNote(String? text) =>
    text != null && _sensitiveNote.hasMatch(text);

const requiredOppo = {
  'business_username': '商务联系人',
  'business_email': '商务邮箱',
  'business_mobile': '商务电话',
  'age_level': '年龄等级',
  'adaptive_equipment': '适配设备',
};
const optionalOppo = {
  'electronic_cert_url': '电子版权证书地址',
  'customer_contact': '客服联系方式',
  'adaptive_type': '适配类型',
};

final _emoji = RegExp(
  // Flutter 3.50's analyzer rejects emoji properties supported by the VM.
  // ignore: valid_regexps
  r'[\p{Extended_Pictographic}\p{Regional_Indicator}\u20E3\p{Emoji_Modifier}]',
  unicode: true,
);
bool containsEmoji(String text) => _emoji.hasMatch(text);

extension PackageCapabilities on Market {
  bool requiresField(String key) => switch (this) {
    Market.oppo => !optionalOppo.containsKey(key),
    Market.xiaomi => key == 'icon',
    Market.vivo => key == 'compatibleDevice',
    Market.honor => key == 'intro',
    _ => false,
  };
  bool get liveManual => this == Market.apple;
  Map<String, String> get fieldsForUpdate => switch (this) {
    Market.oppo => const {
      'app_name': '应用名称',
      'second_category_id': '二级分类 ID',
      'third_category_id': '三级分类 ID',
      'summary': '一句话简介',
      'detail_desc': '软件介绍',
      'privacy_source_url': '隐私政策网址',
      'icon_url': '平台图标地址',
      'pic_url': '平台截图地址（逗号分隔）',
      'test_desc': '测试说明（勿填密码）',
      'copyright_url': '平台版权证明地址',
      ...requiredOppo,
      ...optionalOppo,
    },
    Market.apple => const {'description': '主语言应用介绍', ..._otherLanguages},
    Market.huawei => const {
      'briefInfo': '主语言一句话简介',
      'appDesc': '主语言应用介绍',
      ..._otherLanguages,
    },
    Market.tencent => const {'one_word_summary': '一句话简介', 'introduce': '应用简介'},
    Market.honor => const {'intro': '应用简介', 'briefIntro': '一句话简介'},
    Market.vivo => const {
      'compatibleDevice': '兼容设备（1 手机、2 手机和平板、3 平板）',
      'simpleDesc': '一句话简介',
      'detailDesc': '应用介绍',
    },
    Market.xiaomi => const {
      'privacyUrl': '隐私政策网址（选填）',
      'icon': '应用图标 PNG',
      'brief': '一句话简介',
      'desc': '应用介绍',
      ...screenshots,
    },
  };
  bool supportsAction(PublishAction action) =>
      action == PublishAction.upload ||
      action == PublishAction.automatic ||
      action == PublishAction.scheduled ||
      liveManual && action == PublishAction.manual;

  String? liveProblem(PublishAction action, String notes) {
    if (action == PublishAction.upload) return null;
    if (!supportsAction(action)) {
      return '请明确选择可用的上线方式';
    }
    final min = this == Market.oppo || this == Market.vivo ? 5 : 1;
    final max = noteLimit;
    if (notes.trim().runes.length < min || notes.runes.length > max) {
      return '请填写 $min 至 $max 字的更新说明';
    }
    if (this == Market.tencent && containsEmoji(notes)) {
      return '应用宝更新说明请移除表情符号';
    }
    return null;
  }

  bool get liveDual =>
      {Market.oppo, Market.vivo, Market.tencent, Market.xiaomi}.contains(this);
  int get noteLimit => switch (this) {
    Market.apple => 4000,
    Market.huawei => 1000,
    Market.vivo => 200,
    _ => 500,
  };
}

const releaseTimeKey = 'beijingTime';
const scheduleVerifiedKey = 'verifiedSchedule';

DateTime? releaseInstant(String? text) {
  if (text == null ||
      !RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$').hasMatch(text)) {
    return null;
  }
  final utc = DateTime.tryParse('$text:00+08:00');
  if (utc == null) return null;
  final local = utc.add(const Duration(hours: 8)).toIso8601String();
  return local.startsWith(text.replaceFirst(' ', 'T')) ? utc : null;
}

enum PublishAction {
  upload('仅上传'),
  review('上传并提审 · 待选上线方式'),
  manual('上传并提审 · 手动上架'),
  automatic('上传并提审 · 审核通过后自动上架'),
  scheduled('上传并提审 · 商店预约上架');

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
    this._action = PublishAction.upload,
    Map<String, String>? extras,
  }) : extras = extras ?? {};
  final Map<String, String> extras;

  final int? origin;
  final int linkId, accountId, accountRevision;
  final Market market;
  final String identifier, remoteId;
  bool dual, packageOverride, actionOverride;
  String? first, second, notes;
  PublishAction _action;
  PublishAction get action => _action;
  set action(PublishAction next) {
    if (next != PublishAction.scheduled) {
      extras.remove(releaseTimeKey);
      extras.remove(scheduleVerifiedKey);
    }
    _action = next;
  }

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
        account.market.liveDual &&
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
    this.revision = 0,
    this.notes = '',
    List<DraftTarget>? rows,
  }) : rows = rows ?? [];
  final int appId;
  int revision;
  String notes;
  final List<DraftTarget> rows;
}

class DraftError implements Exception {
  const DraftError(this.message);
  final String message;
}
