import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'router.dart';
import 'theme.dart';

class AppPublisher extends ConsumerWidget {
  const AppPublisher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = desktopTheme(MediaQuery.platformBrightnessOf(context));
    return MaterialApp.router(
      title: 'AppPublisher',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: FLocalizations.localizationsDelegates,
      supportedLocales: FLocalizations.supportedLocales,
      theme: theme.toApproximateMaterialTheme(),
      builder: (context, child) => FTheme(
        data: theme,
        child: FToaster(child: child!),
      ),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
