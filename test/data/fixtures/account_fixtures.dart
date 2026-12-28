import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/services/credentials/credential_vault.dart';
import 'package:app_publisher/data/services/database/package_store.dart';

class MemoryVault implements CredentialVault {
  final values = <String, String>{};
  bool failWrite = false, failDelete = false, failRead = false;
  @override
  Future<void> write(String key, String value) async {
    if (failWrite) throw StateError('write');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (failDelete) throw StateError('delete');
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async {
    if (failRead) throw StateError('read');
    return values[key];
  }
}

AppTarget addApp(
  PackageStore store,
  int n, {
  String platform = 'Android',
  int? appId,
}) {
  final hash = n.toRadixString(16).padLeft(64, '0');
  final id = (platform: platform, identifier: 'cn.example.pine$n');
  store.staging.writeAsBytesSync([1, 2, 3]);
  store.register(
    hash,
    'pine$n.apk',
    3,
    PackageInfo(
      identity: id,
      version: '2.1',
      build: '21',
      signature: (status: Signature.detected, signer: null),
    ),
    null,
    null,
    false,
  );
  store.confirm(store.snapshot().find(hash)!, appId: appId, name: '松林笔记$n');
  return (appId: store.owner(id)!, identity: id);
}

Map<String, String> credentials(
  Market market, {
  String secret = 'synthetic-test-secret',
  bool personal = false,
}) => {
  for (final key in market.inputs(personal))
    key: switch (key) {
      '私钥 .p8' =>
        '-----BEGIN PRIVATE KEY-----\nU1lOVEhFVElD\n-----END PRIVATE KEY-----',
      '开发者邮箱' => 'fake@example.invalid',
      '应用 app_id' => '123456',
      _ => key == market.fields.last ? secret : 'sample',
    },
};
