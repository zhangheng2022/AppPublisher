import 'dart:io';
import 'dart:math';

import 'package:app_publisher/data/services/credentials/credential_vault.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  if (!Platform.isMacOS || Platform.environment['GITHUB_ACTIONS'] != 'true') {
    exit(1);
  }
  WidgetsFlutterBinding.ensureInitialized();
  final vault = DeviceVault(Directory.systemTemp);
  final random = Random.secure();
  final key =
      'ap_${List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join()}';
  const marker = 'synthetic-only-keychain';
  try {
    if (await vault.read(key) != null) exit(1);
    try {
      await vault.write(key, marker);
      if (await vault.read(key) != marker) throw StateError('钥匙串读取失败');
    } finally {
      await vault.delete(key);
    }
    if (await vault.read(key) != null) exit(1);
  } catch (_) {
    exit(1);
  }
  exit(0);
}
