import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

extension PublisherColors on FColors {
  Color get warning =>
      brightness == .dark ? const Color(0xFFFFBD75) : const Color(0xFF924000);

  Color get success =>
      brightness == .dark ? const Color(0xFF65D6A0) : const Color(0xFF047857);
}

FThemeData desktopTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = dark
      ? FColors.neutralDark
      : FColors.neutralLight.copyWith(mutedForeground: const Color(0xFF696969));
  final typeface = FTypeface.inherit(
    colors: colors,
    touch: false,
    fontFamilyFallback: const ['Microsoft YaHei', 'PingFang SC'],
  );
  final typography = FTypography(
    display: typeface,
    body: typeface.copyWith(
      xs: typeface.xs.copyWith(height: 1.45),
      sm: typeface.sm.copyWith(height: 1.4),
    ),
  );
  final style = FStyle.inherit(
    colors: colors,
    typography: typography,
    touch: false,
  );
  return FThemeData(
    colors: colors,
    touch: false,
    typography: typography,
    style: style,
    buttonStyles: FButtonStyles.inherit(
      colors: colors.copyWith(
        primary: dark ? const Color(0xFFFF984F) : const Color(0xFFA73500),
        border: dark ? const Color(0xFF717171) : const Color(0xFF898989),
        card: colors.secondary,
        secondary: dark ? const Color(0xFF383838) : const Color(0xFFE4E4E4),
        destructive: dark ? const Color(0xFFFF8585) : const Color(0xFFB91C1C),
        hoverLighten: 0.055,
        disabledOpacity: 0.65,
      ),
      typography: typography,
      style: style,
      touch: false,
    ),
  );
}
