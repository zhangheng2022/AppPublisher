import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../data/models/publishing.dart';
import 'option_button.dart';

class ReleaseOptions extends StatelessWidget {
  const ReleaseOptions({
    required this.manual,
    required this.value,
    required this.onChange,
    super.key,
  });

  final bool manual;
  final PublishAction value;
  final ValueChanged<PublishAction>? onChange;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(
        '上架方式',
        style: context.theme.typography.body.md.copyWith(fontWeight: .w600),
      ),
      RadioOptions(
        value: value,
        options: {
          if (manual) PublishAction.manual: '手动上架',
          PublishAction.automatic: '审核通过后自动上架',
          PublishAction.scheduled: '商店预约上架',
        },
        onChange: onChange,
      ),
    ],
  );
}

class ScheduleField extends StatelessWidget {
  const ScheduleField(this.fields, this.edit, {super.key});
  final Map<String, String> fields;
  final void Function(VoidCallback)? edit;

  @override
  Widget build(BuildContext context) {
    final time = fields[releaseTimeKey] ?? '';
    final valid = releaseInstant(time) != null;
    final verified = valid && fields[scheduleVerifiedKey] == time;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        FTextField(
          label: const Text('预约上架 · 北京时间 UTC+08:00'),
          hint: 'YYYY-MM-DD HH:mm',
          error: time.isNotEmpty && !valid
              ? const Text('请输入有效的北京时间，例如 2030-06-01 10:30')
              : null,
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
        FCheckbox(
          label: Text(verified ? '已核实预约条件' : '我已核实此应用和时间支持预约'),
          value: verified,
          enabled: edit != null && valid,
          onChange: (checked) => edit?.call(() {
            if (checked) {
              fields[scheduleVerifiedKey] = time;
            } else {
              fields.remove(scheduleVerifiedKey);
            }
          }),
        ),
      ],
    );
  }
}
