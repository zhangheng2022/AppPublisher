import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/services/database/package_store.dart';
import 'package:app_publisher/main.dart' show DesktopSession;
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../test/data/fixtures/account_fixtures.dart';

// Separate entry point. No store access, device vault or installed library.
Future<void> main() async {
  if (Platform.environment['APP_PUBLISHER_OFFLINE'] != '1') exit(2);
  void mark(String stage) {
    if (Platform.environment['APP_PUBLISHER_EXIT_MARKER'] case final path?) {
      File(path).writeAsStringSync(stage);
    }
  }

  mark('dart');
  WidgetsFlutterBinding.ensureInitialized();
  Timer(const Duration(seconds: 40), () => exit(3));
  final root = Directory.systemTemp.createTempSync('draft-exit-');
  final store = PackageStore.open(root);
  mark('store');
  final db = store.tasks.db;
  db.execute("INSERT INTO apps(id,name,created) VALUES(1,'退出验证',1)");
  final local = LocalRepositories(store, MemoryVault());
  final scope = ProviderContainer(
    overrides: [localRepositories.overrideWith((_) => local)],
  );
  runApp(
    UncontrolledProviderScope(container: scope, child: const DesktopSession()),
  );
  await scope.read(localRepositories.future);
  await WidgetsBinding.instance.endOfFrame;
  if (Platform.isWindows) {
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  }
  mark('frame');
  final vm = scope.read(publishProvider(1));
  const input = '未保存的通用说明';
  db.execute(
    "CREATE TRIGGER fail BEFORE UPDATE ON drafts BEGIN SELECT RAISE(ABORT,'disk full'); END",
  );
  vm.editNotes(input);
  vm.save();
  if (!vm.unsaved) exit(4);
  final driver = Platform.isMacOS
      ? DynamicLibrary.open('${Platform.resolvedExecutable}.test.dylib')
            .lookupFunction<Void Function(Int32), void Function(int)>(
              'driveWindow',
            )
      : null;
  void step(int number) {
    if (driver != null) {
      driver(number);
    } else {
      File('${root.parent.path}/step-$number').writeAsStringSync(root.path);
    }
  }

  if (Platform.isMacOS) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  step(1);
  final router = scope.read(routerProvider);
  while (router.routerDelegate.currentConfiguration.uri.path != '/publish/1') {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (!vm.unsaved ||
      vm.draft.notes != input ||
      local.publishing.read(1).notes.isNotEmpty) {
    exit(5);
  }
  db.execute('DROP TRIGGER fail');
  vm.addListener(() {
    if (!vm.unsaved && local.publishing.read(1).notes == input) step(3);
  });
  step(2);
}
