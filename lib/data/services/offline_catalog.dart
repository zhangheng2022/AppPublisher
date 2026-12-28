import '../accounts.dart';

// This service only receives synthetic account metadata and package IDs.
Future<Lookup> offlineLookup(
  Account account,
  AppTarget target,
  Scenario scenario,
) async {
  if (!account.demo ||
      !account.usable ||
      target.identity.platform != account.market.platform) {
    throw const AccountError('请选择对应平台的可用模拟账号');
  }
  final identifier = target.identity.identifier;
  StoreApp candidate(int index) => (
    identifier: scenario == Scenario.conflict
        ? '$identifier.other'
        : identifier,
    remoteId: 'demo-${account.market.name}-${account.id}-$identifier-$index',
    name: '${account.market.label} 模拟应用 $index',
  );
  final matches = switch (scenario) {
    Scenario.unique || Scenario.conflict => [candidate(1)],
    Scenario.multiple => [candidate(1), candidate(2)],
    _ => <StoreApp>[],
  };
  return Lookup(account, target, scenario, matches);
}
