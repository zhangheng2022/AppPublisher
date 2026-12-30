import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/accounts.dart';
import '../../shared/feedback.dart';
import '../../shared/option_button.dart';
import '../../shared/sections.dart';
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
  late bool personal = widget.old?.personal ?? false;
  bool replace = false;
  late final focus = {
    for (final c in [alias, ...fields.values]) c: FocusNode(),
  };
  TextEditingController? missing;
  String? fileError;
  @override
  void dispose() {
    for (final node in focus.values) {
      node.dispose();
    }
    alias.dispose();
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void clear() {
    missing = null;
    for (final c in fields.values) {
      c.clear();
    }
    fileError = null;
  }

  Future<void> selectKey(TextEditingController controller) async {
    try {
      final key = await widget.vm.selectKey(widget.market);
      if (mounted && key != null) {
        setState(() {
          controller.text = key;
          fileError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          controller.clear();
          fileError = e is AccountError
              ? e.message
              : widget.market == Market.xiaomi
              ? '无法读取公钥，请重新选择小米公钥文件'
              : '无法读取私钥，请重新选择 .p8 文件';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final market = widget.market;
    final names = market.inputs(personal);
    final fileField = switch (market) {
      Market.apple => '私钥 .p8',
      Market.xiaomi => '平台公钥',
      _ => null,
    };
    final apple = market == Market.apple;
    final editing = widget.old != null;
    final needsFields = !editing || replace;
    void changed(TextEditingController c) {
      if (c == missing && c.text.trim().isNotEmpty) {
        setState(() => missing = null);
      }
    }

    return TaskPanel(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            DetailRow(
              icon: const Icon(FLucideIcons.userRoundKey),
              title: market.label,
              description: editing
                  ? (replace ? '更换凭证后需要重新验证绑定。' : '保留原凭证，可单独修改账号名称。')
                  : '凭证只保存在本机。在应用的渠道配置中确认后才会查询商店。',
            ),
            FTextField(
              label: const Text('账号名称'),
              focusNode: focus[alias],
              error: missing == alias ? const Text('请输入账号名称') : null,
              control: .managed(
                controller: alias,
                onChange: (_) => changed(alias),
              ),
              hint: '例如公司 A',
              maxLength: 60,
            ),
            if (editing)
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
              const SectionHeading('账号凭证'),
              if (apple && !editing)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OptionButton(
                      '团队密钥',
                      !personal,
                      () => setState(() {
                        if (!personal) return;
                        personal = false;
                        clear();
                      }),
                    ),
                    OptionButton(
                      '个人密钥',
                      personal,
                      () => setState(() {
                        if (personal) return;
                        personal = true;
                        clear();
                      }),
                    ),
                  ],
                ),
              if (market == Market.tencent) const Text('每个应用 ID 需单独添加账号。'),
              for (final field in names)
                if (field == fileField) ...[
                  FButton(
                    focusNode: focus[fields[field]],
                    mainAxisSize: .min,
                    variant: .outline,
                    prefix: const Icon(FLucideIcons.folderOpen),
                    onPress: widget.busy
                        ? null
                        : () => selectKey(fields[field]!),
                    child: Text(
                      fields[field]!.text.isEmpty
                          ? (apple ? '选择 .p8 私钥' : '选择平台公钥文件')
                          : (apple ? '已选私钥，点击更换' : '已选公钥，点击更换'),
                    ),
                  ),
                  if (fileError != null)
                    Text(
                      fileError!,
                      style: TextStyle(color: context.theme.colors.error),
                    ),
                ] else
                  FTextField(
                    key: ValueKey(field),
                    label: Text(field),
                    focusNode: focus[fields[field]],
                    error: missing == fields[field] ? Text('请填写 $field') : null,
                    control: .managed(
                      controller: fields[field],
                      onChange: (_) => changed(fields[field]!),
                    ),
                    obscureText: field == names.last,
                    enableSuggestions: false,
                    autocorrect: false,
                  ),
            ],
            FButton(
              prefix: widget.busy
                  ? const Icon(FLucideIcons.hourglass)
                  : const Icon(FLucideIcons.check),
              mainAxisSize: .min,
              onPress: widget.busy
                  ? null
                  : () async {
                      final empty = [
                        alias,
                        if (needsFields)
                          for (final name in names) fields[name]!,
                      ].where((c) => c.text.trim().isEmpty).firstOrNull;
                      if (empty != null) {
                        if (empty == fields[fileField]) {
                          setState(
                            () => fileError = apple
                                ? '请选择 Apple API 的 .p8 私钥文件'
                                : '请选择小米平台公钥文件',
                          );
                        } else {
                          setState(() => missing = empty);
                        }
                        focus[empty]!.requestFocus();
                        return;
                      }
                      final ok = await widget.vm.save(
                        old: widget.old,
                        alias: alias.text,
                        market: market,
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
                        showNotice(context, '账号已保存');
                        context.pop();
                      }
                    },
              child: Text(widget.busy ? '正在保存' : '保存账号'),
            ),
          ],
        ),
      ],
    );
  }
}
