import 'dart:convert';
import 'dart:io';

import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/app/router.dart';
import 'package:app_publisher/data/services/updates/update_service.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:app_publisher/ui/features/updates/update_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../data/fixtures/publish_fixture.dart';

class _Updates extends UpdateService {
  _Updates(Directory dir)
    : super(dir, '0.1.0+1', MockClient((_) => throw StateError('不应联网')));

  int checks = 0, downloads = 0;
  bool available = true;
  void Function()? duringCheck, duringDownload;

  @override
  Future<UpdateOffer?> check() async {
    checks++;
    duringCheck?.call();
    if (!available) return null;
    return UpdateOffer.parse(
      jsonEncode({
        'product': 'AppPublisher',
        'platform': 'windows-x64',
        'version': '0.2.0+2',
        'notes': '更新测试',
        'channel': 'stable',
        'size': 1,
        'sha256': 'a' * 64,
      }),
      '0.2.0',
    );
  }

  @override
  Future<void> download(
    UpdateOffer offer,
    void Function(double) progress,
  ) async {
    downloads++;
    duringDownload?.call();
    progress(1);
  }
}

void main() {
  late PublishFixture fixture;
  late _Updates api;
  late ProviderContainer container;
  late UpdateController updates;
  late List<bool> exits;
  late bool ready;
  void Function()? duringInstall;

  setUp(() {
    fixture = PublishFixture()..open();
    api = _Updates(fixture.root);
    exits = [];
    ready = true;
    duringInstall = null;
    container = ProviderContainer(
      overrides: [
        localRepositories.overrideWith((_) => fixture.local),
        updatesProvider.overrideWith((ref) {
          final controller = UpdateController(
            ref,
            install: (_, _, _, canExit) async {
              duringInstall?.call();
              exits.add(canExit());
              // 只记录交接检查结果，不能退出测试进程。
              return false;
            },
          );
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    updates = container.read(updatesProvider)..navigationReady = () => ready;
  });
  tearDown(() => fixture.dispose());

  testWidgets('无更新服务时说明需使用安装版，不显示加载状态或更新控件', (t) async {
    addTearDown(container.dispose);
    container.read(routerProvider).go('/updates');
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('自动更新不可用'), findsOneWidget);
    expect(find.text('请使用 Windows 安装版获取自动更新。'), findsOneWidget);
    expect(find.text('正在读取版本…'), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('自动更新'), findsNothing);
  });

  testWidgets('手动检查需确认下载，校验后立即交接并再次检查页面状态', (t) async {
    updates.start(api);
    await updates.check();
    await t.pump(const Duration(hours: 4));
    expect(api.checks, 1);
    expect(api.downloads, 0);
    expect(updates.canDownload, isTrue);
    duringInstall = () => ready = false;
    await updates.download();
    expect(exits, [false]);
    expect(updates.canInstallNow, isFalse);
    duringInstall = null;
    ready = true;
    updates.activity();
    await t.pump(const Duration(seconds: 2));
    expect(exits, [false, true]);
    expect(api.downloads, 1);
    container.dispose();
  });

  testWidgets('默认自动下载，连续空闲 30 秒后安装，交接时有输入重新计时', (t) async {
    updates.start(api);
    await t.pump(Duration.zero);
    expect(api.downloads, 1);
    expect(updates.canDownload, isFalse);
    expect(updates.canInstallNow, isTrue);
    await t.pump(const Duration(seconds: 29));
    updates.activity();
    await t.pump(const Duration(seconds: 29));
    expect(exits, isEmpty);
    duringInstall = updates.activity;
    await t.pump(const Duration(seconds: 1));
    expect(exits, [false]);
    duringInstall = null;
    await t.pump(const Duration(seconds: 29));
    expect(exits, [false]);
    await t.pump(const Duration(seconds: 1));
    expect(exits, [false, true]);
    container.dispose();
  });

  for (final enabled in [false, true]) {
    testWidgets('沿用旧版自动检查设置 enabled=$enabled', (t) async {
      api.settings.writeAsStringSync(
        jsonEncode({'enabled': enabled, 'checked': ''}),
      );
      updates.start(api);
      await t.pump(Duration.zero);
      expect(api.downloads, enabled ? 1 : 0);
      if (!enabled) {
        await t.pump(const Duration(hours: 5));
        expect(api.checks, 0);
        await updates.check();
        expect(updates.canDownload, isTrue);
        await updates.download();
        expect(exits, [true]);
      }
      container.dispose();
    });
  }

  for (final stage in ['检查', '下载', '等待', '交接']) {
    testWidgets('自动更新在$stage时关闭，取消本次安装且恢复队列', (t) async {
      if (stage == '检查') api.duringCheck = updates.toggle;
      if (stage == '下载') api.duringDownload = updates.toggle;
      if (stage == '交接') duringInstall = updates.toggle;
      updates.start(api);
      await t.pump(Duration.zero);
      if (stage == '等待') updates.toggle();
      await t.pump(const Duration(seconds: 30));
      expect(api.enabled, isFalse);
      expect(api.downloads, stage == '检查' ? 0 : 1);
      expect(updates.phase, UpdatePhase.idle);
      expect(updates.offer, isNull);
      expect(fixture.local.queue.idleForUpdate, isTrue);
      await t.pump(const Duration(hours: 5));
      expect(api.checks, 1);
      expect(exits, stage == '交接' ? [false] : isEmpty);
      container.dispose();
    });
  }

  testWidgets('设置写入失败保留下载重试入口，保存成功后清除设置错误', (t) async {
    api.duringDownload = () => throw const SocketException('离线');
    updates.start(api);
    container.read(routerProvider).go('/updates');
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    final retry = find.textContaining('重新下载 ·');
    final error = find.textContaining('无法保存设置');
    expect(retry, findsOneWidget);
    final blocked = Directory('${api.settings.path}.tmp')..createSync();
    updates.toggle();
    await t.pumpAndSettle();
    expect(api.enabled, isTrue);
    expect(error, findsOneWidget);
    expect(retry, findsOneWidget);
    blocked.deleteSync();
    updates.toggle();
    await t.pumpAndSettle();
    expect(api.enabled, isFalse);
    expect(error, findsNothing);
    expect(retry, findsOneWidget);
    await t.pumpWidget(const SizedBox());
    container.dispose();
  });

  testWidgets('自动下载中断后按期重新检查，校验失败不会安装', (t) async {
    api.duringDownload = () => throw const SocketException('离线');
    updates.start(api);
    await t.pump(Duration.zero);
    expect(updates.networkFailure, isTrue);
    expect(updates.canDownload, isTrue);
    api.duringDownload = () => throw const FormatException();
    await t.pump(const Duration(hours: 4));
    expect(api.downloads, 2);
    expect(updates.canDownload, isFalse);
    expect(updates.message, contains('校验失败'));
    await t.pump(const Duration(minutes: 1));
    expect(exits, isEmpty);
    container.dispose();
  });

  testWidgets('立即安装只跳过空闲等待，队列忙时保留安装包稍后重试', (t) async {
    updates.start(api);
    await t.pump(Duration.zero);
    expect(fixture.local.queue.pauseForUpdate(), isTrue);
    await updates.installNow();
    expect(updates.canInstallNow, isFalse);
    expect(exits, isEmpty);
    expect(updates.message, contains('等待当前任务完成'));
    fixture.local.queue.resumeAfterUpdate();
    await t.pump(const Duration(seconds: 2));
    expect(exits, [true]);
    expect(api.downloads, 1);
    container.dispose();
  });

  testWidgets('手动更新遇到草稿保存失败会推迟安装，恢复后保留输入', (t) async {
    final id = fixture.packages.saveApp('松林笔记', [
      (platform: 'Android', identifier: 'cn.example.pine'),
    ]);
    await container.read(localRepositories.future);
    final draft = container.read(publishProvider(id));
    updates.start(api);
    await updates.check();
    fixture.store.tasks.db.execute('PRAGMA query_only = ON');
    try {
      draft.edit(() => draft.draft.notes = '待保存的更新说明', typing: true);
      await updates.download();
      expect(updates.message, contains('草稿未保存'));
      expect(draft.unsaved, isTrue);
      expect(exits, isEmpty);
    } finally {
      fixture.store.tasks.db.execute('PRAGMA query_only = OFF');
    }
    await t.pump(const Duration(seconds: 2));
    expect(exits, [true]);
    expect(fixture.repo.read(id).notes, '待保存的更新说明');
    container.dispose();
  });

  testWidgets('窄窗下可用键盘立即安装自动检查发现的版本', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 480);
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    container.read(routerProvider).go('/updates');
    updates.start(api);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pump(Duration.zero);
    await t.pumpAndSettle();
    expect(find.textContaining('每 4 小时'), findsOneWidget);
    expect(api.downloads, 1);
    expect(find.text('自动更新'), findsOneWidget);
    expect(find.textContaining('确认下载 ·'), findsNothing);
    expect(exits, isEmpty);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    final now = find.text('立即安装并重启');
    await t.ensureVisible(now);
    Focus.of(t.element(now)).requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(exits, [true]);
    expect(now, findsNothing);
    expect(api.downloads, 1);
    await t.pumpWidget(const SizedBox());
    container.dispose();
  });

  testWidgets('持续运行每四小时检查，关闭时取消定时，手动检查重新计时', (t) async {
    api.available = false;
    updates.start(api);
    await t.pump(Duration.zero);
    expect(api.checks, 1);
    await t.pump(const Duration(hours: 3));
    expect(api.checks, 1);
    await t.pump(const Duration(hours: 1));
    expect(api.checks, 2);
    await t.pump(const Duration(hours: 2));
    await updates.check();
    await t.pump(const Duration(hours: 2));
    expect(api.checks, 3);
    updates.toggle();
    await t.pump(const Duration(hours: 8));
    expect(api.checks, 3);
    updates.toggle();
    await t.pump(const Duration(hours: 4));
    expect(api.checks, 4);
    expect(api.downloads, 0);
    container.dispose();
  });
}
