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

  @override
  Future<UpdateOffer?> check() async {
    checks++;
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

  testWidgets('手动检查覆盖自动检查，校验后立即交接并再次检查页面状态', (t) async {
    updates.start(api);
    await t.pump(Duration.zero);
    expect(api.downloads, 0);
    await updates.check();
    expect(api.checks, 2);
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

  testWidgets('自动安装需连续空闲 30 秒，交接时有输入重新计时', (t) async {
    updates.start(api);
    await t.pump(Duration.zero);
    await updates.download();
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

  testWidgets('立即安装只跳过空闲等待，队列忙时保留安装包稍后重试', (t) async {
    updates.start(api);
    await t.pump(Duration.zero);
    await updates.download();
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
    expect(api.downloads, 0);
    final button = find.textContaining('确认下载 ·');
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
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
