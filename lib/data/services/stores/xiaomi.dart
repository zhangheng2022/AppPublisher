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
    require(r['result'] == 0, '小米拒绝请求，请检查凭证与发布资料');
    return r;
  }

  Future<Listing> xiaomiListing(String package) async {
    final r = await _mi({'packageName': package});
    require(r['updateVersion'] == true, '小米未授权更新此应用');
    final info = object(r['packageInfo']);
    return Listing(
      (
        name: requiredValue(info['appName']),
        remoteId: package,
        identifier: requiredValue(info['packageName']),
      ),
      requiredValue(info['versionName']),
      requiredValue(info['versionCode']),
      {},
    );
  }

  Future<void> pushXiaomi(
    ReleaseTask j,
    Listing info,
    List<PackageBody> bodies,
    Fields extra,
  ) async {
    require(
      j.action == PublishAction.automatic &&
          bodies.isNotEmpty &&
          bodies.length <= 2,
    );
    final icon = base64Decode(extra['icon']!);
    final files = <String, http.MultipartFile>{};
    final hashes = <String, String>{};
    for (final (i, body) in bodies.indexed) {
      final field = i == 0 ? 'apk' : 'secondApk';
      files[field] = body.multipart(field);
      hashes[field] = await body.digest();
    }
    hashes['icon'] = md5.convert(icon).toString();
    files['icon'] = http.MultipartFile.fromBytes(
      'icon',
      icon,
      filename: 'icon.png',
    );
    await _mi(
      {
        'synchroType': 1,
        'appInfo': {
          'packageName': j.identifier,
          'appName': info.app.name,
          'privacyUrl': extra['privacyUrl'],
          'updateDesc': j.notes,
        },
      },
      files: files,
      hashes: hashes,
    );
  }
}
