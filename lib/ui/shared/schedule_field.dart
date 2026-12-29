import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../data/models/publishing.dart';
import 'option_button.dart';

class ScheduleField extends StatelessWidget {
  const ScheduleField(this.fields, this.edit, {super.key});
  final Map<String, String> fields;
  final void Function(VoidCallback)? edit;

  @override
  Widget build(BuildContext context) {
    final time = fields[releaseTimeKey] ?? '';
    final verified = fields[scheduleVerifiedKey] == time;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        FTextField(
          label: const Text('预约上架 · 北京时间 UTC+08:00'),
          hint: 'YYYY-MM-DD HH:mm',
          readOnly: edit == null,
          control: .managed(
            initial: TextEditingValue(text: time),
            onChange: (v) => edit?.call(() {
              fields[releaseTimeKey] = v.text.trim();
              fields.remove(scheduleVerifiedKey);
            }),
          ),
        ),
        const Text('现在提审，由商店安排上架。审核和分发可能延迟。请核对商店后台的账号资格和提前量。'),
        OptionButton(
          verified ? '已核实预约条件' : '我已核实此应用和时间支持预约',
          verified,
          edit == null || releaseInstant(time) == null
              ? null
              : () => edit!(() {
                  if (verified) {
                    fields.remove(scheduleVerifiedKey);
                  } else {
                    fields[scheduleVerifiedKey] = time;
                  }
                }),
        ),
      ],
    );
  }
}
