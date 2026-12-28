import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../../models/accounts.dart';

class BackupAccount {
  BackupAccount(
    this.market,
    this.alias,
    this.personal,
    this.enabled,
    this.fields,
    this.apps,
  ) {
    checkedAlias(alias);
    if (personal && market != Market.apple) throw const AccountError('账号类型不匹配');
    market.validate(fields, personal);
    final seen = <String>{};
    for (final app in apps) {
      if (app.identifier.trim().isEmpty ||
          app.identifier.length > 512 ||
          !seen.add(app.identifier)) {
        throw const AccountError('应用标识无效或重复');
      }
      validateRemote(market, scope, app);
    }
  }

  final Market market;
  final String alias;
  final bool personal, enabled;
  final Map<String, String> fields;
  final List<StoreApp> apps;
  String? get scope =>
      market == Market.tencent ? fields['应用 app_id']!.trim() : null;

  Map<String, Object> toJson() => {
    'market': market.name,
    'alias': alias,
    'personal': personal,
    'enabled': enabled,
    'fields': fields,
    'bindings': [
      for (final app in apps)
        {
          'platform': market.platform,
          'identifier': app.identifier,
          'remoteId': app.remoteId,
          'name': app.name,
        },
    ],
  };

  factory BackupAccount.fromJson(Map<String, dynamic> data) {
    if (data.length != 6) throw const AccountError('备份账号字段无效');
    final market = Market.values.byName(data['market'] as String);
    final apps = <StoreApp>[];
    for (final item
        in (data['bindings'] as List).cast<Map<String, dynamic>>()) {
      if (item.length != 4 || item['platform'] != market.platform) {
        throw const AccountError('应用平台不匹配');
      }
      apps.add((
        identifier: item['identifier'] as String,
        remoteId: item['remoteId'] as String,
        name: item['name'] as String,
      ));
    }
    return BackupAccount(
      market,
      checkedAlias(data['alias'] as String),
      data['personal'] as bool,
      data['enabled'] as bool,
      Map<String, String>.from(data['fields'] as Map),
      apps,
    );
  }
}

abstract final class AccountBackup {
  static const limit = 16 * 1024 * 1024;
  static const _tooLarge = AccountError('备份文件不能超过 16 MiB');
  static const _invalid = AccountError('密码错误或备份文件已损坏');
  static const _header = 33;

  static Uint8List _crypt(
    bool encrypt,
    String password,
    Uint8List header,
    Uint8List input,
  ) {
    if (password.trim().isEmpty) throw const AccountError('请输入备份密码');
    final kdf = Argon2BytesGenerator()
      ..init(
        Argon2Parameters(
          Argon2Parameters.ARGON2_id,
          header.sublist(5, 21),
          desiredKeyLength: 32,
          memoryPowerOf2: 16,
          iterations: 3,
          lanes: 4,
        ),
      );
    final bytes = utf8.encode(password);
    final key = kdf.process(bytes);
    bytes.fillRange(0, bytes.length, 0);
    try {
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          encrypt,
          AEADParameters(KeyParameter(key), 128, header.sublist(21), header),
        );
      return cipher.process(input);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static Future<Uint8List> encode(
    List<BackupAccount> accounts,
    String password,
  ) => Isolate.run(() {
    if (accounts.isEmpty) throw const AccountError('没有可导出的账号');
    final random = Random.secure();
    final header = Uint8List.fromList([
      ...ascii.encode('APBK'),
      1,
      for (var i = 0; i < 28; i++) random.nextInt(256),
    ]);
    final plain = utf8.encode(jsonEncode(accounts));
    try {
      if (plain.length + _header + 16 > limit) throw _tooLarge;
      return (BytesBuilder(copy: false)
            ..add(header)
            ..add(_crypt(true, password, header, plain)))
          .takeBytes();
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  });

  static Future<List<BackupAccount>> decode(Uint8List data, String password) =>
      Isolate.run(() {
        if (data.length > limit) throw _tooLarge;
        if (data.length <= _header + 16 ||
            String.fromCharCodes(data, 0, 4) != 'APBK') {
          throw _invalid;
        }
        if (data[4] != 1) throw const AccountError('不支持此备份版本，请检查应用版本');
        try {
          final plain = _crypt(
            false,
            password,
            data.sublist(0, _header),
            Uint8List.sublistView(data, _header),
          );
          try {
            final rows = jsonDecode(utf8.decode(plain)) as List<dynamic>;
            if (rows.isEmpty) throw _invalid;
            return rows
                .cast<Map<String, dynamic>>()
                .map(BackupAccount.fromJson)
                .toList();
          } finally {
            plain.fillRange(0, plain.length, 0);
          }
        } on AccountError {
          rethrow;
        } catch (_) {
          throw _invalid;
        }
      });

  static Future<List<BackupAccount>> read(String path, String password) async {
    final file = await File(path).open();
    final Uint8List data;
    try {
      final size = await file.length();
      if (size > limit) throw _tooLarge;
      data = await file.read(size + 1);
      if (data.length != size) throw _invalid;
    } finally {
      await file.close();
    }
    return decode(data, password);
  }

  static Future<void> write(String path, Uint8List data) async {
    final file = File(path);
    try {
      await file.create(exclusive: true);
    } on PathExistsException {
      throw const AccountError('文件已存在，请另选文件名');
    }
    try {
      await file.writeAsBytes(data, flush: true);
    } catch (_) {
      await file.delete();
      rethrow;
    }
  }
}
