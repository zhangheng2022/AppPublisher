import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

typedef MenuAction = (String, IconData, VoidCallback?);

class ActionRow extends StatefulWidget {
  const ActionRow({
    required this.label,
    required this.children,
    this.more = const [],
    this.danger,
    this.alignment = .start,
    this.size = .sm,
    super.key,
  });

  final String label;
  final List<Widget> children;
  final List<MenuAction> more;
  final MenuAction? danger;
  final WrapAlignment alignment;
  final FButtonSizeVariant size;

  @override
  State<ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends State<ActionRow> {
  final trigger = FocusNode();

  @override
  void dispose() {
    trigger.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final buttons = widget.children;
    assert(buttons.isNotEmpty && buttons.length <= 2);
    Widget row(List<Widget> children) => Wrap(
      alignment: widget.alignment,
      crossAxisAlignment: .center,
      spacing: 8,
      runSpacing: 8,
      children: children,
    );
    if (widget.more.isEmpty && widget.danger == null) return row(buttons);
    final menu = _menu();
    // 窄窗换行时让“更多”跟随第二个按钮。
    return row([
      buttons.first,
      buttons.length == 2 ? row([buttons.last, menu]) : menu,
    ]);
  }

  Widget _menu() => FPopoverMenu(
    menuAnchor: .topRight,
    childAnchor: .bottomRight,
    childFocusNode: trigger,
    autofocus: true,
    semanticsLabel: widget.label,
    menuBuilder: (context, controller, _) {
      FItem item(MenuAction action, {bool destructive = false}) {
        final (title, icon, press) = action;
        return FItem(
          variant: destructive ? .destructive : .primary,
          prefix: Icon(icon),
          title: Text(title),
          enabled: press != null,
          onPress: press == null
              ? null
              : () {
                  controller.hide(animated: false);
                  trigger.requestFocus();
                  press();
                },
        );
      }

      return [
        if (widget.more.isNotEmpty)
          FItemGroup(
            intrinsicWidth: true,
            children: [for (final action in widget.more) item(action)],
          ),
        if (widget.danger case final danger?)
          FItemGroup(
            intrinsicWidth: true,
            children: [item(danger, destructive: true)],
          ),
      ];
    },
    builder: (_, controller, _) => FTooltip(
      tipBuilder: (_, _) => Text(widget.label),
      child: FButton.icon(
        size: widget.size,
        focusNode: trigger,
        semanticsLabel: widget.label,
        onPress: controller.toggle,
        child: const Icon(FLucideIcons.ellipsis),
      ),
    ),
  );
}
