import '../../models/packages.dart';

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

List<LocalPackage> cleanupCandidates(
  Library library,
  Policy policy,
  DateTime now, {
  Set<String> protected = const {},
}) {
  if (policy.mode == CleanupMode.manual) return [];
  if (policy.limit < 1 || policy.limit > 36500) {
    throw ArgumentError.value(policy.limit);
  }
  final eligible = library.packages.where(
    (item) =>
        item.cached &&
        item.appId != null &&
        !item.info.signature.status.blocked,
  );
  if (policy.mode == CleanupMode.days) {
    final cutoff = now.subtract(Duration(days: policy.limit));
    return eligible
        .where(
          (item) =>
              item.used.isBefore(cutoff) && !protected.contains(item.hash),
        )
        .toList();
  }

  final groups = <Identity, Map<String, List<LocalPackage>>>{};
  for (final item in eligible) {
    final versions = groups.putIfAbsent(item.info.identity, () => {});
    (versions[item.info.version] ??= []).add(item);
  }
  final candidates = <LocalPackage>[];
  for (final group in groups.entries) {
    final versions = group.value;
    final ranks = <String, List<int>>{};
    for (final entry in versions.entries) {
      if (group.key.platform == 'Android') {
        final codes = entry.value.map(
          (item) => int.tryParse(item.info.build) ?? 0,
        );
        if (codes.every((n) => n > 0)) {
          ranks[entry.key] = [codes.reduce((a, b) => a > b ? a : b)];
        }
      } else if (iosVersion(entry.key) case final parts?) {
        ranks[entry.key] = parts;
      }
    }
    int order(String a, String b) => compareParts(ranks[b]!, ranks[a]!);

    final sorted = ranks.keys.toList()..sort(order);
    if (sorted.length <= policy.limit) continue;
    for (final version in sorted.skip(policy.limit)) {
      // Keep ties at the boundary and all variants of a protected version.
      if (order(version, sorted[policy.limit - 1]) == 0) continue;
      final items = versions[version]!;
      if (!items.any((item) => protected.contains(item.hash))) {
        candidates.addAll(items);
      }
    }
  }
  return candidates;
}
