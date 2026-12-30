import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'feedback.dart';

class ConfirmRemoval extends StatefulWidget {
  const ConfirmRemoval(
    this.label,
    this.description,
    this.onConfirm, {
    super.key,
  });
  final String label, description;
  final VoidCallback? onConfirm;

  @override
  State<ConfirmRemoval> createState() => _ConfirmRemovalState();
}

class _ConfirmRemovalState extends State<ConfirmRemoval> {
  @override
  Widget build(BuildContext context) => FButton(
    mainAxisSize: .min,
    size: .sm,
    variant: .ghost,
    onPress: widget.onConfirm == null
        ? null
        : () async {
            final description = widget.description;
            if (await confirmAction(context, widget.label, description) &&
                mounted &&
                description == widget.description) {
              widget.onConfirm?.call();
            }
          },
    child: Text(
      widget.label,
      style: TextStyle(color: context.theme.colors.error),
    ),
  );
}
