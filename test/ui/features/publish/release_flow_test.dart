import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import '../../../data/fixtures/live_fixture.dart';
import '../../../data/fixtures/package_fixtures.dart';
import '../wait_for_verification.dart';

void main() {
  testWidgets('无包创建、批量核验、拖入共用包、全量预检、确认后进入任务详情', (t) async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    await t.runAsync(() async {
      for (final m in [Market.huawei, Market.xiaomi]) {
        final account = await f.account(m);
        f.accounts.connect(account, false);
      }
    });
    final container = ProviderContainer.test(
      overrides: [localRepositories.overrideWith((_) => f.local)],
    );
    await t.binding.setSurfaceSize(const Size(1120, 780));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppPublisher(),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label, {bool io = false}) async {
      final button = find.text(label).last;
      expect(button, findsOneWidget, reason: label);
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      if (io) {
        await t.pump();
        for (
          int i = 0;
          i < 300 && container.read(publishProvider(1)).busy;
          i++
        ) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 10));
        }
        expect(container.read(publishProvider(1)).busy, isFalse);
      }
      await t.pumpAndSettle();
    }

    await tap('创建应用');
    await t.enterText(find.byType(EditableText).first, '松林');
    await t.enterText(find.byType(EditableText).at(1), pkg);
    await tap('创建并选择渠道');
    expect(f.repo.library.packages, isEmpty);
    expect(find.byType(DropTarget), findsNothing);
    await tap('华为 · test-huawei · #1');
    await tap('小米 · test-xiaomi · #2');
    expect(f.requests, isEmpty);
    expect(f.accounts.state.accounts.every((a) => !a.online), isTrue);
    f.intercept = (r) async =>
        r.url.path.endsWith('/query') ? reply({'result': -20014}) : null;
    await tap('确认并核验');
    await waitForVerification(t);
    expect(find.byType(DropTarget), findsNothing);
    expect(f.accounts.state.links, isEmpty);
    f.intercept = null;
    await tap('重新核验');
    await waitForVerification(t);
    final original = f.accounts.state.links.map((l) => l.id).toList();
    expect(original, hasLength(2));
    final drop = t.widget<DropTarget>(find.byType(DropTarget));
    expect(drop.enable, isTrue);
    await t.runAsync(() async {
      final file = zip('${f.root.path}/shared.apk', apk());
      drop.onDragDone!(
        DropDoneDetails(
          files: [DropItemFile(file.path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      for (int i = 0; i < 200 && f.packages.state.busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await t.pumpAndSettle();
    final hash = f.repo.library.packages.single.hash;
    expect(f.repo.read(1).rows.map((r) => r.first), [hash, hash]);
    await tap('下一步：准备发布');
    await tap('开始预检（2）', io: true);
    expect(find.text('未通过 · 1'), findsOneWidget);
    expect(find.text('确认真实上传'), findsNothing);
    expect(f.store.tasks.summaries(), isEmpty);
    await tap('返回修复');
    await tap('调整渠道');
    await tap('返回');
    expect(find.text('开始预检（2）'), findsOneWidget);
    await tap('调整渠道');
    await tap('小米 · test-xiaomi · #2');
    await tap('确认并核验');
    await waitForVerification(t);
    expect(f.accounts.state.links.map((l) => l.id), original);
    await tap('下一步：准备发布');
    await tap('开始预检（1）', io: true);
    await tap('我已了解签名未验证的风险');
    expect(f.store.tasks.summaries(), isEmpty);
    await tap('确认真实上传', io: true);
    expect(find.text('任务详情 · #1'), findsOneWidget);
    expect(find.textContaining('1 个目标已加入队列，草稿剩余 0 个'), findsOneWidget);
    expect(f.store.tasks.summaries().single.jobs, hasLength(1));
    expect(f.repo.has(1), isFalse);
    expect(f.calls('file'), isEmpty);
    await tap('应用管理');
    expect(find.text('发布新版本'), findsNothing);
    await t.tap(find.byIcon(FLucideIcons.ellipsis));
    await t.pumpAndSettle();
    await tap('发布新版本');
    await waitForVerification(t);
    expect(find.byType(DropTarget), findsOneWidget);
    expect(f.repo.read(1).rows.map((row) => row.linkId), original);
    expect(f.repo.read(1).rows.every((row) => row.first == null), isTrue);
    await t.pumpWidget(const SizedBox());
  });
}
