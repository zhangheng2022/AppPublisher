import 'dart:typed_data';

class ImportFailure implements Exception {
  const ImportFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

enum Signature {
  verified('签名验证通过'),
  detected('检测到签名，尚未验证'),
  unsigned('未签名，禁止发布'),
  invalid('签名验证失败，禁止发布'),
  unknown('签名结构不明，禁止发布');

  const Signature(this.label);
  final String label;
  bool get blocked => this != verified && this != detected;
}

typedef Verification = ({Signature status, String? signer});
typedef Identity = ({String platform, String identifier});

bool validIdentifier(Identity id) =>
    id.identifier.length <= 255 &&
    switch (id.platform) {
      'Android' => RegExp(
        r'^[a-zA-Z]\w*(\.[a-zA-Z]\w*)+$',
      ).hasMatch(id.identifier),
      'iOS' => RegExp(
        r'^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*$',
      ).hasMatch(id.identifier),
      _ => false,
    };

List<int>? iosVersion(String version) =>
    RegExp(r'^\d{1,9}(\.\d{1,9}){0,2}$').hasMatch(version)
    ? version.split('.').map(int.parse).toList()
    : null;

int compareParts(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    final cmp = (a.elementAtOrNull(i) ?? 0).compareTo(
      b.elementAtOrNull(i) ?? 0,
    );
    if (cmp != 0) return cmp;
  }
  return 0;
}

enum ApkKind {
  arm32('32 位', 'armeabi-v7a'),
  arm64('64 位', 'arm64-v8a'),
  only64('仅 64 位架构'),
  universal('32/64 位通用', 'armeabi-v7a、arm64-v8a'),
  portable('未发现原生库'),
  other('其他或未知架构');

  const ApkKind(this.label, [this.armAbis]);
  final String label;
  final String? armAbis;
}

class PackageInfo {
  const PackageInfo({
    required this.identity,
    required this.version,
    required this.build,
    required this.signature,
    this.label,
    this.icon,
    this.apkKind,
  });
  final Identity identity;
  final String version, build;
  final String? label;
  final Verification signature;
  final Uint8List? icon;
  final ApkKind? apkKind;
}

class LocalPackage {
  const LocalPackage({
    required this.hash,
    required this.filename,
    required this.size,
    required this.info,
    required this.appId,
    required this.cached,
    required this.used,
    this.conflict,
  });
  final String hash, filename;
  final int size;
  final PackageInfo info;
  final int? appId;
  final String? conflict;
  final bool cached;
  final DateTime used;
}

enum CleanupMode {
  manual('手动清理'),
  versions('保留版本数'),
  days('按天清理');

  const CleanupMode(this.label);
  final String label;
}

typedef Policy = ({CleanupMode mode, int limit});

class Library {
  const Library(
    this.apps,
    this.packages,
    this.policy, [
    this.owners = const {},
  ]);
  final Map<Identity, int> owners;
  Iterable<Identity> identities(int appId) =>
      owners.keys.where((id) => owners[id] == appId);
  final Map<int, String> apps;
  final List<LocalPackage> packages;
  final Policy policy;

  Iterable<int> similarApps(String name, Iterable<Identity> ids) {
    final identifiers = ids.map((id) => id.identifier.toLowerCase()).toSet();
    return apps.keys.where(
      (app) =>
          apps[app]!.trim().toLowerCase() == name.trim().toLowerCase() ||
          identities(app)
              .any((id) => identifiers.contains(id.identifier.toLowerCase())),
    );
  }

  Iterable<LocalPackage> forApp(int id) =>
      packages.where((item) => item.appId == id);
  LocalPackage? find(String hash) =>
      packages.where((item) => item.hash == hash).firstOrNull;
}
