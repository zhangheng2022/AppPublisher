import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../models/packages.dart';

ZipFile checkedFile(ZipFileHeader header) {
  final file = header.file!;
  if (file.filename != header.filename ||
      file.uncompressedSize != header.uncompressedSize ||
      !const {0, 8}.contains(header.compressionMethod)) {
    throw const FormatException('Invalid ZIP entry');
  }
  return file
    ..verify = true
    ..throwOnError = true;
}

Signature apkSignature(
  Map<String, ZipFileHeader> entries,
  InputStream input,
  int central,
) {
  // v2/v3 blocks sit immediately before the ZIP central directory.
  if (central >= 32) {
    input.setPosition(central - 24);
    final size = input.readUint64();
    if (input.readString(size: 16) == 'APK Sig Block 42') {
      if (size < 24 || size > central - 8) return .unknown;
      input.setPosition(central - size - 8);
      if (input.readUint64() != size) return .unknown;
      var detected = false;
      for (var count = 0; input.position < central - 24; count++) {
        if (count > 4096 || central - 24 - input.position < 12) return .unknown;
        final length = input.readUint64();
        if (length < 4 || length > central - 24 - input.position) {
          return .unknown;
        }
        final end = input.position + length;
        if (const {
          0x7109871a,
          0xf05368c0,
          0x1b93ad61,
        }.contains(input.readUint32())) {
          if (length < 16 || input.readUint32() != length - 8) return .unknown;
          detected = true;
        }
        input.setPosition(end);
      }
      if (detected) return .detected;
    }
  }
  for (final name in entries.keys.where(
    RegExp(r'^META-INF/[^/]+\.(RSA|DSA|EC)$', caseSensitive: false).hasMatch,
  )) {
    final block = entries[name]!;
    final sf = entries[p.posix.setExtension(name, '.SF')];
    if (sf == null ||
        sf.uncompressedSize == 0 ||
        entries['META-INF/MANIFEST.MF'] == null ||
        block.uncompressedSize < 16 ||
        block.uncompressedSize > 4 << 20) {
      return .unknown;
    }
    // The v1 envelope must be CMS SignedData. Its presence is not proof.
    final bytes = checkedFile(block).getStream().readBytes(32).toUint8List();
    if (bytes.first == 0x30 &&
        latin1
            .decode(bytes)
            .contains('\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x07\x02')) {
      return .detected;
    }
    return .unknown;
  }
  return .unsigned;
}

Future<({bool ok, String output})?> _run(
  String tool,
  List<String> args, {
  String? bundle,
}) async {
  try {
    final process = await Process.start(
      tool,
      args,
      workingDirectory: bundle,
      // Keep inherited Java agents and classpath settings out of the verifier.
      includeParentEnvironment: bundle == null,
      environment: bundle == null
          ? null
          : {
              if (Platform.isWindows)
                'SystemRoot': ?Platform.environment['SystemRoot'],
            },
    );
    final out = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final err = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final code = await process.exitCode.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    if (code < 0) return null;
    return (ok: code == 0, output: '${await out}\n${await err}');
  } on ProcessException {
    return null;
  }
}

String? _buildTools() {
  final env = Platform.environment;
  final home = Platform.isWindows ? env['LOCALAPPDATA'] : env['HOME'];
  final sdk =
      env['ANDROID_SDK_ROOT'] ??
      env['ANDROID_HOME'] ??
      (home == null
          ? null
          : Platform.isWindows
          ? p.join(home, 'Android', 'Sdk')
          : p.join(home, 'Library', 'Android', 'sdk'));
  if (sdk == null || !p.isAbsolute(sdk)) return null;
  final dir = Directory(p.join(sdk, 'build-tools'));
  if (!dir.existsSync()) return null;
  final paths =
      dir
          .listSync()
          .map((e) => p.join(e.path, 'lib', 'apksigner.jar'))
          .where((s) => File(s).existsSync())
          .toList()
        ..sort();
  return paths.lastOrNull;
}

Future<Verification> verifyBundledApk(
  String bundle,
  String path,
  Signature status,
) async {
  final java = p.join(
    bundle,
    'runtime',
    'bin',
    Platform.isWindows ? 'java.exe' : 'java',
  );
  final result = await _run(java, [
    '-cp',
    Platform.isWindows ? '.;apksig.jar' : '.:apksig.jar',
    'VerifyApk',
    p.absolute(path),
  ], bundle: bundle);
  if (result != null && result.ok) {
    final output = result.output.trim();
    if (output == 'INVALID') {
      return (
        status: status == Signature.unsigned ? status : Signature.invalid,
        signer: null,
      );
    }
    if (RegExp(r'^[0-9a-f]{64}(,[0-9a-f]{64})*$').hasMatch(output)) {
      return (status: Signature.verified, signer: output);
    }
  }
  throw ProcessException(java, const [], '内置 APK 验签工具运行失败，请检查安装文件');
}

