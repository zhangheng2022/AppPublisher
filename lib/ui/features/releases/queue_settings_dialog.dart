import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../data/models/publishing.dart';
import '../../../data/models/release_tasks.dart';
import '../../../app/local_repositories.dart';
import '../../shared/feedback.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';

Widget queueSettingsButton(BuildContext context) => FButton(
  size: .sm,
  mainAxisSize: .min,
  variant: .outline,
  onPress: () => showQueueSettings(context),
  prefix: const Icon(FLucideIcons.settings2),
  child: const Text('队列设置'),
);

Future<void> showQueueSettings(BuildContext context) async {
  final saved = await showPublisherDialog<bool>(
    context,
    '队列设置',
    (_) => const _QueueSettings(),
    dismissible: false,
  );
  if (saved == true && context.mounted) showNotice(context, '队列设置已保存');
}

class _QueueSettings extends ConsumerStatefulWidget {
  const _QueueSettings();
  @override
  ConsumerState<_QueueSettings> createState() => _Settings();
}

class _Settings extends ConsumerState<_QueueSettings> {
  final inputs = [for (int i = 0; i < 3; i++) TextEditingController()];
  bool? increasing;
  static const limits = [(1, 20), (0, 10), (1, 3600)];
  int number(int i) => int.tryParse(inputs[i].text.trim()) ?? -1;
  bool invalid(int i) => number(i) < limits[i].$1 || number(i) > limits[i].$2;
  String? error;

  void load(QueueSettings s) {
    inputs[0].text = s.parallel.toString();
    inputs[1].text = s.retries.toString();
    inputs[2].text = s.seconds.toString();
    increasing = s.increasing;
  }

  @override
  void dispose() {
    for (final c in inputs) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(queueProvider);
    if (q != null && increasing == null) load(q.settings);
    void cancel() => Navigator.pop(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): cancel},
      child: dialogContent(
        children: [
          if (error != null) errorAlert(error!),
          if (q != null) ...[
            const Text('设置适用于所有批次。同一账号依次执行，双包算一个任务。调低上限不会中断上传。'),
            for (final (i, label) in [
              '同时执行的任务数（1–20）',
              '自动重试次数（0–10，填 0 关闭）',
              '首次重试间隔（1–3600 秒）',
            ].indexed)
              FTextField(
                autofocus: i == 0,
                control: .managed(
                  controller: inputs[i],
                  onChange: (_) => setState(() => error = null),
                ),
                error: invalid(i)
                    ? Text('请输入 ${limits[i].$1} 至 ${limits[i].$2} 的整数')
                    : null,
                label: Text(label),
                keyboardType: TextInputType.number,
              ),
            RadioOptions(
              value: increasing,
              options: const {false: '固定间隔', true: '递增间隔'},
              onChange: (grow) => setState(() => increasing = grow),
            ),
            Text(increasing! ? '重试间隔每次增至 3 倍。已安排的重试时间不变。' : '已安排的重试时间不变。'),
            Align(
              alignment: Alignment.centerLeft,
              child: FButton(
                variant: .ghost,
                mainAxisSize: .min,
                size: .sm,
                prefix: const Icon(FLucideIcons.rotateCcw),
                onPress: () => setState(() {
                  load(defaultSettings);
                  error = null;
                }),
                child: const Text('恢复默认值'),
              ),
            ),
          ] else
            const LocalDataStatus('正在打开队列…'),
        ],
        actions: [
          OptionButton('取消', false, cancel),
          if (q != null)
            OptionButton.action(
              '保存设置',
              true,
              inputs.asMap().keys.any(invalid)
                  ? null
                  : () {
                      try {
                        q.configure((
                          parallel: number(0),
                          retries: number(1),
                          seconds: number(2),
                          increasing: increasing!,
                        ));
                        Navigator.pop(context, true);
                      } catch (e) {
                        setState(
                          () =>
                              error = e is DraftError ? e.message : '保存失败，请重试',
                        );
                      }
                    },
            ),
        ],
      ),
    );
  }
}
