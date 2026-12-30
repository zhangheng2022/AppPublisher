import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;
import 'package:plist_parser/plist_parser.dart';

import '../../models/packages.dart';
import 'android_manifest.dart';
import 'signature_check.dart';

class ImportFailure implements Exception {
  const ImportFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

Future<PackageInfo> readPackage(String path, String extension) =>
    Isolate.run(() => inspectPackage(path, extension));

Future<String?> xiaomiIcon(Uint8List? bytes) async {
  if (bytes == null || bytes.length > 1048576) return null;
  return Isolate.run(() {
    try {
      final img.Decoder decoder = bytes.first == 137
          ? img.PngDecoder()
          : img.WebPDecoder();
      final info = decoder.startDecode(bytes);
      if (info == null ||
          info.width != info.height ||
          info.width < 1 ||
          info.width > 1024 ||
          (info is img.WebPInfo ? info.hasAnimation : info.numFrames != 1)) {
        return null;
      }
      final image = decoder.decodeFrame(0);
      if (image == null) return null;
      final resized = img.copyResize(
        image.convert(numChannels: 4, format: img.Format.uint8),
        width: 512,
        height: 512,
        interpolation: img.Interpolation.linear,
      );
      final png = img.encodePng(resized);
      return png.length <= 1048576 ? base64Encode(png) : null;
    } catch (_) {
      return null;
    }
  });
}

ApkKind classifyApk(Iterable<String> entries) {
  final path = RegExp(r'^lib/([^/]+)/[^/]+\.so$');
  final abis = {
    for (final entry in entries)
      if (path.firstMatch(entry) case final RegExpMatch match) match[1]!,
  };
  if (abis.isEmpty) return ApkKind.portable;
  if (abis.containsAll(['armeabi-v7a', 'arm64-v8a'])) return ApkKind.universal;
  if (abis.length == 1) {
    if (abis.single == 'armeabi-v7a') return ApkKind.arm32;
    if (abis.single == 'arm64-v8a') return ApkKind.arm64;
  }
  if (abis.every(const {'arm64-v8a', 'x86_64', 'mips64'}.contains)) {
    return ApkKind.only64;
  }
  return ApkKind.other;
}

Future<PackageInfo> inspectPackage(
  String path,
  String extension, {
  bool useTools = true,
}) async {
  final input = InputFileStream(path);
  final directory = ZipDirectory();
  final entries = <String, ZipFileHeader>{};
  Uint8List read(String name, {int max = 4 << 20}) {
    final entry = entries[name];
    if (entry == null ||
        entry.uncompressedSize <= 0 ||
        entry.uncompressedSize > max ||
        entry.compressedSize > max + 65536) {
      throw const ImportFailure('安装包缺少必要文件或元数据过大');
    }
    return checkedFile(entry).getStream().toUint8List();
  }

  try {
    var remaining = 6 << 30;
    for (final entry in directory.headers(input, verify: true)) {
      final name = entry.filename;
      remaining -= entry.uncompressedSize;
      if (remaining < 0 ||
          entry.uncompressedSize < 0 ||
          entries.length >= 60000 ||
          directory.centralDirectorySize > 64 << 20 ||
          name.length > 1024 ||
          name.startsWith('/') ||
          name.contains('\\') ||
          name.contains('\x00') ||
          name.split('/').contains('..') ||
          entries.containsKey(name) ||
          entry.generalPurposeBitFlag & 1 != 0 ||
          (entry.externalFileAttributes >> 16) & 0xf000 == 0xa000) {
        throw const ImportFailure('安装包含不安全、加密、重复或过多的条目');
      }
      entries[name] = entry;
    }

    void checkPayload({String? skip}) {
      for (final entry in entries.values) {
        if (entry.filename == skip || entry.filename.endsWith('/')) continue;
        if (!checkedFile(entry).verifyCrc32()) {
          throw const ImportFailure('安装包内容校验失败，请重新导出');
        }
      }
    }

    String field(Object? value, String title) {
      final s = value?.toString() ?? '';
      if (s.trim().isEmpty ||
          s.length > 255 ||
          RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(s)) {
        throw ImportFailure('无法读取$title，请检查安装包信息');
      }
      return s;
    }

    Uint8List? icon(String? name) {
      if (name == null ||
          !(name.endsWith('.png') || name.endsWith('.webp')) ||
          !entries.containsKey(name) ||
          entries[name]!.uncompressedSize > 1048576) {
        return null;
      }
      final data = read(name, max: 1048576);
      if (name.endsWith('.webp')) {
        try {
          final info = img.WebPDecoder().startDecode(data);
          if (info != null &&
              !info.hasAnimation &&
              info.width <= 1024 &&
              info.height <= 1024) {
            return data;
          }
        } catch (_) {
          return null;
        }
        return null;
      }
      if (data.length < 24) return null;
      final header = ByteData.sublistView(data);
      if (header.getUint32(0) != 0x89504e47 ||
          header.getUint32(12) != 0x49484452 ||
          header.getUint32(16) > 1024 ||
          header.getUint32(20) > 1024) {
        return null;
      }
      return data;
    }

    final plists = entries.keys
        .where(RegExp(r'^Payload/[^/]+\.app/Info\.plist$').hasMatch)
        .toList();
    final apk = entries.containsKey('AndroidManifest.xml');
    if (apk && extension == '.apk' && plists.isEmpty) {
      final attrs = androidManifest(
        read('AndroidManifest.xml'),
        () => entries.containsKey('resources.arsc')
            ? read('resources.arsc', max: 64 << 20)
            : null,
      );
      final id = field(attrs['package'], 'Android 包名');
      final build = field(attrs['versionCode'], '版本码');
      if (!validIdentifier((platform: 'Android', identifier: id)) ||
          (int.tryParse(build) ?? 0) <= 0) {
        throw const ImportFailure('Android 包名或版本码无效');
      }
      final version = field(attrs['versionName'], '版本名或对应的字符串资源');
      checkPayload();
      final status = apkSignature(
        entries,
        input,
        directory.centralDirectoryOffset,
      );
      return PackageInfo(
        identity: (platform: 'Android', identifier: id),
        apkKind: classifyApk(entries.keys),
        version: version,
        build: build,
        label: attrs['label'],
        icon: icon(attrs['icon']),
        signature: await verifyApk(path, status, useTools),
      );
    }
    if (!apk && extension == '.ipa' && plists.length == 1) {
      final plist = read(plists.single);
      final prefix = plists.single.substring(
        0,
        plists.single.lastIndexOf('/') + 1,
      );
      final parser = PlistParser();
      final fields =
          ascii.decode(plist.take(8).toList(), allowInvalid: true) == 'bplist00'
          ? parser.parseBinaryBytes(Uint8List.fromList(plist))
          : parser.parseXml(utf8.decode(plist));
      final id = field(fields['CFBundleIdentifier'], 'Bundle ID');
      final build = field(fields['CFBundleVersion'], '构建号');
      if (!validIdentifier((platform: 'iOS', identifier: id)) ||
          !RegExp(r'^\d+(\.\d+){0,2}([a-z]+\d+)?$').hasMatch(build)) {
        throw const ImportFailure('Bundle ID 或构建号无效');
      }
      final executable = field(fields['CFBundleExecutable'], '主程序名称');
      if (executable.contains('/') ||
          (entries['$prefix$executable']?.uncompressedSize ?? 0) == 0) {
        throw const ImportFailure('IPA 缺少主程序');
      }
      checkPayload(skip: '$prefix$executable');
      final version = field(fields['CFBundleShortVersionString'], '版本号');
      return PackageInfo(
        identity: (platform: 'iOS', identifier: id),
        version: version,
        build: build,
        label: (fields['CFBundleDisplayName'] ?? fields['CFBundleName'])
            ?.toString(),
        icon: icon(
          entries.keys
              .where(
                (n) => n.startsWith('${prefix}AppIcon') && n.endsWith('.png'),
              )
              .firstOrNull,
        ),
        signature: await verifyIpa(
          entries,
          prefix,
          entries['$prefix$executable']!,
          useTools,
        ),
      );
    }
    throw const ImportFailure('安装包与扩展名不符，或主应用清单缺失、重复');
  } on ImportFailure {
    rethrow;
  } on ProcessException catch (e) {
    throw ImportFailure(e.message);
  } on FileSystemException {
    rethrow;
  } catch (_) {
    throw const ImportFailure('安装包损坏或清单无法解析，请重新导出');
  } finally {
    input.closeSync();
  }
}
