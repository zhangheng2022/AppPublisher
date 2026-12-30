import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

void showNotice(BuildContext context, String text, {bool warning = false}) {
  showFToast(
    context: context,
    alignment: .topCenter,
    duration: const Duration(seconds: 3),
    icon: Icon(warning ? FLucideIcons.circleAlert : FLucideIcons.circleCheck),
    title: Semantics(liveRegion: true, child: Text(text)),
  );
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
          Text(
            title,
            style: context.theme.typography.display.md.copyWith(
              fontWeight: .w600,
            ),
          ),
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
