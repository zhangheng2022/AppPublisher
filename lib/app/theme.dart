import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

FThemeData desktopTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark
      ? FColors.neutralDark
      : FColors.neutralLight;
  final typeface = FTypeface.inherit(
    colors: colors,
    touch: false,
    fontFamilyFallback: const ['Microsoft YaHei', 'PingFang SC'],
  );
  return FThemeData(
    colors: colors,
    touch: false,
    typography: FTypography(
      display: typeface,
      body: typeface.copyWith(
        xs: typeface.xs.copyWith(height: 1.45),
        sm: typeface.sm.copyWith(height: 1.4),
      ),
    ),
  );
}
