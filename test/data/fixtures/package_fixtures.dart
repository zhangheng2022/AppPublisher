import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

File zip(String path, Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.add(ArchiveFile.bytes(e.key, e.value));
  }
  return File(path)..writeAsBytesSync(ZipEncoder().encode(archive));
}

Map<String, List<int>> ipa({
  bool binary = false,
  String version = '2.5',
  String id = 'cn.example.pine',
}) => {
  'Payload/Pine.app/Info.plist': binary
      ? base64.decode(
          'YnBsaXN0MDDVAQIDBAUGBwgJCl8QE0NGQnVuZGxlRGlzcGxheU5hbWVfEBJDRkJ1bmRsZUV4ZWN1dGFibGVfEBJDRkJ1bmRsZUlkZW50aWZpZXJfEBpDRkJ1bmRsZVNob3J0VmVyc2lvblN0cmluZ18QD0NGQnVuZGxlVmVyc2lvbmRnfmeXexSLsFRQaW5lXxAPY24uZXhhbXBsZS5waW5lUzIuNVQ0Mi4xCBMpPlNwgouQoqYAAAAAAAABAQAAAAAAAAALAAAAAAAAAAAAAAAAAAAAqw==',
        )
      : utf8.encode('''<plist><dict>
<key>CFBundleDisplayName</key><string>松林笔记</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleExecutable</key><string>Pine</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>42.1</string>
</dict></plist>'''),
  'Payload/Pine.app/Pine': [
    for (final n in [
      0xfeedfacf,
      0x0100000c,
      0,
      2,
      1,
      16,
      0,
      0,
      0x1d,
      16,
      48,
      12,
    ])
      ..._u32(n),
    ...List.filled(12, 0),
  ],
  'Payload/Pine.app/PlugIns/Pine.appex/Info.plist': [0],
  'Payload/Pine.app/_CodeSignature/CodeResources': utf8.encode(
    'synthetic seal',
  ),
};

List<int> _u32(int n) =>
    (ByteData(4)..setUint32(0, n, Endian.little)).buffer.asUint8List();
List<int> _u16(int n) => _u32(n).take(2).toList();
List<int> _chunk(int kind, int header, List<int> data) => [
  ..._u16(kind),
  ..._u16(header),
  ..._u32(8 + data.length),
  ...data,
];

List<int> _pool(List<String> strings) {
  final data = <int>[];
  final offsets = <int>[];
  for (final s in strings) {
    offsets.addAll(_u32(data.length));
    final bytes = utf8.encode(s);
    data.addAll([s.length, bytes.length, ...bytes, 0]);
  }
  while (data.length % 4 != 0) {
    data.add(0);
  }
  return _chunk(1, 28, [
    ..._u32(strings.length),
    ..._u32(0),
    ..._u32(256),
    ..._u32(28 + offsets.length),
    ..._u32(0),
    ...offsets,
    ...data,
  ]);
}

Map<String, List<int>> apk({
  String id = 'cn.example.pine',
  String version = '2.5',
  int code = 25,
  bool resources = false,
  List<String> icons = const [],
}) {
  final strings = [
    'manifest',
    'package',
    id,
    'versionCode',
    'versionName',
    version,
    'application',
    'label',
    '松林笔记',
    'http://schemas.android.com/apk/res/android',
    'icon',
  ];
  final none = _u32(0xffffffff);
  List<int> attr(int name, int kind, int value) => [
    ..._u32(name == 1 ? 0xffffffff : 9),
    ..._u32(name),
    ...none,
    8,
    0,
    0,
    kind,
    ..._u32(value),
  ];
  List<int> tag(int name, List<int> attrs) => _chunk(0x102, 16, [
    ..._u32(1),
    ...none,
    ...none,
    ..._u32(name),
    20,
    0,
    20,
    0,
    attrs.length ~/ 20,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    ...attrs,
  ]);
  List<int> end(int name) =>
      _chunk(0x103, 16, [..._u32(1), ...none, ...none, ..._u32(name)]);
  return {
    'AndroidManifest.xml': _chunk(3, 8, [
      ..._pool(strings),
      ...tag(0, [
        ...attr(1, 3, 2),
        ...attr(3, 16, code),
        ...attr(4, resources ? 1 : 3, resources ? 0x7f010000 : 5),
      ]),
      ...tag(6, [
        ...attr(7, 3, 8),
        if (icons.isNotEmpty) ...attr(10, 1, 0x7f010001),
      ]),
      ...end(6),
      ...end(0),
    ]),
    if (resources || icons.isNotEmpty)
      'resources.arsc': _chunk(2, 12, [
        ..._u32(1),
        ..._pool([version, ...icons]),
        ..._chunk(0x200, 288, [
          ..._u32(127),
          ...List.filled(276, 0),
          ..._chunk(0x201, 24, [
            1,
            0,
            0,
            0,
            ..._u32(1),
            ..._u32(28),
            ..._u32(4),
            ..._u32(0),
            8,
            0,
            0,
            0,
            ..._u32(0),
            8,
            0,
            0,
            3,
            ..._u32(0),
          ]),
          for (final (i, _) in icons.indexed)
            ..._chunk(0x201, 36, [
              1,
              0,
              0,
              0,
              ..._u32(2),
              ..._u32(44),
              ..._u32(16),
              ...List.filled(10, 0),
              ..._u16(160 * (i + 1)),
              ...none,
              ..._u32(0),
              8,
              0,
              0,
              0,
              ..._u32(0),
              8,
              0,
              0,
              3,
              ..._u32(i + 1),
            ]),
        ]),
      ]),
    'META-INF/TEST.RSA': [
      0x30,
      14,
      6,
      9,
      42,
      134,
      72,
      134,
      247,
      13,
      1,
      7,
      2,
      0,
      0,
      0,
    ],
    'META-INF/TEST.SF': [1],
    'META-INF/MANIFEST.MF': [1],
  };
}
