import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/models/release_tasks.dart';

class BatchBadge extends StatelessWidget {
  const BatchBadge(this.group, {super.key});
  final BatchGroup group;

  @override
  Widget build(BuildContext context) => FBadge(
    variant: group == BatchGroup.attention ? .primary : .secondary,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Icon(
          switch (group) {
            BatchGroup.attention => FLucideIcons.circleAlert,
            BatchGroup.running => FLucideIcons.clock,
            BatchGroup.finished => FLucideIcons.history,
          },
          size: 14,
          color: group == BatchGroup.attention
              ? context.theme.colors.primaryForeground
              : context.theme.colors.secondaryForeground,
        ),
        Text(group.label),
      ],
    ),
  );
}
