part of 'store_client.dart';

extension XiaomiStore on StoreClient {
  static jwt.RSAPublicKey _publicKey(String pem) {
    if (pem.startsWith('-----BEGIN CERTIFICATE-----')) {
      return jwt.RSAPublicKey.cert(pem);
    }
    if (pem.startsWith('-----BEGIN PUBLIC KEY-----') ||
        pem.startsWith('-----BEGIN RSA PUBLIC KEY-----')) {
      return jwt.RSAPublicKey(pem);
    }
    return jwt.RSAPublicKey.bytes(base64Decode(pem));
  }

  static String readPublicKey(Uint8List bytes) {
    // .cer 文件可能是二进制 DER，也可能是 PEM 文本。
    final der = bytes.isNotEmpty && bytes.first == 0x30;
    var pem = der ? base64Encode(bytes) : utf8.decode(bytes).trim();
    if (!pem.startsWith('-----')) {
      pem = pem.replaceAll(RegExp(r'\s+'), '');
    }
    jwt.RSAPublicKey key;
    try {
      key = _publicKey(pem);
    } catch (_) {
      if (pem.startsWith('-----')) rethrow;
      pem = '-----BEGIN CERTIFICATE-----\n$pem\n-----END CERTIFICATE-----';
      key = _publicKey(pem);
    }
    if (key.key.modulus!.bitLength < 1024 || pem.length > 65536) {
      throw const FormatException();
    }
    return pem;
  }

