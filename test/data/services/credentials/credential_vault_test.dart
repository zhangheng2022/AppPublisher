import 'dart:io';
import 'dart:convert';

import 'package:app_publisher/data/services/credentials/credential_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows 系统凭证分开存放，重启读回、损坏隔离和删除', () async {
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    final vault = DeviceVault(root);
    final a = 'ap_${'a' * 32}', b = 'ap_${'b' * 32}';
    final synthetic = '合成密钥-${'Z' * 8192}';
    await vault.write(a, synthetic);
    await vault.write(b, 'other');
    await expectLater(
      vault.write(a, 'replacement'),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(vault.read('../outside'), throwsStateError);
    final reopened = DeviceVault(root);
    expect(await reopened.read(a), synthetic);
    final file = File('${root.path}/credentials/$a.dat');
    expect(latin1.decode(file.readAsBytesSync()), isNot(contains('Z' * 32)));
    file.writeAsBytesSync([1, 2, 3]);
    await expectLater(vault.read(a), throwsA(anything));
    expect(file.existsSync(), isTrue);
    expect(await vault.read(b), 'other');
    await vault.delete(a);
    await vault.delete(a);
    expect(await vault.read(a), isNull);
    await vault.delete(b);
  }, skip: !Platform.isWindows);
}
