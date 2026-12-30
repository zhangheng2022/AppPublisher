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
    child: Flexible(child: Text(label)),
  );
}

class RadioOptions<T> extends StatelessWidget {
  const RadioOptions({
    required this.value,
    required this.options,
    required this.onChange,
    this.optionWidth = 164,
    super.key,
  });
  final double optionWidth;
  final T? value;
  final Map<T, String> options;
  final ValueChanged<T>? onChange;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 18,
    runSpacing: 12,
    children: [
      for (final entry in options.entries)
        SizedBox(
          key: ValueKey(entry.key),
          width: MediaQuery.textScalerOf(context).scale(optionWidth),
          child: FRadio(
            label: Text(entry.value),
            value: value == entry.key,
            enabled: onChange != null,
            onChange: (selected) {
              if (selected) onChange?.call(entry.key);
            },
          ),
        ),
    ],
  );
}
