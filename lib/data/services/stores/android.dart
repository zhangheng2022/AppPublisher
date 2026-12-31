part of 'store_client.dart';

String _sign(Fields fields, String secret) {
  final names = fields.keys.toList()..sort();
  final plain = names.map((k) => '$k=${fields[k]}').join('&');
  return Hmac(
    sha256,
    utf8.encode(secret),
  ).convert(utf8.encode(plain)).toString();
}

void business(Object? code, String reason) {
  if (value(code) == '0') return;
  final number = int.tryParse(value(code));
  if (number == null || number == 0) {
    throw const StoreFailure('商店未返回有效业务码，请查询结果');
  }
  final hint = switch (number) {
    20076 => '请在荣耀后台补充应用简介',
    4000045 || 4000049 => '请核对应用宝安装包架构与上传标志',
    911215 => 'OPPO 应用正在审核，请核对当前申请',
    _ => reason,
  };
  throw StoreFailure('$hint（错误码 $number）');
}

Listing _androidListing(
  Object? pkg,
  Object? id,
  Object? name,
  Object? build,
  Object? version,
  Json data, {
  Fields defaults = const {},
  String block = '',
}) {
  require((int.tryParse(value(build)) ?? 0) > 0, '无法核对已上线的版本码');
  return Listing(
    (
      identifier: requiredValue(pkg),
      remoteId: requiredValue(id),
      name: requiredValue(name),
    ),
    value(version),
    value(build),
    data,
    defaults: defaults,
    block: block,
  );
}

extension AndroidStore on StoreClient {
  Future<Listing> androidListing(
    String package, {
    String? honorLanguage,
  }) async {
    return switch (market) {
      Market.huawei => _huaweiListing(package),
      Market.honor => _honorListing(package, honorLanguage),
      Market.oppo => _oppoListing(package),
      Market.vivo => _vivoListing(package),
      Market.tencent => _tencentListing(package),
      Market.xiaomi => _xiaomiListing(package),
      Market.apple => throw StateError('iOS'),
    };
  }

  Future<String> uploadAndroid(ReleaseTask j, PackageBody body) async {
    return switch (market) {
      Market.huawei => _uploadHuawei(j, body),
      Market.honor => _uploadHonor(j, body),
      Market.oppo => _uploadOppo(body),
      Market.vivo => _uploadVivo(j, body),
      Market.tencent => _uploadTencent(j, body),
      Market.apple ||
      Market.xiaomi => throw const StoreFailure('此商店不支持独立上传 APK'),
    };
  }

  Future<String?> submitAndroid(
    ReleaseTask j,
    Listing info,
    List<PackageBody> bodies,
    Fields extra,
  ) async {
    final scheduled = j.action == PublishAction.scheduled;
    require(j.action == PublishAction.automatic || scheduled, '此渠道尚未确认手动上架能力');
    final time = scheduled ? extra[releaseTimeKey]! : null;
    final isoTime = time == null
        ? null
        : '${time.replaceFirst(" ", "T")}:00+0800';
    return switch (market) {
      Market.huawei => _submitHuawei(j, info, extra, isoTime),
      Market.honor => _submitHonor(j, info, extra, isoTime),
      Market.oppo => _submitOppo(j, bodies, extra, time),
      Market.vivo => _submitVivo(j, info, bodies, extra, time),
      Market.tencent => _submitTencent(j, info, bodies, extra, time),
      Market.xiaomi => _submitXiaomi(j, info, bodies, extra),
      Market.apple => throw StateError('iOS'),
    };
  }

  // A generic app-level "approved" cannot acknowledge a specific write.
  Future<bool> checkAndroid(ReleaseTask j, {required bool timedOut}) async {
    final version = j.files.first.build;
    if (!j.files.every((f) => f.build == version)) {
      require(market == Market.oppo, '请在后台逐一核实两个构建的受理结果');
      return _oppoAccepted(j);
    }
    return switch (market) {
      Market.huawei => _checkHuawei(j, version),
      Market.honor => _checkHonor(j, version),
      Market.oppo => _checkOppo(j, version, timedOut),
      Market.vivo => _checkVivo(j, version),
      Market.tencent => _checkTencent(j, version),
      Market.apple || Market.xiaomi => false,
    };
  }
}
