import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'home_page.dart';

void main() => runApp(const AppPublisher());

class AppPublisher extends StatelessWidget {
  const AppPublisher({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? FColors.neutralDark
        : FColors.neutralLight;
    final typeface = FTypeface.inherit(
      colors: colors,
      touch: false,
      fontFamilyFallback: const ['Microsoft YaHei', 'PingFang SC'],
    );
    final theme = FThemeData(
      colors: colors,
      touch: false,
      typography: FTypography(display: typeface, body: typeface),
    );

    return MaterialApp(
      title: 'AppPublisher',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: FLocalizations.localizationsDelegates,
      supportedLocales: FLocalizations.supportedLocales,
      theme: theme.toApproximateMaterialTheme(),
      builder: (context, child) => FTheme(data: theme, child: child!),
      home: const HomePage(),
    );
  }
}
