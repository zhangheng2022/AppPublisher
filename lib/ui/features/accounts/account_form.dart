import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/accounts.dart';
import 'accounts_page.dart';
import 'accounts_view_model.dart';

class AccountForm extends StatelessWidget {
  const AccountForm({this.channel, this.id, super.key});
  final Market? channel;
  final int? id;
  @override
  Widget build(BuildContext context) =>
      AccountPage(id == null ? '添加账号' : '编辑账号', (state, vm) {
        final old = id == null ? null : state.data.find(id!);
        final market = old?.market ?? channel;
        if (market == null || old?.deleting == true) {
          return [const Text('账号或渠道不可用')];
        }
        return [_Fields(market, old, vm, state.busy)];
      });
}

class _Fields extends StatefulWidget {
  const _Fields(this.market, this.old, this.vm, this.busy);
  final Market market;
  final Account? old;
  final AccountsViewModel vm;
  final bool busy;
  @override
  State<_Fields> createState() => _FieldsState();
}

class _FieldsState extends State<_Fields> {
  late final alias = TextEditingController(text: widget.old?.alias);
  late final fields = {
    for (final f in widget.market.fields) f: TextEditingController(),
  };
  late bool demo = widget.old?.demo ?? true;
  late bool personal = widget.old?.personal ?? false;
  bool replace = false;
  String? fileError;
  @override
  void dispose() {
    alias.dispose();
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void clear() {
    for (final c in fields.values) {
      c.clear();
    }
    fileError = null;
  }

  Future<void> selectKey(TextEditingController controller) async {
    try {
      final key = await widget.vm.selectKey();
      if (mounted && key != null && !demo) {
        setState(() {
          controller.text = key;
          fileError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          controller.clear();
          fileError = '无法读取私钥，请重新选择 .p8 文件';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final market = widget.market;
    final names = market.inputs(personal);
    final editing = widget.old != null;
    final needsFields = !demo && (!editing || replace);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Text(market.label, style: context.theme.typography.display.xl),
          if (!editing)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OptionButton(
                  '模拟账号',
                  demo,
                  () => setState(() {
                    demo = true;
                    personal = false;
                    clear();
                  }),
                ),
                OptionButton('本地凭证', !demo, () => setState(() => demo = false)),
              ],
            ),
          Text(
            demo
                ? '无需密钥，不会连接商店。'
                : editing
                ? '凭证只保存在本机。'
                : '凭证只保存在本机。保存后可在账号详情开启真实连接。',
          ),
          FTextField(
            label: const Text('账号名称'),
            control: .managed(controller: alias),
            hint: '例如公司 A',
            maxLength: 60,
          ),
          if (!demo && editing)
            FButton(
              mainAxisSize: .min,
              variant: .outline,
              onPress: () => setState(() {
                replace = !replace;
                clear();
              }),
              child: Text(replace ? '保留原凭证' : '更换凭证'),
            ),
          if (needsFields) ...[
            if (editing) const Text('请填写全部凭证，保存后需重新验证原有绑定。'),
            if (market == Market.apple && !editing)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OptionButton(
                    '团队密钥',
                    !personal,
                    () => setState(() {
                      personal = false;
                      clear();
                    }),
                  ),
                  OptionButton(
                    '个人密钥',
                    personal,
                    () => setState(() {
                      personal = true;
                      clear();
                    }),
                  ),
                ],
              ),
            if (market == Market.tencent) const Text('每个应用 ID 需单独添加账号。'),
            for (final field in names)
              if (market == Market.apple && field == names.last)
                FButton(
                  mainAxisSize: .min,
                  variant: .outline,
                  onPress: () => selectKey(fields[field]!),
                  child: Text(
                    fields[field]!.text.isEmpty ? '选择 .p8 私钥' : '已选私钥，点击更换',
                  ),
                )
              else
                FTextField(
                  key: ValueKey(field),
                  label: Text(field),
                  control: .managed(controller: fields[field]),
                  obscureText: field == names.last,
                  enableSuggestions: false,
                  autocorrect: false,
                ),
            if (fileError != null)
              Text(
                fileError!,
                style: TextStyle(color: context.theme.colors.error),
              ),
          ],
          FButton(
            mainAxisSize: .min,
            onPress: widget.busy
                ? null
                : () async {
                    final ok = await widget.vm.save(
                      old: widget.old,
                      alias: alias.text,
                      market: market,
                      demo: demo,
                      personal: personal,
                      fields: needsFields
                          ? {
                              for (final name in names)
                                name: fields[name]!.text.trim(),
                            }
                          : null,
                    );
                    if (context.mounted &&
                        ok &&
                        ModalRoute.of(context)?.isCurrent == true) {
                      context.pop();
                    }
                  },
            child: Text(widget.busy ? '正在保存' : '保存账号'),
          ),
        ],
      ),
    );
  }
}
