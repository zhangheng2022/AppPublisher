import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

void showNotice(BuildContext context, String text, {bool warning = false}) {
  final area = context.findAncestorStateOfType<_NoticeAreaState>()!;
  area._add();
  showRawFToast(
    context: context,
    onDismiss: area._remove,
    alignment: .topCenter,
    duration: const Duration(seconds: 3),
    builder: (context, _) {
      final toast = FToast(
        style: area.widget.wide
            ? const .context()
            : .delta(
                padding: .value(
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                ),
              ),
        icon: Icon(
          warning ? FLucideIcons.circleAlert : FLucideIcons.circleCheck,
        ),
        title: Semantics(liveRegion: true, child: Text(text)),
      );
      if (area.widget.wide) return toast;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: area._height),
        child: SingleChildScrollView(primary: false, child: toast),
      );
    },
  );
}

class NoticeArea extends StatefulWidget {
  const NoticeArea({required this.wide, required this.child, super.key});

  final bool wide;
  final Widget child;

  @override
  State<NoticeArea> createState() => _NoticeAreaState();
}

class _NoticeAreaState extends State<NoticeArea> {
  int _active = 0;

  // 窄窗给提示和正文分配相同的边界，长提示在自己的区域内滚动。
  double get _height => 12 + MediaQuery.textScalerOf(context).scale(22);

  void _add() => setState(() => _active++);

  void _remove() {
    if (mounted) setState(() => _active--);
  }

  @override
  Widget build(BuildContext context) {
    final compact = !widget.wide;
    return FToaster(
      style: compact
          ? .delta(
              padding: .value(const EdgeInsets.symmetric(horizontal: 8)),
              expandBehavior: .disabled,
              max: 1,
            )
          : const .context(),
      child: Column(
        children: [
          if (compact && _active > 0) SizedBox(height: _height),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}

Widget errorAlert(String message) =>
    FAlert(variant: .destructive, title: Text(message));

Future<T?> showPublisherDialog<T>(
  BuildContext context,
  String title,
  WidgetBuilder body, {
  bool dismissible = true,
}) => showFDialog<T>(
  context: context,
  useRootNavigator: true,
  barrierDismissible: dismissible,
  builder: (context, style, animation) => FDialog(
    animation: animation,
    semanticsLabel: title,
    style: .delta(insetPadding: .value(const EdgeInsets.all(12))),
    builder: (context, _) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Text(title, style: context.theme.typography.display.md),
          Flexible(child: body(context)),
        ],
      ),
    ),
  ),
);

Widget dialogContent({
  required List<Widget> children,
  required List<Widget> actions,
}) {
  final buttons = Wrap(
    alignment: WrapAlignment.end,
    spacing: 8,
    runSpacing: 8,
    children: actions,
  );
  final content = Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: children,
  );
  return LayoutBuilder(
    builder: (context, bounds) {
      if (bounds.maxHeight < 160 || bounds.maxWidth < 240) {
        return SingleChildScrollView(
          primary: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [content, buttons],
          ),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Flexible(
            child: SingleChildScrollView(primary: false, child: content),
          ),
          buttons,
        ],
      );
    },
  );
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String description, {
  String? action,
  String cancel = '取消',
  bool destructive = true,
}) async {
  final confirmed = await showPublisherDialog<bool>(
    context,
    title,
    (dialog) => dialogContent(
      children: [Text(description)],
      actions: [
        FButton(
          mainAxisSize: .min,
          variant: .outline,
          onPress: () => Navigator.pop(dialog),
          child: Text(cancel),
        ),
        FButton(
          mainAxisSize: .min,
          variant: destructive ? .destructive : .primary,
          onPress: () => Navigator.pop(dialog, true),
          child: Text(action ?? '确认$title'),
        ),
      ],
    ),
  );
  return confirmed == true && context.mounted;
}

Future<void> showDetails(
  BuildContext context,
  String title,
  List<String> lines,
) => showPublisherDialog<void>(
  context,
  title,
  (dialog) => dialogContent(
    children: [
      if (lines.isEmpty) const Text('暂无记录'),
      for (final line in lines) Text(line),
    ],
    actions: [
      FButton(
        mainAxisSize: .min,
        variant: .outline,
        onPress: () => Navigator.pop(dialog),
        child: const Text('关闭'),
      ),
    ],
  ),
);
