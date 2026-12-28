import 'dart:io';

import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/packages.dart';
import 'package:app_publisher/data/services/package_reader.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/services/credential_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../test/data/fixtures.dart';
import '../../test/data/publish_fixture.dart';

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
      final draft = f.repo.read(1)..notes = '修复离线同步问题';
      draft.rows.addAll([
        await f.bind(Market.huawei, file),
        (await f.bind(Market.tencent, file))..action = PublishAction.automatic,
      ]);
      f.repo.save(draft);
      await f.repo.confirm(
        await f.repo.check(1),
        acceptSignature: true,
        acceptPartial: true,
        acceptVersion: true,
      );
      f.packages.queue.pause(1, true, target: 1);
      final pending = f.repo.read(1)..notes = '保留通用说明';
      final target = await f.bind(Market.honor, file);
      pending.rows.add(
        target
          ..action = PublishAction.manual
          ..actionOverride = true
          ..notes = '仅荣耀',
      );
      f.repo.save(pending);
    } finally {
      f.packages.close();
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
