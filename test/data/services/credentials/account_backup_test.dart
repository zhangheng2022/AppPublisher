import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/services/credentials/account_backup.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/account_fixtures.dart';

void main() {
  final rejected = throwsA(isA<AccountError>());
  test('拒绝旧模拟标记、平台不符和错配的应用宝授权', () {
    final source = BackupAccount(
      Market.tencent,
      '测试',
      false,
      true,
      credentials(Market.tencent),
      [],
    );
    final data = source.toJson();
    expect(() => BackupAccount.fromJson({...data, 'demo': true}), rejected);
    for (final platform in ['iOS', 'Android']) {
      expect(
        () => BackupAccount.fromJson({
          ...data,
          'bindings': [
            {
              'platform': platform,
              'identifier': 'test.app',
              'name': '测试',
              'remoteId': 'other',
            },
          ],
        }),
        rejected,
      );
    }
  });

  test('读取独立生成的 v1 合成备份', () async {
    // Node crypto.argon2Sync + aes-256-gcm, salt and nonce bytes 0..27.
    final data = base64Decode(
      'QVBCSwEAAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobG/dlRntrDtB+Q24lKc6g+MB/kxdmK+jSHbhF8MjpXulU037NUb7VpsqJMMrl0l7OZb7AHl2OhAU0seNn5QBzfWcaos8CsRr1ufleMS/HcPncQhAMWVj6fUGmwwkkgEy0yH+HnZ1Ct+hpMI+4ADcpV9onR7M/L6O+BChgQyzvl3hDjlig6mmClN3MQewe3sQct6iyVpDhx2f/+0BLbYkj',
    );
    final rows = await AccountBackup.decode(data, 'synthetic');
    expect(rows.single.fields, credentials(Market.vivo, secret: 'synthetic'));
    await expectLater(AccountBackup.decode(data, 'wrong'), rejected);
    data[40] ^= 1;
    await expectLater(AccountBackup.decode(data, 'synthetic'), rejected);
    data[4] = 2;
    await expectLater(AccountBackup.decode(data, 'synthetic'), rejected);
    await expectLater(AccountBackup.decode(Uint8List(20), 'x'), rejected);
  });
  test('七渠道、多字节密码、不覆盖文件与大小限制', () async {
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    final path = '${root.path}/test.apbackup';
    final rows = [
      for (final m in Market.values)
        BackupAccount(m, '测试', false, true, credentials(m), []),
      BackupAccount(
        Market.apple,
        '个人',
        true,
        false,
        credentials(Market.apple, personal: true),
        [],
      ),
    ];
    const password = ' 合成测试🔑 ';
    final a = await AccountBackup.encode(rows, password);
    expect(a, isNot(await AccountBackup.encode(rows, password)));
    expect(latin1.decode(a), isNot(contains('synthetic-test-secret')));
    await AccountBackup.write(path, a);
    await expectLater(AccountBackup.write(path, Uint8List(0)), rejected);
    expect(
      jsonEncode(await AccountBackup.read(path, password)),
      jsonEncode(rows),
    );
    File(path).openSync(mode: FileMode.write)
      ..truncateSync(AccountBackup.limit + 1)
      ..closeSync();
    await expectLater(AccountBackup.read(path, password), rejected);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
