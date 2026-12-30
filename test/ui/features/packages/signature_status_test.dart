import 'package:app_publisher/app/theme.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/ui/features/packages/signature_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('签名状态明确区分风险确认和禁止发布 · ${brightness.name}', (tester) async {
      final theme = desktopTheme(brightness);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: FTheme(
            data: theme,
            child: Center(
              child: SizedBox(
                width: 160,
                child: Column(
                  children: [
                    for (final status in Signature.values)
                      SignatureStatus((
                        status: status,
                        signer: null,
                      ), accepted: true),
                    const SignatureStatus((
                      status: Signature.verified,
                      signer: null,
                    ), dual: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byIcon(FLucideIcons.shieldCheck), findsOneWidget);
      expect(find.byIcon(FLucideIcons.triangleAlert), findsNWidgets(2));
      expect(find.textContaining('无法核对双包签名身份'), findsOneWidget);
      expect(find.textContaining('风险已确认'), findsOneWidget);
      for (final status in Signature.values.where((s) => s.blocked)) {
        final text = tester.widget<Text>(find.text(status.label));
        expect(text.style?.color, theme.colors.error);
      }
    });
  }
}
