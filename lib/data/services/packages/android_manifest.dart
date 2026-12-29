import 'dart:convert';
import 'dart:typed_data';

// Android ResourceTypes.h: XML and resources.arsc share the same chunk layout.
extension _Resource on ByteData {
  int u16(int at) => getUint16(at, Endian.little);
  int u32(int at) => getUint32(at, Endian.little);

  Iterable<ByteData> chunks() sync* {
    final end = u32(4);
    if (u16(2) < 8 || end > lengthInBytes) throw const FormatException();
    for (var i = u16(2); i < end;) {
      final size = u32(i + 4);
      if (u16(i + 2) < 8 || size < u16(i + 2) || i + size > end) {
        throw const FormatException();
      }
      yield ByteData.sublistView(this, i, i + size);
      i += size;
    }
  }

  String stringAt(int index) {
    if (index >= u32(8)) throw const FormatException();
    var offset = u32(20) + u32(u16(2) + 4 * index);
    if (u32(16) & 0x100 != 0) {
      int length() {
        final n = getUint8(offset++);
        return n < 128 ? n : ((n & 127) << 8) | getUint8(offset++);
      }

      length();
      final n = length();
      return utf8.decode(Uint8List.sublistView(this, offset, offset + n));
    }
    var n = u16(offset);
    offset += 2;
    if (n >= 0x8000) {
      n = ((n & 0x7fff) << 16) | u16(offset);
      offset += 2;
    }
    if (n > 65535) throw const FormatException();
    return String.fromCharCodes(List.generate(n, (i) => u16(offset + 2 * i)));
  }

  String? resolve(int id, {required bool icon}) {
    String? best;
    var density = -1;
    final index = id & 0xffff;
    ByteData? strings;
    for (final group in chunks()) {
      if (group.u16(0) == 1) strings = group;
      if (group.u16(0) != 0x200 || group.u32(8) != id >> 24) continue;
      for (final type in group.chunks()) {
        if (type.u16(0) != 0x201 || type.getUint8(8) != ((id >> 16) & 255)) {
          continue;
        }
        final flags = type.getUint8(9);
        final count = type.u32(12);
        final table = type.u16(2);
        int? offset;
        if (flags & 1 != 0) {
          for (var i = 0; i < count; i++) {
            if (type.u16(table + i * 4) == index) {
              offset = type.u16(table + i * 4 + 2) * 4;
              break;
            }
          }
        } else if (index < count) {
          if (flags & 2 != 0) {
            final n = type.u16(table + 2 * index);
            if (n != 0xffff) offset = n * 4;
          } else {
            final n = type.u32(table + 4 * index);
            if (n != 0xffffffff) offset = n;
          }
        }
        if (offset == null) continue;
        final entry = type.u32(16) + offset;
        final tag = type.u16(entry + 2);
        if (tag & 1 != 0) continue;
        final compact = tag & 8 != 0;
        final value = entry + (compact ? 0 : type.u16(entry));
        if ((compact ? tag >> 8 : type.getUint8(value + 3)) == 3) {
          final path = strings?.stringAt(type.u32(value + 4));
          if (!icon) return path;
          // Adaptive XML often shares its resource ID with legacy launcher bitmaps.
          final dpi = table >= 36 ? type.u16(34) : 0;
          if (path != null &&
              dpi > density &&
              (path.endsWith('.png') || path.endsWith('.webp')) &&
              !path.endsWith('.9.png')) {
            best = path;
            density = dpi;
          }
        }
      }
    }
    return best;
  }
}

Map<String, String> androidManifest(
  Uint8List bytes,
  Uint8List? Function() resources,
) {
  final xml = ByteData.sublistView(bytes);
  if (xml.u16(0) != 3) {
    throw const FormatException('需要已编译的 AndroidManifest.xml');
  }
  ByteData? pool, table;
  final result = <String, String>{};
  var depth = 0;
  var root = false;
  for (final chunk in xml.chunks()) {
    switch (chunk.u16(0)) {
      case 1:
        pool = chunk;
      case 0x103:
        depth--;
      case 0x102:
        final tag = pool!.stringAt(chunk.u32(20));
        depth++;
        if (depth == 1) {
          if (root || tag != 'manifest') throw const FormatException();
          root = true;
        } else if (depth != 2 || tag != 'application') {
          continue;
        }
        final start = 16 + chunk.u16(24);
        final stride = chunk.u16(26);
        if (stride < 20) throw const FormatException();
        for (var i = 0; i < chunk.u16(28); i++) {
          final at = start + i * stride;
          final key = pool.stringAt(chunk.u32(at + 4));
          if (!(depth == 1
                  ? const {
                      'package',
                      'versionCode',
                      'versionName',
                      'versionCodeMajor',
                    }
                  : const {'label', 'icon'})
              .contains(key)) {
            continue;
          }
          final namespace = chunk.u32(at);
          if (key == 'package'
              ? namespace != 0xffffffff
              : namespace == 0xffffffff ||
                    pool.stringAt(namespace) !=
                        'http://schemas.android.com/apk/res/android') {
            continue;
          }
          if (result.containsKey(key)) throw const FormatException();
          final kind = chunk.getUint8(at + 15);
          final data = chunk.u32(at + 16);
          if (kind == 1 && table == null) {
            final arsc = resources();
            if (arsc != null) table = ByteData.sublistView(arsc);
          }
          final value = switch (kind) {
            3 => pool.stringAt(data),
            1 => table?.resolve(data, icon: key == 'icon'),
            16 || 17 => data.toString(),
            _ => null,
          };
          if (value != null) result[key] = value;
        }
    }
  }
  if (!root || depth != 0) throw const FormatException();
  if (result['versionCodeMajor'] case final String major) {
    result['versionCode'] =
        ((int.parse(major) << 32) | int.parse(result['versionCode']!))
            .toString();
  }
  return result;
}
