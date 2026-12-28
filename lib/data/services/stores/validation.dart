import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../accounts.dart';
import '../../publishing.dart';
import 'store_client.dart';

extension LiveCapabilities on Market {
  bool get liveDual =>
      {Market.oppo, Market.vivo, Market.tencent, Market.xiaomi}.contains(this);
  bool get liveManual => this == Market.apple;
  Fields get fieldsForUpdate => switch (this) {
    Market.oppo => oppoFields,
    Market.vivo => {'compatibleDevice': '兼容设备（1 手机、2 手机和平板、3 平板）'},
    Market.xiaomi => {'privacyUrl': '隐私政策网址', 'icon': '应用图标 PNG'},
    _ => {},
  };
  String? liveProblem(PublishAction action, String notes) {
    if (action == PublishAction.upload) return null;
    if (action != PublishAction.automatic &&
        !(liveManual && action == PublishAction.manual)) {
      return '请明确选择可用的上线方式';
    }
    final min = this == Market.oppo || this == Market.vivo ? 5 : 1;
    final max = this == Market.apple
        ? 4000
        : this == Market.vivo
        ? 200
        : 500;
    if (notes.trim().runes.length < min || notes.runes.length > max) {
      return '请填写 $min 至 $max 字的更新说明';
    }
    if (this == Market.tencent && notes.runes.any((c) => c > 0xffff)) {
      return '应用宝更新说明请移除表情符号';
    }
    return null;
  }
}

String iconDigest(String data) {
  try {
    return sha256.convert(base64Decode(data)).toString();
  } on FormatException {
    return '图标损坏，请重新选择';
  }
}

void checkExtra(Market market, Fields fields) {
  for (final e in market.fieldsForUpdate.entries) {
    final val = fields[e.key]?.trim() ?? '';
    require(val.isNotEmpty, '请补充${e.value}');
    if (e.key == 'compatibleDevice') {
      require({'1', '2', '3'}.contains(val), '兼容设备请填写 1、2 或 3');
    }
    if (e.key == 'privacyUrl' || e.key == 'privacy_source_url') {
      final uri = Uri.tryParse(val);
      require(
        uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty,
        '隐私政策必须是 HTTPS 网址',
      );
    }
    if (e.key == 'icon') {
      final bytes = base64Decode(val);
      require(
        bytes.length >= 24 &&
            bytes.length <= 1048576 &&
            base64Encode(bytes.take(8).toList()) == 'iVBORw0KGgo=',
        '请选择 1 MB 内的 PNG 图标',
      );
    }
    if (e.key.endsWith('_id')) {
      require((int.tryParse(val) ?? 0) > 0, '请核对${e.value}');
    }
    if (e.key.endsWith('_url') && e.key != 'privacy_source_url') {
      for (final item in val.split(',').where((s) => s.isNotEmpty)) {
        final u = Uri.tryParse(item);
        require(
          u != null &&
              {'https', 'http'}.contains(u.scheme) &&
              u.host.isNotEmpty &&
              !u.hasQuery &&
              u.userInfo.isEmpty,
          '请使用无临时签名的商店资源地址',
        );
      }
    }
  }
  require(fields.keys.every(market.fieldsForUpdate.containsKey), '包含未授权的资料字段');
}