  Future<Json> _mi(
    Json input, {
    Map<String, http.MultipartFile>? files,
    Fields hashes = const {},
  }) async {
    final requestData = jsonEncode({
      'userName': _keys['开发者邮箱']!.trim(),
      ...input,
    });
    final bytes = utf8.encode(
      jsonEncode({
        'sig': [
          {
            'name': 'RequestData',
            'hash': md5.convert(utf8.encode(requestData)).toString(),
          },
          for (final e in hashes.entries) {'name': e.key, 'hash': e.value},
        ],
        'password': _keys['接口私钥'],
      }),
    );
    final key = _publicKey(_keys['平台公钥']!.trim());
    final random = Random.secure();
    final rng = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList(List.generate(32, (_) => random.nextInt(256))),
        ),
      );
    final rsa = pc.PKCS1Encoding(pc.RSAEngine())
      ..init(
        true,
        pc.ParametersWithRandom(
          pc.PublicKeyParameter<pc.RSAPublicKey>(key.key),
          rng,
        ),
      );
    final encrypted = BytesBuilder();
    for (int i = 0; i < bytes.length; i += rsa.inputBlockSize) {
      encrypted.add(
        rsa.process(
          Uint8List.sublistView(
            bytes,
            i,
            min(i + rsa.inputBlockSize, bytes.length),
          ),
        ),
      );
    }
    final sig = encrypted
        .takeBytes()
        .map((v) => v.toRadixString(16).padLeft(2, '0'))
        .join();
    final r = await request(
      'https://api.developer.xiaomi.com/devupload/dev/${files == null ? "query" : "push"}',
      method: 'POST',
      form: {'RequestData': requestData, 'SIG': sig},
      files: files ?? {},
      write: files != null,
    );
    final result = r['result'];
    if (result != 0) {
      final action = files == null ? '查询' : '推送';
      final code = int.tryParse(value(result), radix: 10);
      if (code == null || code == 0) {
        throw StoreFailure('小米$action未返回有效结果，请到小米开发者后台核实');
      }
      // 商店消息可能回显请求内容，只展示错误码和本地说明。
      if (files != null &&
          RegExp(
            r'(?:privacyUrl|隐私政策|隐私协议).{0,16}(?:必填|必选|缺失|为空|有误|不合法|无效|错误|required|missing|invalid)'
            r'|(?:缺少|请填写|请提供|请补充|missing|invalid).{0,12}(?:privacyUrl|隐私政策|隐私协议)',
            caseSensitive: false,
          ).hasMatch(value(r['message']))) {
        throw StoreFailure(
          '小米推送失败（错误码 $code），请在“商店资料”中补充或更正隐私政策 HTTPS 网址，重新预检后再提交',
          refused: true,
        );
      }
      final reason = switch (code) {
        -7 => '包名属于其他开发者，请切换到所属账号或在小米后台认领应用',
        -20014 => '请核对小米开发者登录邮箱和自动发布接口的最新私钥',
        -20002 => '请求签名校验失败，请核对小米自动发布接口的公钥文件',
        -10000 => '请求格式或签名异常，请核对公钥文件和接口参数',
        -20029 => '应用请求数据格式有误',
        -20030 => '签名数据格式有误',
        -2 => '安装包与提交的包名不一致',
        -32 => '请先在小米后台创建对应包名的应用',
        -92 => '请检查是否重复提交了同版本、同一 APK。可换用修复后的安装包再预检',
        -20034 => '测试账号资料格式有误',
        _ => '请在小米开发者后台核对账号权限和应用状态',
      };
      throw StoreFailure(
        '小米$action失败（错误码 $code），$reason',
        refused: code == -92,
      );
    }
    return r;
  }

  Future<Listing> _xiaomiListing(String package) async {
    final r = await _mi({'packageName': package});
    require(r['packageInfo'] != null, '小米未查到该包名的应用，请核对安装包和开发者账号');
    final info = object(r['packageInfo']);
    require(
      info['suitableType'] == null ||
          xiaomiDevices.containsKey(value(info['suitableType'])),
      '小米设备发布类型无法识别，请先在后台核对',
    );
    return Listing(
      (
        name: requiredValue(info['appName']),
        remoteId: package,
        identifier: requiredValue(info['packageName']),
      ),
      requiredValue(info['versionName']),
      requiredValue(info['versionCode']),
      {
        'online': value(info['onlineVersionCode']),
        if (info['suitableType'] != null)
          'suitableType': requiredValue(info['suitableType']),
        for (final key in ['brief', 'desc'])
          if (info[key] != null) key: value(info[key]),
      },
      block: switch (r['updateVersion']) {
        true => '',
        false => '小米当前不允许更新版本，请在小米后台核对应用状态和权限',
        _ => '小米未明确返回版本更新权限，请在小米后台核实',
      },
      defaults: {
        ..._available(info, ['suitableType', 'brief', 'desc']),
        if (value(info['privacyUrl']).startsWith('https://') &&
            !value(info['privacyUrl']).contains(RegExp('[?@#]')))
          'privacyUrl': value(info['privacyUrl']),
      },
    );
  }

  Future<String?> _submitXiaomi(
    ReleaseTask j,
    Listing info,
    List<PackageBody> bodies,
    Fields extra,
  ) async {
    require(info.block.isEmpty, info.block);
    require(
      (j.action == PublishAction.automatic ||
              j.action == PublishAction.scheduled) &&
          bodies.isNotEmpty &&
          bodies.length <= 2,
    );
    final files = <String, http.MultipartFile>{};
    final hashes = <String, String>{};
    for (final (i, body) in bodies.indexed) {
      final field = i == 0 ? 'apk' : 'secondApk';
      files[field] = body.multipart(field);
      hashes[field] = await body.digest();
    }
    for (final field in ['icon', ...screenshots.keys]) {
      if (!extra.containsKey(field)) continue;
      final bytes = base64Decode(extra[field]!);
      hashes[field] = md5.convert(bytes).toString();
      files[field] = http.MultipartFile.fromBytes(
        field,
        bytes,
        filename: '$field.png',
      );
    }
    await _mi(
      {
        'synchroType': 1,
        'appInfo': {
          'packageName': j.identifier,
          'appName': info.app.name,
          'suitableType': int.parse(extra['suitableType']!),
          if (value(extra['privacyUrl']).isNotEmpty)
            'privacyUrl': value(extra['privacyUrl']),
          ...info.changes(extra, ['brief', 'desc']),
          'updateDesc': j.notes,
          if (j.action == PublishAction.scheduled)
            'onlineTime': releaseInstant(extra[releaseTimeKey])!
                .millisecondsSinceEpoch,
        },
      },
      files: files,
      hashes: hashes,
    );
    return null;
  }

  Future<Observation> _xiaomiReview(ReleaseTask job) async {
    final pkg = job.identifier;
    final package = object((await _mi({'packageName': pkg}))['packageInfo']);
    if (package['packageName'] != pkg || job.remote != pkg) return _unclear;
    final online = value(package['onlineVersionCode']);
    if ((int.tryParse(online) ?? 0) <= 0) return _unclear;
    return Observation(
      ReviewStage.unknown,
      '小米查询返回构建 $online，无法证明本次版本已在架，请在后台核对',
    );
  }
}
