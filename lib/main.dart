import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'ui/local_repositories.dart';

void main() => runApp(const ProviderScope(child: _DesktopSession()));

class _DesktopSession extends ConsumerStatefulWidget {
  const _DesktopSession();
  @override
  ConsumerState<_DesktopSession> createState() => _SessionState();
}

class _SessionState extends ConsumerState<_DesktopSession> {
  @override
  void initState() {
    super.initState();
    ref.listenManual(localRepositories, (_, next) {
      next.value?.packages.queue.start();
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) => const AppPublisher();
}
