import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../../data/models/packages.dart';
import '../../publisher_shell.dart';
import '../../shared/feedback.dart';
import '../../shared/sections.dart';
import 'library_view_model.dart';

class AppForm extends ConsumerStatefulWidget {
  const AppForm({this.appId, super.key});
  final int? appId;
  @override
  ConsumerState<AppForm> createState() => _AppFormState();
}

class _AppFormState extends ConsumerState<AppForm> {
  String? error;
  String? name;
  bool warned = false;
  void changed() {
    setState(() {
      warned = false;
      error = null;
    });
  }

  final identifiers = <String, String>{};
  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider).value?.library;
    final appId = widget.appId;
    final existing = appId == null
        ? <Identity>[]
        : library?.identities(appId).toList() ?? [];
    final additions = [
      for (final entry in identifiers.entries)
        if (entry.value.isNotEmpty)
          (platform: entry.key, identifier: entry.value),
    ];
    final matches = appId == null && library != null
        ? library.similarApps(name ?? '', additions).toList()
        : <int>[];
    final taken = additions.any(
      (id) => library?.owners.containsKey(id) == true,
    );
    void save({int? attach}) {
      if (library == null) return;
      if (appId == null && attach == null && matches.isNotEmpty && !warned) {
        setState(() => warned = true);
        return;
      }
      try {
        final id = ref
            .read(libraryProvider.notifier)
            .saveApp(
              attach == null
                  ? name ?? library.apps[appId] ?? ''
                  : library.apps[attach]!,
              additions
                  .where((id) => attach == null || library.owners[id] != attach)
                  .toList(),
              appId: attach ?? appId,
            );
        showNotice(
          context,
          attach != null
              ? '应用已关联'
              : appId == null
              ? '应用已创建'
              : '应用已保存',
        );
        if (attach != null) {
          context.pushReplacement('/apps/$id');
        } else if (appId == null) {
          context.pushReplacement('/publish/$id');
        } else if (context.canPop()) {
          context.pop();
        } else {
          context.go('/apps/$id');
        }
      } catch (e) {
        setState(
          () => error = e is ImportFailure ? e.message : '保存失败，请检查本地数据后重试',
        );
      }
    }

    return PublisherPage(
      title: appId == null ? '创建应用' : '编辑应用',
      backTo: '/',
      maxWidth: 720,
      children: [
        if (library == null)
          const LocalDataStatus('正在打开应用…')
        else
          TaskPanel(
            children: [
              FTextField(
                label: const Text('应用名称'),
                hint: '仅在本机显示',
                control: .managed(
                  initial: TextEditingValue(text: library.apps[appId] ?? ''),
                  onChange: (v) {
                    if (name == v.text) return;
                    name = v.text;
                    changed();
                  },
                ),
              ),
              const Text('至少填写一个平台的包标识。可稍后补充其他平台。'),
              for (final id in existing)
                Text('${id.platform} · ${id.identifier}'),
              for (final platform in ['Android', 'iOS'])
                if (!existing.any((id) => id.platform == platform))
                  FTextField(
                    label: Text(
                      platform == 'Android' ? 'Android 包名' : 'iOS Bundle ID',
                    ),
                    hint: 'com.example.app',
                    control: .managed(
                      onChange: (v) {
                        if (identifiers[platform] == v.text.trim()) return;
                        identifiers[platform] = v.text.trim();
                        changed();
                      },
                    ),
                  ),
              if (warned && matches.isNotEmpty) ...[
                FAlert(
                  title: const Text('发现同名应用或相同包标识'),
                  subtitle: Text(
                    taken
                        ? '此平台的包标识已登记，请使用已有应用。'
                        : '同一款应用的 Android 和 iOS 可以一起管理。关联后保留已有名称和配置。',
                  ),
                ),
                for (final id in matches)
                  Builder(
                    builder: (context) {
                      final ids = library.identities(id);
                      final extra = additions.where(
                        (a) => library.owners[a] != id,
                      );
                      final link =
                          extra.isNotEmpty &&
                          extra.every(
                            (a) =>
                                !library.owners.containsKey(a) &&
                                !ids.any(
                                  (current) => current.platform == a.platform,
                                ),
                          );
                      return FItem(
                        style: cardItemStyle(context),
                        title: Text('${library.apps[id]} · #$id', maxLines: 4),
                        subtitle: Text(
                          ids
                              .map((i) => '${i.platform} · ${i.identifier}')
                              .join('\n'),
                          maxLines: 10,
                        ),
                        suffix: Text(link ? '关联已有应用' : '查看应用'),
                        onPress: () =>
                            link ? save(attach: id) : context.push('/apps/$id'),
                      );
                    },
                  ),
              ],
              if (error != null) errorAlert(error!),
              Align(
                alignment: Alignment.centerRight,
                child: FButton(
                  mainAxisSize: .min,
                  onPress: warned && taken ? null : () => save(),
                  child: Text(
                    appId != null
                        ? '保存应用'
                        : warned && !taken
                        ? '仍然单独创建'
                        : '创建并选择渠道',
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
