import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

abstract interface class CredentialVault {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> delete(String key);
}

class DeviceVault implements CredentialVault {
  DeviceVault(this.directory);
  final Directory directory;
  static const _keychain = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accountName: 'AppPublisher',
      usesDataProtectionKeychain: false,
    ),
  );

  File _file(String key) {
    if (!Platform.isWindows || !RegExp(r'^ap_[0-9a-f]{32}$').hasMatch(key)) {
      throw StateError('无效的凭证位置');
    }
    return File(p.join(directory.path, 'credentials', '$key.dat'));
  }

  @override
  Future<void> write(String key, String value) async {
    if (Platform.isMacOS) return _keychain.write(key: key, value: value);
    final file = _file(key);
    final bytes = _protect(utf8.encode(value), encrypt: true);
    await file.create(recursive: true, exclusive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<String?> read(String key) async {
    if (Platform.isMacOS) return _keychain.read(key: key);
    final file = _file(key);
    try {
      return utf8.decode(_protect(await file.readAsBytes(), encrypt: false));
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> delete(String key) async {
    if (Platform.isMacOS) return _keychain.delete(key: key);
    try {
      await _file(key).delete();
    } on PathNotFoundException {
      return;
    }
  }

  // DPAPI's default scope is the current Windows user. Keep one file per
  // immutable credential so a failed rotation cannot overwrite a working key.
  Uint8List _protect(Uint8List bytes, {required bool encrypt}) => using((
    arena,
  ) {
    if (bytes.isEmpty || bytes.length > 1 << 20) throw const FormatException();
    const noUi = 1; // CRYPTPROTECT_UI_FORBIDDEN
    final input = arena<CRYPT_INTEGER_BLOB>();
    final output = arena<CRYPT_INTEGER_BLOB>();
    final memory = arena<Uint8>(bytes.length);
    final buffer = memory.asTypedList(bytes.length)..setAll(0, bytes);
    input.ref
      ..cbData = bytes.length
      ..pbData = memory;
    try {
      final result = encrypt
          ? CryptProtectData(input, null, null, null, noUi, output)
          : CryptUnprotectData(input, null, null, null, noUi, output);
      if (!result.value || output.ref.pbData == nullptr) {
        throw StateError('系统凭证操作失败');
      }
      final data = output.ref.pbData.asTypedList(output.ref.cbData);
      final copy = Uint8List.fromList(data);
      data.fillRange(0, data.length, 0);
      return copy;
    } finally {
      buffer.fillRange(0, buffer.length, 0);
      if (output.ref.pbData != nullptr) {
        LocalFree(HLOCAL(output.ref.pbData.cast()));
      }
    }
  });
}
