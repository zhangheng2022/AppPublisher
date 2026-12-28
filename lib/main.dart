import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'ui/local_repositories.dart';
import 'ui/features/updates/update_controller.dart';

void main(List<String> args) {
  if (Platform.isWindows && args.contains('--verify-update')) {
    // Prove the new Flutter engine can render before opening or migrating user data.
    runApp(const SizedBox.shrink());
    WidgetsBinding.instance.addPostFrameCallback((_) => exit(42));
    return;
  }
  runApp(const ProviderScope(child: _DesktopSession()));
}

class _DesktopSession extends ConsumerStatefulWidget {
  const _DesktopSession();
  @override
  ConsumerState<_DesktopSession> createState() => _SessionState();
}

class _SessionState extends ConsumerState<_DesktopSession> {
  late final UpdateController updates;
  bool _key(KeyEvent event) {
    updates.activity();
    return false;
  }

  @override
  void initState() {
    super.initState();
    updates = ref.read(updatesProvider)..start();
    HardwareKeyboard.instance.addHandler(_key);
    ref.listenManual(localRepositories, (_, next) {
      next.value?.packages.queue.start();
    }, fireImmediately: true);
  }

  @override
  void dispose() {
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
