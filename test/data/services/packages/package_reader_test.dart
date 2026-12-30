import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:archive/archive.dart';
import 'package:app_publisher/data/services/packages/signature_check.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/package_fixtures.dart';

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync());
  tearDown(() => temp.deleteSync(recursive: true));
  Future<PackageInfo> parse(Map<String, List<int>> data, String ext) =>
      inspectPackage(
        zip('${temp.path}/test$ext', data).path,
        ext,
        useTools: false,
      );

  for (final binary in [false, true]) {
    test('IPA 仅取主包并保留点分构建号 binary=$binary', () async {
      final info = await parse(ipa(binary: binary), '.ipa');
      expect(info.label, '松林笔记');
      expect(info.identity, (platform: 'iOS', identifier: 'cn.example.pine'));
      expect(info.version, '2.5');
      expect(info.build, '42.1');
      expect(info.signature.status, Signature.detected);
    });
    test('APK 二进制清单 resources=$binary', () async {
      final info = await parse(apk(resources: binary), '.apk');
      expect(info.label, '松林笔记');
      expect(info.identity, (
        platform: 'Android',
        identifier: 'cn.example.pine',
      ));
      expect(info.version, '2.5');
      expect(info.build, '25');
      expect(info.signature.status, Signature.detected);
    });
  }
  test('内置 APK 验签工具缺失时中止，不能退回仅检测签名', () async {
    await expectLater(
      verifyBundledApk(temp.path, '${temp.path}/test.apk', Signature.detected),
      throwsA(
        isA<ProcessException>().having(
          (e) => e.message,
          'message',
          contains('内置 APK 验签工具运行失败'),
        ),
      ),
    );
  });
  test('缺少签名与结构异常分别阻断', () async {
    final a = apk()..removeWhere((key, _) => key.startsWith('META-INF/'));
    expect((await parse(a, '.apk')).signature.status, Signature.unsigned);
    expect(
      (await parse(apk()..remove('META-INF/TEST.SF'), '.apk')).signature.status,
      Signature.unknown,
    );
    expect(Signature.invalid.blocked, isTrue);
    expect(Signature.verified.blocked, isFalse);
  });
  test('拒绝伪装、主包歧义、路径越界、清单损坏', () async {
    for (final data in [
      apk(),
      {
        ...ipa(),
        'Payload/Second.app/Info.plist': [1],
      },
      {
        ...ipa(),
        '../escape': [0],
      },
      {
        ...ipa(),
        'Payload/Pine.app/Info.plist': [1],
      },
    ]) {
      await expectLater(parse(data, '.ipa'), throwsA(isA<ImportFailure>()));
    }
  });

  test('APK v2 / v3 标识只能视为待核验，错误的签名区长度阻断', () {
    for (final id in [0x7109871a, 0xf05368c0, 0x1b93ad61]) {
      final block = Uint8List(56);
      final header = ByteData.sublistView(block)
        ..setUint64(0, 48, Endian.little)
        ..setUint64(8, 16, Endian.little)
        ..setUint32(16, id, Endian.little)
        ..setUint32(20, 8, Endian.little)
        ..setUint64(32, 48, Endian.little);
      block.setAll(40, ascii.encode('APK Sig Block 42'));
      expect(
        apkSignature({}, InputMemoryStream(block), block.length),
        Signature.detected,
      );
      header.setUint64(8, 17, Endian.little);
      expect(
        apkSignature({}, InputMemoryStream(block), block.length),
        Signature.unknown,
      );
    }
  });
  test('仅有签名文件名不足以视为已检出签名', () async {
    expect(
      (await parse({
        ...apk(),
        'META-INF/TEST.RSA': [1],
      }, '.apk')).signature.status,
      Signature.unknown,
    );
    expect(
      (await parse({
        ...ipa(),
        'Payload/Pine.app/Pine': [1],
      }, '.ipa')).signature.status,
      Signature.unknown,
    );
  });
  test('清单以外的内容 CRC 错误及重复条目也会阻断', () async {
    final input = zip('${temp.path}/bad.apk', {
      ...apk(),
      'payload.bin': [3, 4, 5],
    });
    final bytes = input.readAsBytesSync();
    final directory = ZipDirectory();
    final payload = directory.headers(InputMemoryStream(bytes)).last;
    final at = payload.localHeaderOffset;
    final data = ByteData.sublistView(bytes);
    bytes[at +
            30 +
            data.getUint16(at + 26, Endian.little) +
            data.getUint16(at + 28, Endian.little)] ^=
        0xff;
    input.writeAsBytesSync(bytes);
    await expectLater(
      readPackage(input.path, '.apk'),
      throwsA(isA<ImportFailure>()),
    );
    final repeated = zip(input.path, {
      ...apk(),
      'one': [1],
      'two': [2],
    });
    repeated.writeAsBytesSync(
      latin1.encode(
        latin1.decode(repeated.readAsBytesSync()).replaceAll('two', 'one'),
      ),
    );
    await expectLater(
      readPackage(input.path, '.apk'),
      throwsA(isA<ImportFailure>()),
    );
  });
}
