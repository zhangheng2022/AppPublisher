import 'package:app_publisher/app/app.dart';
import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/app/local_repositories.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../data/fixtures/package_fixtures.dart';
import '../../../data/fixtures/history_fixture.dart';
import '../../../data/fixtures/live_fixture.dart';

void main() {
  testWidgets('历史按页显示，切换筛选回到第一页，详情与原批次一致', (tester) async {
    final f = LiveFixture()..open();
    addTearDown(f.dispose);
    await tester.runAsync(() async {
      final file = await f.add('示例.apk', apk());
      final d = f.repo.read(1)..notes = '合成批次';
      d.rows.add(await f.bind(Market.huawei, file));
      f.repo.save(d);
      await f.repo.confirm(
        await f.repo.check(1),
        acceptVersion: true,
        acceptPartial: true,
        acceptSignature: true,
      );
      fillHistory(f, 21);
    });
    await tester.binding.setSurfaceSize(const Size(320, 380));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localRepositories.overrideWith((_) => f.local)],
        child: const AppPublisher(),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('记录');
    await tap('队列设置');
    await tester.enterText(find.byType(EditableText).first, '21');
    await tester.pumpAndSettle();
    expect(find.text('请输入 1 至 20 的整数'), findsOneWidget);
    await tap('恢复默认值');
    expect(find.text('请输入 1 至 20 的整数'), findsNothing);
    await tap('返回');
    expect(find.text('第 1 / 2 页 · 21 批'), findsOneWidget);
    await tap('执行中');
    expect(find.text('没有符合条件的批次，请调整筛选。'), findsOneWidget);
    await tap('清除筛选');
    expect(find.text('第 1 / 2 页 · 21 批'), findsOneWidget);
    expect(find.textContaining(RegExp(r'  #1$')), findsNothing);
    await tap('下一页');
    expect(find.text('第 2 / 2 页 · 21 批'), findsOneWidget);
    expect(find.textContaining(RegExp(r'  #1$')), findsOneWidget);
    await tap('提审已受理 · 21');
    expect(find.text('第 1 / 2 页 · 21 批'), findsOneWidget);
    final recent = find.textContaining('  #21').first;
    await tester.ensureVisible(recent);
    await tester.pumpAndSettle();
    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(find.text('任务详情 · #21'), findsOneWidget);
    expect(find.textContaining('示例.apk'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
