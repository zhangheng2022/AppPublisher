import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

class OptionButton extends StatelessWidget {
  const OptionButton(this.label, this.selected, this.choose, {super.key});
  final String label;
  final bool selected;
  final VoidCallback? choose;
  @override
  Widget build(BuildContext context) => FButton(
    selected: selected,
    mainAxisSize: .min,
    size: .sm,
    variant: selected ? .primary : .outline,
    onPress: choose,
    child: Text(label),
  );
}
