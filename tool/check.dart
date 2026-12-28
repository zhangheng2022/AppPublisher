import 'dart:io';

Future<void> main() async {
  const checks = [
    [
      'dart',
      'format',
      '--output=none',
      '--set-exit-if-changed',
      'lib',
      'test',
      'tool',
    ],
    ['flutter', 'analyze', '--no-pub', '--fatal-infos'],
    ['flutter', 'test', '--no-pub'],
  ];

  for (final command in checks) {
    stdout.writeln('> ${command.join(' ')}');
    final process = await Process.start(
      command.first,
      command.sublist(1),
      runInShell: Platform.isWindows,
      mode: ProcessStartMode.inheritStdio,
    );
    final result = await process.exitCode;
    if (result != 0) {
      stderr.writeln('${command.first} ${command[1]} failed ($result)');
      exitCode = result;
      return;
    }
  }
}
