import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/publishing.dart';
import '../../../data/models/release_tasks.dart';
import '../../../app/local_repositories.dart';
import '../../publisher_shell.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';

class QueueSettingsPage extends ConsumerStatefulWidget {
  const QueueSettingsPage({super.key});
  @override
  ConsumerState<QueueSettingsPage> createState() => _Settings();
}

class _Settings extends ConsumerState<QueueSettingsPage> {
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
    return PublisherPage(
      title: '队列设置',
      backTo: '/releases',
      maxWidth: 760,
      children: [
        if (q != null) ...[
          TaskPanel(
            spacing: 0,
            children: [
              const DetailRow(
                icon: Icon(FLucideIcons.layers),
                title: '并发与重试',
                description: '设置适用于所有批次。同一账号依次执行，双包算一个任务。调低上限不会中断上传。',
              ),
              for (final (i, label) in [
                '同时执行的任务数（1–20）',
                '自动重试次数（0–10，填 0 关闭）',
                '首次重试间隔（1–3600 秒）',
              ].indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: FTextField(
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
                ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OptionButton(
                    '固定间隔',
                    !increasing!,
                    () => setState(() => increasing = false),
                  ),
                  OptionButton(
                    '递增间隔',
                    increasing!,
                    () => setState(() => increasing = true),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(increasing! ? '重试间隔每次增至 3 倍。已安排的重试时间不变。' : '已安排的重试时间不变。'),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: context.theme.colors.error),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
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
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go('/releases');
                          }
                        } catch (e) {
                          setState(
                            () => error = e is DraftError
                                ? e.message
                                : '保存失败，请重试',
                          );
                        }
                      },
              ),
              OptionButton(
                '恢复默认值',
                false,
                () => setState(() {
                  load(defaultSettings);
                  error = null;
                }),
              ),
            ],
          ),
        ] else
          const Text('正在打开队列…'),
      ],
    );
  }
}
