import 'dart:io';

import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/packages/signature_check.dart';

import 'package:app_publisher/data/services/credentials/credential_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../test/data/fixtures/package_fixtures.dart';
import '../../test/data/fixtures/publish_fixture.dart';

void main() {
  test('隔离启动数据及跨进程 DPAPI 读写', () async {
    final root = Directory(Platform.environment['M9_TEST_DIR']!);
    expect(p.isWithin(Directory('build').absolute.path, root.path), isTrue);
    expect(p.basename(root.path), startsWith('m9-smoke-'));
    final vault = DeviceVault(root);
    final key = 'ap_${'a' * 32}';
    const marker = 'synthetic-only-m9';
    if (Platform.environment['M9_READ_BACK'] == '1') {
      expect(await vault.read(key), marker);
      await vault.delete(key);
      expect(await vault.read(key), isNull);
      return;
    }
    final signed = File(p.join(root.path, 'signed.apk'));
    if (signed.existsSync()) {
      final verified = await readPackage(signed.path, '.apk');
      expect(verified.signature.status, Signature.verified);
      expect(verified.signature.signer, hasLength(64));
      final bundle = p.absolute(
        'build/windows/x64/runner/Release/apk-verifier',
      );
      final bundled = await verifyBundledApk(
        bundle,
        signed.path,
        Signature.detected,
      );
      expect(bundled, verified.signature);
      for (final name in ['invalid', 'unsigned']) {
        final status = name == 'unsigned'
            ? Signature.unsigned
            : Signature.detected;
        final result = await verifyBundledApk(
          bundle,
          p.join(root.path, '$name.apk'),
          status,
        );
        expect(
          result.status,
          name == 'unsigned' ? Signature.unsigned : Signature.invalid,
        );
        expect(result.signer, isNull);
      }
      final noTool = await inspectPackage(signed.path, '.apk', useTools: false);
      expect(noTool.signature.status, Signature.detected);
      final invalid = await readPackage(
        p.join(root.path, 'invalid.apk'),
        '.apk',
      );
      expect(invalid.signature.status, Signature.invalid);
    }
    await vault.write(key, marker);
    final f = PublishFixture()..open();
    addTearDown(() => f.root.deleteSync(recursive: true));
    try {
      final file = await f.add('回归样本.apk', apk());
      f.store.tasks.db.execute('''
        INSERT INTO accounts(market,alias,demo,personal) VALUES('honor','test',1,0);
        INSERT INTO bindings(account,market,demo,app,platform,identifier,remote,title,matched)
          SELECT 1,'honor',1,app,platform,identifier,'1','test',1 FROM identities;
        INSERT INTO drafts VALUES(1,1,'test',0);
        INSERT INTO draft_targets VALUES(1,1,'honor','cn.example.pine',1,1,'1',0,'${file.hash}',NULL,'upload',NULL,0,'{}',NULL,0,0);
        INSERT INTO mock_confirmations VALUES(1,1,1,0,'{"environment":"simulation","targets":[]}',0);
        INSERT INTO release_batches(id,paused) VALUES(1,0);
        INSERT INTO release_jobs(id,batch,slot,market,identifier,remote,phase,action,notes)
          VALUES(1,1,0,'honor','cn.example.pine','1','queued','upload','');
        INSERT INTO release_files(job,position,hash,size) VALUES(1,0,'${file.hash}',1);
        CREATE TABLE simulated_calls(job INTEGER);
        INSERT INTO simulated_calls VALUES(1);
        PRAGMA user_version=8;
      ''');
    } finally {
      await f.local.close();
    }
    final seed = Directory(p.join(root.path, 'seed'))..createSync();
    for (final file in f.root.listSync().whereType<File>()) {
      if ({'.sqlite', '.bin'}.contains(p.extension(file.path))) {
        file.copySync(p.join(seed.path, p.basename(file.path)));
      }
    }
    final sample = zip(p.join(root.path, '原生测试.ipa'), ipa());
    expect(
      (await readPackage(sample.path, '.ipa')).signature.status,
      Signature.detected,
    );
  }, skip: !Platform.isWindows);
}
