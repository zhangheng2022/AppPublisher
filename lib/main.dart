import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/router.dart';
import 'ui/features/publish/publish_view_model.dart';
import 'app/local_repositories.dart';
import 'ui/features/updates/update_controller.dart';

void main(List<String> args) {
  if (Platform.isWindows && args.contains('--verify-update')) {
    // Prove the new Flutter engine can render before opening or migrating user data.
    runApp(const SizedBox.shrink());
    WidgetsBinding.instance.addPostFrameCallback((_) => exit(42));
    return;
  }
  runApp(const ProviderScope(child: DesktopSession()));
}

class DesktopSession extends ConsumerStatefulWidget {
  const DesktopSession({super.key});
  @override
  ConsumerState<DesktopSession> createState() => _SessionState();
}

class _SessionState extends ConsumerState<DesktopSession> {
  late final UpdateController updates;
  late final AppLifecycleListener lifecycle;
  bool _key(KeyEvent event) {
    updates.activity();
    return false;
  }

  @override
  void initState() {
    super.initState();
    updates = ref.read(updatesProvider);
    updates.navigationReady = () =>
        mounted && canInstallUpdate(ref.read(routerProvider));
    updates.start();
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        final blocked = saveOpenDrafts(ref.read(openDrafts));
        if (blocked == null) return AppExitResponse.exit;
        if (blocked.unsaved && !blocked.busy) {
          final router = ref.read(routerProvider);
          final path = '/publish/${blocked.appId}';
          if (router.routerDelegate.currentConfiguration.uri.path != path) {
            router.go(path);
          }
        }
        // An exit from the tray or menu bar can leave the editor hidden.
        try {
          await const OptionalMethodChannel('app_publisher/window')
              .invokeMethod<void>('restore');
        } on PlatformException {
          // A window error must never allow an unsaved draft to be discarded.
        }
        return AppExitResponse.cancel;
      },
    );
    HardwareKeyboard.instance.addHandler(_key);
    ref.listenManual(localRepositories, (_, next) {
      next.value?.queue.start();
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    updates.navigationReady = null;
    lifecycle.dispose();
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => updates.activity(),
    onPointerHover: (_) => updates.activity(),
    onPointerMove: (_) => updates.activity(),
    onPointerSignal: (_) => updates.activity(),
    child: const AppPublisher(),
  );
}
