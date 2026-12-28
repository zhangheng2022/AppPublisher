import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/packages.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/release_tasks.dart';
import 'package:app_publisher/data/repositories/release_queue.dart';
import 'package:app_publisher/data/services/offline_delivery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../fixtures.dart';
import '../publish_fixture.dart';

class Fault extends OfflineDelivery {
  Fault(super.db, this.result);
  Outcome result;
  int sends = 0;
  @override
  Outcome respond(ReleaseTask task) {
    sends++;
    return result;
  }
}

void main() {
  late PublishFixture f;
  late ReleaseQueue q;
  late LocalPackage file;
  late DateTime time;
  void open([OfflineDelivery? delivery]) {
    q = ReleaseQueue(f.store, clock: () => time, delivery: delivery);
  }

  void restart([Outcome? fault]) {
    q.close();
    f.packages.close();
    f.open();
    open(fault == null ? null : Fault(f.store.tasks.db, fault));
  }

  ReleaseTask job([int id = 1]) => q.tasks.job(id);
  List<String> calls([int id = 1]) => q.tasks.db
      .select('SELECT step FROM simulated_calls WHERE job=? ORDER BY attempt', [
        id,
      ])
      .map((r) => r['step'] as String)
      .toList();
  Future<void> step([int n = 1]) async {
    for (var i = 0; i < n; i++) {
      time = time.add(const Duration(seconds: 1));
      await q.tick();
    }
  }

  Future<void> until(TaskPhase phase, [int id = 1]) async {
    for (var i = 0; i < 100 && job(id).phase != phase; i++) {
      await step();
    }
    expect(job(id).phase, phase, reason: job(id).message);
  }

  Future<int> enqueue(List<DraftTarget> rows) async {
    final draft = f.repo.read(1)..notes = '修复离线同步问题';
    draft.rows.addAll(rows);
    f.repo.save(draft);
    return f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
      acceptPartial: true,
    );
  }

  setUp(() async {
    f = PublishFixture()..open();
    file = await f.add('pine.apk', apk());
    time = DateTime.now();
    open();
  });
  tearDown(() {
    q.close();
    f.dispose();
  });

  test('第二个目标写入失败，快照、文件和队列一起回滚', () async {
    q.tasks.db.execute(
      "CREATE TRIGGER fail_job BEFORE INSERT ON release_jobs WHEN NEW.slot=1 BEGIN SELECT RAISE(ABORT,'fail'); END",
    );
    await expectLater(
      enqueue([
        await f.bind(Market.huawei, file),
        await f.bind(Market.oppo, file),
      ]),
      throwsA(isA<SqliteException>()),
    );
    expect(f.repo.read(1).rows, hasLength(2));
    expect(f.packages.protected, contains(file.hash));
    expect(q.tasks.pending, isEmpty);
    expect(q.tasks.batches(), isEmpty);
    expect(q.tasks.legacy, isEmpty);
  });
  test('v4 旧确认只展示，不自动投递', () async {
    q.tasks.db.execute("""
     DROP TABLE simulated_calls; DROP TABLE release_events; DROP TABLE release_files;
     DROP TABLE release_jobs; DROP TABLE release_batches; DROP TABLE queue_settings;
     INSERT INTO mock_confirmations(app,revision,created,payload) VALUES(1,1,0,'{}');
     PRAGMA user_version=4;
   """);
    restart();
    await step();
    expect(q.tasks.db.userVersion, 8);
    expect(q.tasks.legacy.single.id, 1);
    expect(q.tasks.batches(), isEmpty);
    expect(calls(), isEmpty);
  });
  test('跨批次按账号串行，共享并发，保留两层暂停和断点', () async {
    final row = await f.bind(Market.huawei, file);
    final pro = await f.add('pro.apk', apk(id: 'cn.example.pro'), appId: 1);
    final a = f.accounts.state.find(row.accountId)!;
    final target = (appId: 1, identity: pro.info.identity);
    final response = await f.accounts.query(a, target, Scenario.unique);
    f.accounts.confirm(
      a,
      target,
      response.candidates.single,
      evidence: response,
    );
    final second = DraftTarget.select(
      f.accounts.state.links.singleWhere((l) => l.target == target),
      a,
      f.repo.library,
    );
    await enqueue([row, second, await f.bind(Market.honor, file)]);
    await enqueue([
      await f.bind(Market.oppo, file),
      await f.bind(Market.vivo, file),
    ]);
    restart();
    List<int> active() =>
        q.tasks.pending.where((j) => j.active).map((j) => j.id).toList();
    await step(3);
    expect(active(), [1, 3, 4]);
    final offset = job().sent;
    expect(offset, greaterThan(0));
    q.configure((parallel: 1, retries: 0, seconds: 2, increasing: false));
    await step();
    expect(active(), [1, 3, 4]);
    q.pause(1, true, target: 3);
    q.pause(1, true);
    restart();
    await step();
    expect(q.tasks.settings.parallel, 1);
    expect(active(), [4]);
    q.pause(1, false);
    q.configure(defaultSettings);
    await step();
    expect(active(), [1, 4, 5]);
    expect(job(3).paused, isTrue);
    expect(job().sent, greaterThan(offset));
    q.cancel(1, target: 1);
    await step();
    expect(active(), [2, 4, 5]);
    q.cancel(1);
    await step(25);
    expect(job(3).phase, TaskPhase.cancelled);
    expect(calls(2), isEmpty);
    expect(job(4).phase, TaskPhase.staged);
  });
  test('Apple 构建处理后等待再次确认，继续提审不重传', () async {
    final ios = await f.add('pine.ipa', ipa(), appId: 1);
    await enqueue([await f.bind(Market.apple, ios)]);
    await until(TaskPhase.processing);
    expect(job().sent, job().size);
    restart();
    await step(10);
    expect(job().phase, TaskPhase.staged);
    expect(calls(), ['single']);
    expect(
      () => q.submit(1, PublishAction.manual, ''),
      throwsA(isA<DraftError>()),
    );
    q.submit(1, PublishAction.manual, '修复离线同步问题');
    expect(
      () => q.submit(1, PublishAction.manual, '重复'),
      throwsA(isA<DraftError>()),
    );
    await until(TaskPhase.submitted);
    expect(calls(), ['single', 'review']);
    expect(job().input['action'], 'upload');
  });
  test('华为与荣耀共用 APK，仅重试荣耀，跳过小米仅上传', () async {
    await enqueue([
      for (final m in [Market.huawei, Market.honor, Market.xiaomi])
        await f.bind(m, file),
    ]);
    await until(TaskPhase.waiting, 2);
    expect(job(2).due - q.now, 5000);
    expect(job().phase, TaskPhase.staged);
    expect(q.tasks.pending, hasLength(2));
    expect(f.repo.read(1).rows.single.market, Market.xiaomi);
    await step(4);
    expect(job(2).phase, TaskPhase.waiting);
    await until(TaskPhase.staged, 2);
    expect(calls(), ['single']);
    expect(calls(2), ['single', 'single']);
    expect(calls(3), isEmpty);
    q.cancel(1, target: 1);
    expect(f.packages.protected, contains(file.hash));
    q.cancel(1);
    f.repo.save(f.repo.read(1)..rows.clear());
    expect(f.packages.protected, isEmpty);
  });
  test('小米双包在第一份受理后退出，重启只发第二份和提审', () async {
    for (final abi in ['armeabi-v7a', 'arm64-v8a']) {
      await f.add('$abi.apk', {
        ...apk(id: 'cn.example.dual'),
        'lib/$abi/app.so': [1],
      }, appId: 1);
    }
    final arm = f.repo.library.packages.firstWhere(
      (p) => p.info.identity.identifier == 'cn.example.dual',
    );
    await enqueue([
      await f.bind(Market.xiaomi, arm)
        ..action = PublishAction.automatic,
    ]);
    await until(TaskPhase.sending);
    restart();
    await step();
    expect(job().files.first.receipt, isNotNull);
    expect(job().files.last.receipt, isNull);
    expect(job().phase, TaskPhase.uploading);
    await until(TaskPhase.submitted);
    expect(calls(), ['32', '64', 'review']);
  });
  test('OPPO 复用暂存，vivo 只在确认后重传，摘要变化阻断', () async {
    await enqueue([
      await f.bind(Market.oppo, file),
      await f.bind(Market.vivo, file),
    ]);
    await step(20);
    time = time.add(const Duration(hours: 1));
    restart();
    await step(2);
    expect(job().phase, TaskPhase.staged);
    expect(job(2).phase, TaskPhase.expired);
    expect(calls(2), ['single']);
    q.submit(1, PublishAction.automatic, '修复离线加载问题');
    await until(TaskPhase.submitted);
    expect(calls(), ['single', 'review']);
    final copy = f.store.copy(file.hash);
    final bytes = copy.readAsBytesSync();
    copy.writeAsBytesSync(bytes.reversed.toList());
    q.reupload(2);
    await step();
    expect(job(2).phase, TaskPhase.blocked);
    expect(calls(2), ['single']);
    copy.writeAsBytesSync(bytes);
    q.retry(2);
    await until(TaskPhase.staged, 2);
    expect(calls(2), ['single', 'single']);
  });
  for (final cancel in [false, true]) {
    test('应用宝提审回执丢失，重启只核实一次，取消=$cancel', () async {
      final t = await f.bind(Market.tencent, file)
        ..action = PublishAction.automatic;
      await enqueue([t]);
      await until(TaskPhase.unknown);
      if (cancel) q.cancel(1);
      q.retry(1);
      await expectLater(enqueue([t]), throwsA(isA<DraftError>()));
      restart();
      await step(10);
      expect(job().phase, TaskPhase.submitted);
      expect(calls(), ['single', 'review']);
      expect(job().stopped, cancel);
    });
  }
  test('无从核实的发送即使取消也不重发，不释放文件', () async {
    final fault = Fault(q.tasks.db, Outcome.missing);
    q.close();
    open(fault);
    await enqueue([await f.bind(Market.huawei, file)]);
    await until(TaskPhase.unknown);
    q.retry(1);
    q.cancel(1);
    await step(90);
    expect(job().phase, TaskPhase.unknown);
    expect(fault.sends, 1);
    expect(f.packages.protected, contains(file.hash));
  });
  test('默认仅自动重试三次，重启不重置，手动与定时重试互斥', () async {
    restart(Outcome.interrupted);
    await enqueue([await f.bind(Market.honor, file)]);
    for (final delay in [5, 15, 45]) {
      await until(TaskPhase.waiting);
      expect(job().due - q.now, delay * 1000);
      if (delay == 45) restart(Outcome.interrupted);
      await step(delay);
    }
    await until(TaskPhase.failed);
    expect(calls(), hasLength(4));
    expect(job().retries, 3);
    (q.delivery as Fault).result = Outcome.accepted;
    q.retry(1);
    q.retry(1);
    await Future.wait([step(), q.tick()]);
    await until(TaskPhase.staged);
    expect(calls(), hasLength(5));
  });
  test('限流不能提前重试，明确拒绝不可重发，账号变化不能继续', () async {
    restart(Outcome.limited);
    q.configure((parallel: 3, retries: 0, seconds: 1, increasing: false));
    final row = await f.bind(Market.huawei, file);
    await enqueue([row]);
    await until(TaskPhase.failed);
    expect(() => q.retry(1), throwsA(isA<DraftError>()));
    await step(60);
    (q.delivery as Fault).result = Outcome.rejected;
    q.retry(1);
    await until(TaskPhase.blocked);
    expect(() => q.retry(1), throwsA(isA<DraftError>()));
    q.cancel(1);
    await enqueue([row]);
    f.accounts.toggle(f.accounts.state.find(row.accountId)!);
    await step();
    expect(job(2).phase, TaskPhase.blocked);
    expect(calls(2), isEmpty);
  });
  test('定时重试获得执行权后手动点击无效，迟到的校验不能覆盖取消', () async {
    await enqueue([await f.bind(Market.honor, file)]);
    await until(TaskPhase.waiting);
    time = time.add(const Duration(seconds: 5));
    final pending = q.tick();
    expect(job().phase, TaskPhase.checking);
    q.retry(1);
    await pending;
    await until(TaskPhase.staged);
    expect(calls(), hasLength(2));
    await enqueue([await f.bind(Market.huawei, file)]);
    final verification = q.tick();
    expect(job(2).phase, TaskPhase.checking);
    q.cancel(2);
    await verification;
    expect(job(2).phase, TaskPhase.cancelled);
    expect(calls(2), isEmpty);
  });

  test('暂存到期不自动重发，丢失本机受理记录时阻断复用', () async {
    await enqueue([
      await f.bind(Market.vivo, file),
      await f.bind(Market.oppo, file),
    ]);
    await step(20);
    time = time.add(const Duration(minutes: 11));
    expect(
      () => q.submit(1, PublishAction.automatic, '修复同步问题'),
      throwsA(isA<DraftError>()),
    );
    await step();
    expect(job().phase, TaskPhase.expired);
    expect(calls(), ['single']);
    q.tasks.db.execute('DELETE FROM simulated_calls WHERE job=2');
    restart();
    await step();
    expect(job(2).phase, TaskPhase.blocked);
    expect(calls(2), isEmpty);
  });
}
