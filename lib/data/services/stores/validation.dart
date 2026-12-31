import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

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

void _png(String text, bool icon, Set<int> widths) {
  final limit = (icon ? 1 : 5) * 1048576;
  require(text.length <= ((limit + 2) ~/ 3) * 4, 'PNG 文件过大');
  final Uint8List bytes;
  try {
    bytes = base64Decode(text);
  } on FormatException {
    throw const StoreFailure('PNG 损坏，请重新选择');
  }
  require(
    bytes.length >= 57 &&
        bytes.length <= limit &&
        base64Encode(bytes.take(8).toList()) == 'iVBORw0KGgo=',
    '请选择完整的 PNG 图片',
  );
  final data = ByteData.sublistView(bytes);
  final w = data.getUint32(16), h = data.getUint32(20);
  if (icon) {
    require(w == 512 && h == 512, '小米图标须为 512×512 PNG');
  } else {
    widths.add(w);
    require(
      widths.length == 1 &&
          ((w == 1080 && h == 1920) || (w == 1920 && h == 1080)),
      '小米截图须统一为 1080×1920 或 1920×1080',
    );
  }
  var image = false;
  for (var start = 8; start + 12 <= bytes.length;) {
    final end = start + 8 + data.getUint32(start);
    require(
      end + 4 <= bytes.length &&
          getCrc32(Uint8List.sublistView(bytes, start + 4, end)) ==
              data.getUint32(end),
      'PNG 数据损坏',
    );
    final type = data.getUint32(start + 4);
    if (start == 8) require(type == 0x49484452 && end == 29, 'PNG 头无效');
    if (type == 0x49444154 && end > start + 8) image = true;
    if (type == 0x49454e44 &&
        image &&
        end == start + 8 &&
        end + 4 == bytes.length) {
      return;
    }
    start = end + 4;
  }
  throw const StoreFailure('PNG 文件不完整');
}

void checkExtra(Market market, Fields fields, {Fields store = const {}}) {
  require(!unsafeTestNote(fields['test_desc']), unsafeTestNoteMessage);
  final widths = <int>{};
  final count = screenshots.keys.where(fields.containsKey).length;
  require(
    market != Market.xiaomi || count == 0 || fields['suitableType'] != '1',
    '仅平板不能提交普通截图，请移除截图后重新预检',
  );
  require(
    count == 0 ||
        count >= 3 && screenshots.keys.take(count).every(fields.containsKey),
    '小米截图请按顺序选择 3 至 5 张',
  );
  for (final e in market.fieldsForUpdate.entries) {
    final val = fields[e.key]?.trim() ?? '';
    if (val.isEmpty &&
        !market.requiresField(e.key) &&
        !(screenshots.containsKey(e.key) && fields.containsKey(e.key))) {
      continue;
    }
    // These optional texts are omitted from the request when unchanged.
    if (const {
          'description',
          'appDesc',
          'briefInfo',
          'brief',
          'detailDesc',
          'one_word_summary',
          'introduce',
        }.contains(e.key) &&
        store[e.key] == val) {
      continue;
    }
    if (e.key == 'one_word_summary' || e.key == 'introduce') {
      final (min, max) = e.key == 'one_word_summary' ? (5, 15) : (60, 500);
      final length = val.runes.length;
      require(length >= min && length <= max, '应用宝${e.value}限 $min 至 $max 字');
      require(!containsEmoji(val), '应用宝${e.value}请移除表情符号');
    }
    if (e.key == 'description') {
      require(val.runes.length <= 4000, 'Apple 应用介绍最多 4000 字');
    }
    if (e.key == 'appDesc') {
      require(val.runes.length <= 8000, '华为应用介绍最多 8000 字');
    }
    if (e.key == 'briefInfo') require(val.runes.length <= 80, '华为一句话简介最多 80 字');
    if (e.key == 'intro') require(val.runes.length <= 8000, '荣耀应用简介最多 8000 字');
    if (e.key == 'briefIntro') {
      require(val.runes.length <= 80, '荣耀一句话介绍最多 80 字');
    }
    if (e.key == 'brief') {
      require(
        val.runes.fold<int>(0, (n, c) => n + (c > 127 ? 2 : 1)) <= 34 &&
            !RegExp(r'[，。！？、；：,.!?]$').hasMatch(val),
        '小米一句话简介限 34 个半角字符或 17 个汉字，末尾不要标点',
      );
    }
    if (e.key == 'detailDesc') {
      require(
        val.runes.length >= 50 && val.runes.length <= 1000,
        'vivo 应用介绍限 50 至 1000 字',
      );
    }
    if (e.key == 'test_desc') require(val.runes.length <= 400, '测试说明最多 400 字');
    if (e.key == 'icon' && val.isEmpty) {
      throw const StoreFailure('无法从 APK 提取可用的图标，请选择 512×512 PNG 图标');
    }
    require(val.isNotEmpty, '请补充${e.value}');
    if (e.key == 'summary') {
      require(
        val.runes.length <= 13 &&
            !RegExp(r'[\s\p{P}]', unicode: true).hasMatch(val),
        'OPPO 一句话简介最多 13 字，不能含标点和空格',
      );
    }
    if (e.key == 'detail_desc') {
      require(val.runes.length >= 20, 'OPPO 软件介绍至少 20 字');
    }
    if (e.key == 'pic_url') {
      require(
        val.split(',').length >= 3 && val.split(',').length <= 5,
        'OPPO 竖版截图需要 3 至 5 张',
      );
    }
    if (e.key == 'age_level') {
      require((int.tryParse(val) ?? 0) > 0, '请核对 OPPO 年龄等级');
    }
    if (e.key == 'adaptive_equipment') {
      require({'4', '5', '6'}.contains(val), 'OPPO 适配设备请填写 4、5 或 6');
    }
    if (e.key == 'adaptive_type') {
      require({'1', '2'}.contains(val), 'OPPO 适配方式请填写 1 或 2');
    }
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
    if (isListingImage(e.key)) _png(val, e.key == 'icon', widths);
    if (e.key.endsWith('_id')) {
      require((int.tryParse(val) ?? 0) > 0, '请核对${e.value}');
    }
    if (e.key.endsWith('_url') && e.key != 'privacy_source_url') {
      for (final item in val.split(',')) {
        final u = Uri.tryParse(item);
        require(
          u != null &&
              {'https', 'http'}.contains(u.scheme) &&
              u.host.isNotEmpty &&
              !u.hasFragment &&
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
          market == Market.honor && key == 'languageId' ||
          market == Market.xiaomi && key == 'suitableType' ||
          market.fieldsForUpdate.containsKey(key),
    ),
    '包含未授权的资料字段',
  );
}
