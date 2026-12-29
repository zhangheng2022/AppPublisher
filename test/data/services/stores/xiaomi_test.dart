import 'dart:convert';

import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/live_fixture.dart' show rsaCertificate, rsaPublicKey;

void main() {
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
