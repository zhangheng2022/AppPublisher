import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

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
  bool confirming = false;
  @override
  Widget build(BuildContext context) {
    if (!confirming) {
      return FButton(
        mainAxisSize: .min,
        size: .sm,
        variant: .ghost,
        onPress: widget.onConfirm == null
            ? null
            : () => setState(() => confirming = true),
        child: Text(
          widget.label,
          style: TextStyle(color: context.theme.colors.error),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(widget.description),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: () => setState(() => confirming = false),
              child: const Text('取消'),
            ),
            FButton(
              mainAxisSize: .min,
              variant: .destructive,
              onPress: widget.onConfirm == null
                  ? null
                  : () {
                      setState(() => confirming = false);
                      widget.onConfirm!();
                    },
              child: Text('确认${widget.label}'),
            ),
          ],
        ),
      ],
    );
  }
}
