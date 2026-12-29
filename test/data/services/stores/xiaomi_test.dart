import 'dart:convert';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/live_fixture.dart';

void main() {
  test('小米查询区分包名归属、签名、未知错误和无效响应，不回显接口原文', () async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    final account = await f.account(Market.xiaomi);
    for (final (result, reason) in [
      (-7, '其他开发者'),
      ('-20002', '公钥文件'),
      (-98765, '错误码 -98765'),
      (key, '未返回有效结果'),
      (0, '未查到该包名'),
    ]) {
      f.intercept = (_) async => reply({'result': result, 'message': key});
      await expectLater(
        f.live.lookup(account, pkg),
        throwsA(
          isA<StoreFailure>().having(
            (e) => e.message,
            '提示',
            allOf(contains(reason), isNot(contains(key))),
          ),
        ),
      );
    }
  });

  test('小米支持 PEM、DER 和 Base64 公钥及证书', () {
    const read = XiaomiStore.readPublicKey;
    for (final (type, data) in [
      ('PUBLIC KEY', rsaPublicKey),
      ('CERTIFICATE', rsaCertificate),
    ]) {
      final pem = '-----BEGIN $type-----\n$data\n-----END $type-----';
      expect(read(utf8.encode(' $pem\n')), pem);
      final stored = type == 'CERTIFICATE' ? pem : data;
      expect(read(base64Decode(data)), stored);
      expect(read(utf8.encode(data)), stored);
    }
  });
}
