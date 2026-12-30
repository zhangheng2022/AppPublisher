import 'package:app_publisher/app/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

void main() {
  for (final palette in [FColors.neutralLight, FColors.neutralDark]) {
    test('桌面主题的主操作和键盘焦点沿用 Forui Neutral ${palette.brightness.name}', () {
      final theme = desktopTheme(palette.brightness);
      expect(theme.colors, palette);
      final primary = theme.buttonStyles.primary;
      final button = primary.md.decoration.resolve({}) as ShapeDecoration;
      expect(button.color, palette.primary);
      expect(
        primary.md.contentStyle.textStyle.resolve({}).color,
        palette.primaryForeground,
      );
      expect(theme.style.focusedOutlineStyle.color, palette.primary);
      expect(primary.sm.contentStyle.constraints.minHeight, 32);
      expect(primary.md.contentStyle.constraints.minHeight, 36);
      expect(theme.textFieldStyles.md.constraints.minHeight, 36);
      expect(theme.typography.display.xl2.fontSize, 24);
      expect(theme.typography.body.md.fontSize, 14);
    });
  }
}
