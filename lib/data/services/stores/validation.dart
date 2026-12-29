import 'dart:convert';

import '../../models/accounts.dart';
import '../../models/publishing.dart';
import 'store_client.dart';

void checkSchedule(PublishAction action, Fields fields, int now) {
  if (action != PublishAction.scheduled) {
    require(
      !fields.containsKey(releaseTimeKey) &&
          !fields.containsKey(scheduleVerifiedKey),
      '请重新确认上线方式',
    );
    return;
  }
  final time = fields[releaseTimeKey];
  final instant = releaseInstant(time);
  require(
    instant != null && instant.millisecondsSinceEpoch > now,
    '请重新填写未来的北京时间，格式为 YYYY-MM-DD HH:mm',
  );
  require(fields[scheduleVerifiedKey] == time, '请先核实当前账号、应用和时间满足商店预约条件');
}

void checkExtra(Market market, Fields fields) {
  for (final e in market.fieldsForUpdate.entries) {
    final val = fields[e.key]?.trim() ?? '';
    if (market == Market.oppo &&
        optionalOppo.containsKey(e.key) &&
        val.isEmpty) {
      continue;
    }
    if (e.key == 'test_desc') require(val.runes.length <= 400, '测试说明最多 400 字');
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
  require(
    fields.keys.every(
      (key) =>
          key == releaseTimeKey ||
          key == scheduleVerifiedKey ||
          market.fieldsForUpdate.containsKey(key),
    ),
    '包含未授权的资料字段',
  );
}
