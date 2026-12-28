import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../test/data/fixtures/package_fixtures.dart';
import '../../test/data/fixtures/live_fixture.dart';

// Keep fixture generation outside the measured Dart process.
Future<File> generate(Directory root, int mib, String abi) async {
  final ios = abi.isEmpty;
  final file = zip(
    '${root.path}/${ios ? "包.ipa" : "$abi.apk"}',
    ios
        ? ipa()
        : {
            ...apk(),
            'lib/$abi/app.so': [1],
          },
  );
  final result = await Process.run('python', [
    '-c',
    '''
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'a') as archive:
    with archive.open('Payload/Pine.app/data' if sys.argv[1].endswith('.ipa') else 'assets/data','w') as dest:
        block = bytes(range(256))*4096
        for _ in range(int(sys.argv[2])):
            dest.write(block)
''',
    file.path,
    '$mib',
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return file;
}

Future<void> measure(int mib, int run, {bool dual = false}) async {
  final f = LiveFixture()
    ..isolateReader = true
    ..open();
  final repo = f.packages;
  final watch = Stopwatch()..start();
  final data = <String, Object>{'mib': mib, 'run': run, 'dual': dual};
  int lag = 0, prev = 0, peak = 0;
  void sample() {
    final at = watch.elapsedMilliseconds;
    if (at - prev > lag) lag = at - prev;
    prev = at;
    final rss = ProcessInfo.currentRss;
    if (rss > peak) peak = rss;
  }

  Future<void> timed(String label, Future<void> Function() work) async {
    prev = watch.elapsedMilliseconds;
    final start = prev;
    peak = ProcessInfo.currentRss;
    final base = peak;
    final timer = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => sample(),
    );
    try {
      await work();
    } finally {
      timer.cancel();
      sample();
    }
    data[label] = prev - start;
    data['${label}Peak'] = peak;
    data['${label}Delta'] = peak - base;
  }

  try {
    final sources = [
      for (final abi in dual ? ['armeabi-v7a', 'arm64-v8a'] : [''])
        await generate(f.root, mib, abi),
    ];
    final paths = sources.map((s) => s.path).toList();
    final bytes = sources.fold(0, (n, s) => n + s.lengthSync());
    data['bytes'] = bytes;
    int maxStaging = 0;
    int cancel = 0, parseStart = 0, parseMs = 0;
    repo.changed = () {
      final item = repo.state.batch.first;
      if ((item.progress ?? 0) > 0.15 && cancel == 0) {
        cancel = watch.elapsedMicroseconds;
        repo.cancel();
      }
    };
    await repo.importFiles([paths.first]);
    expect(repo.state.batch.single.status, '已取消');
    expect(f.store.staging.existsSync(), isFalse);
    data['cancelUs'] = watch.elapsedMicroseconds - cancel;
    repo.changed = () {
      final parsing = repo.state.batch.any((i) => i.status == '解析与校验');
      if (parsing && parseStart == 0) {
        parseStart = watch.elapsedMicroseconds;
        final size = f.store.staging.lengthSync();
        if (size > maxStaging) maxStaging = size;
      }
      if (!parsing && parseStart > 0) {
        parseMs += watch.elapsedMicroseconds - parseStart;
        parseStart = 0;
      }
    };
    await timed('import', () => repo.importFiles(paths));
    data['parseUs'] = parseMs;
    data['stagingBytes'] = maxStaging;
    expect(
      maxStaging,
      sources.map((s) => s.lengthSync()).reduce((a, b) => a > b ? a : b),
    );
    for (final item in repo.state.batch) {
      expect(item.hash, isNotNull, reason: item.status);
      if (f.repo.library.find(item.hash!)!.appId == null) {
        repo.confirm(item.hash!, name: '松林笔记');
      }
    }
    final draft = f.repo.read(1)..notes = '测试更新';
    draft.rows.add(
      await f.bind(
        dual ? Market.oppo : Market.apple,
        f.repo.library.packages.first,
      ),
    );
    f.repo.save(draft);
    await timed('preflight', () async {
      final report = await f.repo.check(1);
      expect(
        report.included,
        hasLength(1),
        reason: report.results.first.errors.join(),
      );
      expect(report.results.first.files, hasLength(paths.length));
    });
    final files = f.repo.library.packages;
    final transfer = [
      for (final item in files)
        TransferFile(
          item.hash,
          item.filename,
          'single',
          item.info.version,
          item.info.build,
          f.store.copy(item.hash).lengthSync(),
        ),
    ];
    expect(transfer.fold<int>(0, (n, file) => n + file.size), bytes);
    data['cacheBytes'] = bytes;
    int received = 0;
    final cancelTimer = Stopwatch();
    await for (final chunk in PackageBody(
      transfer.first,
      f.store.copy(transfer.first.hash),
      (_, _) {},
    ).read()) {
      expect(chunk.length, lessThan(transfer.first.size));
      cancelTimer.start();
      break;
    }
    data['streamCancelUs'] = cancelTimer.elapsedMicroseconds;
    final client = MockClient.streaming((request, stream) async {
      int count = 0;
      await for (final chunk in stream) {
        count += chunk.length;
      }
      expect(count, request.contentLength);
      received += count;
      return http.StreamedResponse(const Stream.empty(), 200);
    });
    Future<void> send() async {
      for (final file in transfer) {
        var progress = 0;
        final body = PackageBody(
          file,
          f.store.copy(file.hash),
          (_, offset) => progress = offset,
        );
        final request = http.StreamedRequest(
          'PUT',
          Uri.https('offline.invalid', '/file'),
        )..contentLength = file.size;
        final response = client.send(request);
        await request.sink.addStream(body.read());
        await request.sink.close();
        expect((await response).statusCode, 200);
        expect(progress, file.size);
      }
    }

    for (final workers in [1, 3]) {
      received = 0;
      await timed(
        'stream$workers',
        () => Future.wait([for (var i = 0; i < workers; i++) send()]),
      );
      expect(received, bytes * workers);
      data['received$workers'] = received;
    }
    client.close();
    data['maxTickMs'] = lag;
    stdout.writeln('M8_METRIC ${jsonEncode(data)}');
  } finally {
    await f.dispose();
  }
}

void main() {
  test('大文件导入、预检、取消和并发流式发送', () async {
    await measure(8, 0);
    const onlyGiB = bool.fromEnvironment('M8_GIB');
    for (final size in onlyGiB ? [1024] : [128, 1024, 512, 256]) {
      for (int run = 1; run <= 3; run++) {
        await measure(size, run, dual: size == 256);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 45)));
}