Future<Verification> verifyApk(
  String path,
  Signature status,
  bool useTools,
) async {
  final fallback = (status: status, signer: null);
  if (!useTools) return fallback;
  final bin = p.dirname(Platform.resolvedExecutable);
  final bundle = p.join(
    Platform.isMacOS ? p.join(p.dirname(bin), 'Resources') : bin,
    'apk-verifier',
  );
  // Installed Windows builds must not silently skip a missing verifier.
  if (Directory(bundle).existsSync() ||
      (Platform.isWindows && File(p.join(bin, 'version.txt')).existsSync())) {
    return verifyBundledApk(bundle, path, status);
  }
  try {
    final env = Platform.environment;
    final java = Platform.isWindows ? 'java.exe' : 'java';
    final dirs = [
      if (env['JAVA_HOME'] != null) p.join(env['JAVA_HOME']!, 'bin'),
      ...?env['PATH']?.split(Platform.isWindows ? ';' : ':'),
    ].where(p.isAbsolute);
    final jar = _buildTools();
    final executable = dirs
        .map((d) => p.join(d, java))
        .where((s) => File(s).existsSync())
        .firstOrNull;
    final tool = dirs
        .map((d) => p.join(d, 'apksigner'))
        .where((s) => File(s).existsSync())
        .firstOrNull;
    final args = ['verify', '--print-certs', path];
    final result = jar != null && executable != null
        ? await _run(executable, ['-jar', jar, ...args])
        : !Platform.isWindows && tool != null
        ? await _run(tool, args)
        : null;
    if (result == null ||
        result.output.contains('UnsupportedClassVersionError')) {
      return fallback;
    }
    if (!result.ok) {
      return (
        status: status == Signature.unsigned ? status : Signature.invalid,
        signer: null,
      );
    }
    final signer = RegExp(r'certificate SHA-256 digest:\s*([0-9a-fA-F]{64})')
        .firstMatch(result.output)
        ?.group(1);
    return (status: Signature.verified, signer: signer);
  } on FileSystemException {
    return fallback;
  }
}

// Retain just the load commands while the decoder checks the executable CRC.
class _MachHeader implements Sink<List<int>> {
  final bytes = BytesBuilder();
  @override
  void add(List<int> data) {
    final left = (256 << 10) - bytes.length;
    if (left > 0) bytes.add(data.length <= left ? data : data.sublist(0, left));
  }

  @override
  void close() {}

  bool signed(int size) {
    final header = ByteData.sublistView(bytes.takeBytes());
    if (header.lengthInBytes < 32) return false;
    var base = 0;
    if (header.getUint32(0) == 0xcafebabe) base = header.getUint32(16);
    if (base + 32 > header.lengthInBytes) return false;
    int word(int at) => header.getUint32(base + at, Endian.little);
    final magic = word(0);
    if (magic != 0xfeedfacf && magic != 0xfeedface) return false;
    var pos = magic == 0xfeedfacf ? 32 : 28;
    final end = pos + word(20);
    for (var i = 0; i < word(16); i++) {
      if (pos + 8 > end || base + pos + 8 > header.lengthInBytes) return false;
      final length = word(pos + 4);
      if (length < 8 || pos + length > end) return false;
      if (word(pos) == 0x1d) {
        return length == 16 &&
            base + pos + 16 <= header.lengthInBytes &&
            word(pos + 8) >= end &&
            word(pos + 12) >= 12 &&
            base + word(pos + 8) + word(pos + 12) <= size;
      }
      pos += length;
    }
    return false;
  }
}

Future<Verification> verifyIpa(
  Map<String, ZipFileHeader> entries,
  String prefix,
  ZipFileHeader executable,
  bool useTools,
) async {
  final seal = entries['${prefix}_CodeSignature/CodeResources'];
  if (seal == null) return (status: Signature.unsigned, signer: null);
  if (seal.uncompressedSize < 8) {
    return (status: Signature.unknown, signer: null);
  }
  final header = _MachHeader();
  final decoded = SinkOutputStream(header);
  checkedFile(executable).decompress(decoded);
  decoded.flush();
  final fallback = (
    status: header.signed(executable.uncompressedSize)
        ? Signature.detected
        : Signature.unknown,
    signer: null,
  );
  if (!useTools || !Platform.isMacOS) return fallback;
  final temp = await Directory.systemTemp.createTemp('publisher-check-');
  try {
    var remaining = 4 << 30;
    for (final entry in entries.values.where(
      (e) => e.filename.startsWith(prefix),
    )) {
      if (entry.filename.endsWith('/')) continue;
      remaining -= entry.uncompressedSize;
      if (remaining < 0 || entry.uncompressedSize < 0) return fallback;
      final file = File(p.join(temp.path, entry.filename));
      if (!p.isWithin(temp.path, file.path) || file.existsSync()) {
        throw const FormatException();
      }
      file.parent.createSync(recursive: true);
      final output = OutputFileStream(file.path);
      try {
        checkedFile(entry).decompress(output);
      } finally {
        output.closeSync();
      }
    }
    final app = p.join(temp.path, prefix);
    final result = await _run('/usr/bin/codesign', [
      '--verify',
      '--deep',
      '--strict',
      app,
    ]);
    if (result == null) return fallback;
    if (!result.ok) return (status: Signature.invalid, signer: null);
    final details = await _run('/usr/bin/codesign', ['-dv', app]);
    final team = RegExp(r'TeamIdentifier=([A-Z0-9]+)')
        .firstMatch(details?.output ?? '')
        ?.group(1);
    return (status: Signature.verified, signer: team);
  } finally {
    await temp.delete(recursive: true);
  }
}
