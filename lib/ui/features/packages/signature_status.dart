import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/models/packages.dart';

IconData signatureIcon(Signature status) => switch (status) {
  Signature.verified => FLucideIcons.shieldCheck,
  Signature.detected => FLucideIcons.triangleAlert,
  _ => FLucideIcons.shieldX,
};

class SignatureStatus extends StatelessWidget {
  const SignatureStatus(
    this.signature, {
    this.dual = false,
    this.accepted = false,
    super.key,
  });

  final Verification signature;
  final bool dual, accepted;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final status = signature.status;
    final missingSigner =
        dual && signature.signer == null && status == Signature.verified;
    final caution = status == Signature.detected || missingSigner;
    final color = status.blocked
        ? theme.colors.error
        : caution
        ? theme.colors.foreground
        : theme.colors.mutedForeground;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Icon(
          missingSigner ? FLucideIcons.triangleAlert : signatureIcon(status),
          size: 14,
          color: color,
        ),
        Flexible(
          child: Text(
            [
              status.label,
              if (missingSigner) '无法核对双包签名身份',
              if (caution && accepted) '风险已确认',
            ].join(' · '),
            style: theme.typography.body.sm.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
