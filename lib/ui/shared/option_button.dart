import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

class OptionButton extends StatelessWidget {
  const OptionButton(this.label, this.selected, this.choose, {super.key})
    : primary = false;
  const OptionButton.action(this.label, this.primary, this.choose, {super.key})
    : selected = false;
  final String label;
  final bool selected, primary;
  final VoidCallback? choose;
  @override
  Widget build(BuildContext context) => FButton(
    selected: selected,
    mainAxisSize: .min,
    size: .sm,
    variant: primary
        ? .primary
        : selected
        ? .secondary
        : .outline,
    prefix: selected ? const Icon(FLucideIcons.check) : null,
    onPress: choose,
    child: Text(label),
  );
}
