import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('格式不合规时检查立即失败且不改写源码', () async {
    final root = await Directory.systemTemp.createTemp('app_publisher_check_');
    addTearDown(() => root.delete(recursive: true));
    for (final dir in ['lib', 'test', 'tool']) {
      await Directory('${root.path}/$dir').create();
    }
    const source = 'void main(){}';
    final file = await File('${root.path}/lib/main.dart').writeAsString(source);

    final result = await Process.run(
      'dart',
      [File('tool/check.dart').absolute.path],
      workingDirectory: root.path,
      runInShell: Platform.isWindows,
    );

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('dart format failed'));
    expect(result.stdout, isNot(contains('flutter analyze')));
    expect(await file.readAsString(), source);
  });
}
