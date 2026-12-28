import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

enum DemoRelease {
  pine('松林笔记', '2.3.0', FLucideIcons.notebookPen, [
    (store: 'Apple', file: 'pine-2.3.0.ipa', status: '构建处理完成'),
    (store: '荣耀', file: 'pine-2.3.0.apk', status: '上传中断'),
  ]),
  weather('晴日天气', '1.7.2', FLucideIcons.cloudSun, [
    (store: '华为', file: 'weather-1.7.2.apk', status: '已暂存，待提审'),
    (store: 'vivo', file: 'weather-1.7.2.apk', status: '已暂存，待提审'),
  ]);

  const DemoRelease(this.app, this.version, this.icon, this.channels);

  final String app;
  final String version;
  final IconData icon;
  final List<({String store, String file, String status})> channels;

  String get stores => channels.map((c) => c.store).join(' · ');
  String get status => switch (this) {
    pine => '荣耀上传中断',
    weather => '已暂存，待提审',
  };
}
