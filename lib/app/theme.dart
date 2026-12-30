import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

extension PublisherColors on FColors {
  Color get warning =>
      brightness == .dark ? const Color(0xFFFFBD75) : const Color(0xFF924000);

  Color get success =>
      brightness == .dark ? const Color(0xFF65D6A0) : const Color(0xFF047857);
}

FThemeData desktopTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark
      ? FColors.neutralDark
      : FColors.neutralLight;
  final typeface = FTypeface.inherit(
    colors: colors,
    touch: false,
    fontFamilyFallback: const ['Microsoft YaHei', 'PingFang SC'],
  );
  final typography = FTypography(
    display: typeface.copyWith(
      md: typeface.md.copyWith(fontSize: 16, height: 1.4, fontWeight: .w600),
      lg: typeface.lg.copyWith(fontSize: 16, height: 1.4, fontWeight: .w600),
      xl: typeface.xl.copyWith(fontSize: 20, height: 1.3, fontWeight: .w700),
      xl2: typeface.xl2.copyWith(fontSize: 24, height: 1.3, fontWeight: .w700),
    ),
    body: typeface.copyWith(
      xs: typeface.xs.copyWith(fontSize: 12, height: 1.4),
      sm: typeface.sm.copyWith(fontSize: 13, height: 1.4),
      md: typeface.md.copyWith(fontSize: 14, height: 1.5),
      lg: typeface.lg.copyWith(fontSize: 16, height: 1.4),
    ),
  );
  const radii = FBorderRadius(
    md: BorderRadius.all(Radius.circular(8)),
    lg: BorderRadius.all(Radius.circular(12)),
  );
  final style =
      FStyle.inherit(
        colors: colors,
        typography: typography,
        touch: false,
      ).copyWith(
        borderRadius: radii,
        focusedOutlineStyle: .delta(borderRadius: radii.md),
        pagePadding: .value(const EdgeInsets.fromLTRB(32, 24, 32, 32)),
      );
  return FThemeData(
    colors: colors,
    touch: false,
    typography: typography,
    style: style,
  );
}
