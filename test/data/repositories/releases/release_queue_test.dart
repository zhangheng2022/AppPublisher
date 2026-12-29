import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/packages.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/repositories/releases/release_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../fixtures/package_fixtures.dart';
import '../../fixtures/history_fixture.dart';
import '../../fixtures/live_fixture.dart';

void main() {
  late LiveFixture f;
  late ReleaseQueue q;
  late LocalPackage file;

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
    f = LiveFixture()..open();
    file = await f.add('pine.apk', apk());
    q = f.local.queue;
  });
  tearDown(() => f.dispose());

  test('渠道与状态同时匹配同一目标，摘要保留整批且与详情一致', () async {
    await enqueue([
      await f.bind(Market.huawei, file),
      await f.bind(Market.oppo, file),
    ]);
    final batch = q.batch(1)!;
    final first = batch.jobs.first;
    q.pause(1, true, target: first.id);
    final latest = q.batch(1)!;
    final label = latest.jobs.first.status;
    final page = q.historyPage(
      market: first.market,
      status: label,
      filters: true,
    );
    expect(page.states, {label: 1});
    expect(page.visible.single.jobs, hasLength(2));
    expect(page.visible.single.summary, latest.summary);
    expect(page.versions[1], first.version);
    expect(
      q.historyPage(market: latest.jobs.last.market, status: label).visible,
      isEmpty,
    );
    expect(q.historyPage(appId: 2).total, 0);
    expect(q.historyPage(appId: 2).active, isNull);
  });

  test('首页待办优先，筛选后页码回退，只加载本页的版本', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    fillHistory(f, 21);
    q.tasks.db.execute("UPDATE reviews SET stage='rejected' WHERE job=1");
    final page = q.historyPage(home: true);
    expect(page.visible.map((b) => b.id), [1, 21, 20, 19]);
    expect(page.pending, 1);
    expect(q.historyPage(appId: 1).active?.id, 1);
    expect(page.versions, hasLength(4));
    final todo = q.historyPage(group: BatchGroup.attention);
    expect(todo.visible.single.id, 1);
    expect(q.historyPage(group: BatchGroup.finished).matched, 20);
    expect(q.historyPage(group: BatchGroup.running).matched, 0);
    final last = q.historyPage(page: 1);
    expect(last.versions.keys, [1]);
    final filtered = q.historyPage(
      page: 1,
      status: last.visible.single.jobs.single.status,
    );
    expect(filtered.current, 0);
    expect(filtered.matched, 1);
    expect(filtered.visible.single.id, 1);
  });

  test('任务文件索引丢失仍按确认快照保护副本，停止发送', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    f.requests.clear();
    q.tasks.db.execute('DELETE FROM release_files WHERE job=1');
    f.packages.clean({file.hash});
    expect(f.store.copy(file.hash).existsSync(), isTrue);
    await expectLater(q.tick(), throwsA(isA<DraftError>()));
    expect(f.requests, isEmpty);
  });

  test('任务目标与确认快照不符时拒绝调度', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    f.requests.clear();
    q.tasks.db.execute("UPDATE release_jobs SET market='honor' WHERE id=1");
    await expectLater(q.tick(), throwsA(isA<DraftError>()));
    expect(f.requests, isEmpty);
    expect(f.packages.protected, contains(file.hash));
  });

  test('文件长度或进度异常时详情与调度都拒绝使用任务', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    f.requests.clear();
    for (final update in ['offset=-1', 'offset=size+1', 'size=0,offset=0']) {
      q.tasks.db.execute('UPDATE release_files SET $update WHERE job=1');
      expect(() => q.batch(1), throwsA(isA<DraftError>()));
      await expectLater(q.tick(), throwsA(isA<DraftError>()));
    }
    expect(f.requests, isEmpty);
  });

  test('准备升级时暂停调度，取消后可继续处理已确认任务', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    expect(q.pauseForUpdate(), isTrue);
    expect(q.pauseForUpdate(), isFalse);
    final before = q.tasks.pending.single.phase;
    await q.tick();
    expect(q.tasks.pending.single.phase, before);
    q.resumeAfterUpdate();
    expect(q.pauseForUpdate(), isTrue);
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
  });
  test('v4 历史确认升级时删除，不投递', () async {
    q.tasks.db.execute("""
     DROP TABLE release_events; DROP TABLE release_files;
     DROP TABLE release_jobs; DROP TABLE release_batches; DROP TABLE queue_settings;
     INSERT INTO mock_confirmations(app,revision,created,payload) VALUES(1,1,0,'{}');
     PRAGMA user_version=4;
   """);
    await f.local.close();
    f.open();
    q = f.local.queue;
    await q.tick();
    expect(q.tasks.db.userVersion, 10);
    expect(q.tasks.db.select('SELECT * FROM mock_confirmations'), isEmpty);
    expect(q.tasks.batches(), isEmpty);
    expect(f.requests, isEmpty);
  });
  test('混合库升级只恢复已确认的真实任务，共用副本仍可上传', () async {
    await enqueue([await f.bind(Market.honor, file)]);
    f.requests.clear();
    q.tasks.db.execute('''
      INSERT INTO mock_confirmations VALUES(2,1,1,0,'{"environment":"simulation","targets":[]}',0);
      INSERT INTO release_batches VALUES(2,0);
      INSERT INTO release_jobs(id,batch,slot,market,identifier,remote,phase,action,notes)
        SELECT 2,2,slot,market,identifier,remote,'queued',action,notes FROM release_jobs WHERE id=1;
      INSERT INTO release_files(job,position,hash,size)
        SELECT 2,position,hash,size FROM release_files WHERE job=1;
      PRAGMA user_version=8;
    ''');
    await f.local.close();
    f.open();
    q = f.local.queue;
    expect(f.requests, isEmpty);
    expect(q.tasks.pending.single.id, 1);
    expect(f.store.copy(file.hash).existsSync(), isTrue);
    await q.tick();
    expect(q.tasks.job(1).phase, TaskPhase.staged);
    expect(f.calls('file-upload'), hasLength(1));
    expect(f.calls('submit-audit'), isEmpty);
  });

  test('暂停和取消后不会上传，重启不恢复已取消任务', () async {
    await enqueue([await f.bind(Market.honor, file)]);
    f.requests.clear();
    q.pause(1, true);
    await q.tick();
    expect(f.requests, isEmpty);
    q.cancel(1);
    await f.local.close();
    f.open();
    await f.local.queue.tick();
    expect(f.store.tasks.job(1).phase, TaskPhase.cancelled);
    expect(f.requests, isEmpty);
  });
}
