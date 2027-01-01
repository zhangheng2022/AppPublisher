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
    );
  }

  setUp(() async {
    f = LiveFixture()..open();
    file = await f.add('pine.apk', apk());
    q = f.local.queue;
  });
  tearDown(() => f.dispose());

  test('版本读取合并并发请求，快照变化或隐藏后不能命中旧版本', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    final pending = q.tasks.versions.read([1]);
    expect(q.tasks.versions.read([1]), same(pending));
    final saved = f.repo.read(1)..notes = '并发保存';
    f.repo.save(saved);
    expect((await pending)[1], file.info.version);
    expect(q.tasks.versions.read([1]), same(pending));
    q.tasks.db.execute("UPDATE mock_confirmations SET payload='{' WHERE id=1");
    expect((await q.tasks.versions.read([1]))[1], '版本记录异常');
    q.tasks.db.execute('UPDATE release_batches SET hidden=1 WHERE id=1');
    expect(await q.tasks.versions.read([1]), isEmpty);
  });

  test('版本缓存仅保留八页，失败的查询允许重新加载', () async {
    final cache = q.tasks.versions;
    final first = cache.read([1]);
    await first;
    for (var id = 2; id <= 8; id++) {
      await cache.read([id]);
    }
    expect(cache.read([1]), same(first));
    await cache.read([9]);
    final reloaded = cache.read([1]);
    expect(reloaded, isNot(same(first)));
    await reloaded;
    final db = q.tasks.db;
    db.execute('ALTER TABLE release_jobs RENAME TO unavailable_jobs');
    try {
      await expectLater(cache.read([10]), throwsA(isA<SqliteException>()));
    } finally {
      db.execute('ALTER TABLE unavailable_jobs RENAME TO release_jobs');
    }
    expect(await cache.read([10]), isEmpty);
  });

  test('进度只更新本次发送的指定文件，暂停、停止、回执及迟到回调不写入', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    final db = q.tasks.db;
    db.execute("UPDATE release_jobs SET phase='sending',attempt=1");
    final j = q.tasks.job(1);
    final target = j.files.single;
    bool save(int bytes, {int? revision, int attempt = 1}) =>
        q.tasks.saveProgress(
          j,
          target,
          bytes,
          attempt: attempt,
          revision: revision ?? j.revision,
        );
    expect(save(1), isTrue);
    final current = j.revision + 1;
    expect(save(2), isFalse);
    expect(save(2, revision: current, attempt: 2), isFalse);
    expect(save(0, revision: current), isFalse);
    expect(save(target.size + 1, revision: current), isFalse);
    for (final change in [
      "release_batches SET paused=1",
      "release_jobs SET paused=1",
      "release_jobs SET stopped=1",
      "release_jobs SET phase='unknown'",
      "release_files SET receipt='ok'",
      "release_files SET size=size+1",
    ]) {
      db.execute('SAVEPOINT change');
      db.execute('UPDATE $change');
      expect(save(2, revision: current), isFalse, reason: change);
      db.execute('ROLLBACK TO change');
      db.execute('RELEASE change');
    }
    expect(q.tasks.job(1).files.single.offset, 1);
    expect(q.tasks.job(1).revision, current);
  });

  test('批量删除复核整批并回滚，软删除保留快照、草稿和缓存', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    fillHistory(f, 3);
    final db = q.tasks.db;
    db.execute("""
      UPDATE reviews SET stage='rejected' WHERE job=1;
      UPDATE reviews SET stage='listed' WHERE job=2;
      DELETE FROM reviews WHERE job=3;
    """);
    final draft = f.repo.read(1)..notes = '保留草稿';
    f.repo.save(draft);
    expect(q.activeByApp()[1]?.id, 1);
    expect(q.summary(3)!.canDelete, isFalse);
    expect(() => q.deleteBatches({1, 3}), throwsA(isA<DraftError>()));
    expect(q.historyPage().total, 3);
    q.deleteBatches({1, 2});
    expect(q.activeByApp(), isEmpty);
    expect(q.historyPage(appId: 1).visible.single.id, 3);
    expect(q.batch(1), isNull);
    expect(q.summary(2), isNull);
    expect(q.tasks.job(1).files.single.hash, file.hash);
    expect(f.store.copy(file.hash).existsSync(), isTrue);
    expect(f.repo.read(1).notes, '保留草稿');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('v11 已删除应用的批次升级后可见，手动删除后重启仍隐藏', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    q.cancel(1);
    f.packages.retireApp(1);
    q.tasks.db.execute(
      'ALTER TABLE release_batches DROP COLUMN hidden; PRAGMA user_version=11',
    );
    await f.local.close();
    f.open();
    q = f.local.queue;
    expect(f.repo.library.apps, isEmpty);
    expect(q.batch(1), isNotNull);
    expect(q.summary(1)!.canDelete, isTrue);
    q.deleteBatches({1});
    await f.local.close();
    f.open();
    expect(f.local.queue.historyPage().total, 0);
    expect(f.local.queue.batch(1), isNull);
    expect(f.store.tasks.job(1).files.single.hash, file.hash);
  });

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
    expect((await q.tasks.versions.read([1]))[1], first.version);
    expect(
      q.historyPage(market: latest.jobs.last.market, status: label).visible,
      isEmpty,
    );
    expect(q.historyPage(appId: 2).total, 0);
    expect(q.historyPage(appId: 2).active, isNull);
    q.cancel(1, target: first.id);
    expect(
      q.historyPage(market: first.market).visible.single.canDelete,
      isFalse,
    );
    expect(() => q.deleteBatches({1}), throwsA(isA<DraftError>()));
  });

  test('首页待办优先，筛选后页码回退，只加载本页的版本', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    fillHistory(f, 21);
    q.tasks.db.execute("UPDATE reviews SET stage='rejected' WHERE job=1");
    final page = q.historyPage();
    expect(q.activeByApp()[1]?.id, 1);
    expect(page.visible.first.id, 21);
    expect(page.pending, 1);
    expect(q.historyPage(appId: 1).active?.id, 1);
    expect(
      await q.tasks.versions.read([for (final b in page.visible) b.id]),
      hasLength(20),
    );
    final todo = q.historyPage(group: BatchGroup.attention);
    expect(todo.visible.single.id, 1);
    expect(q.historyPage(group: BatchGroup.finished).matched, 0);
    expect(q.historyPage(group: BatchGroup.running).matched, 20);
    final last = q.historyPage(page: 1);
    expect(
      (await q.tasks.versions.read([for (final b in last.visible) b.id])).keys,
      [1],
    );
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
    expect(q.tasks.db.userVersion, 12);
    expect(q.tasks.db.select('SELECT * FROM mock_confirmations'), isEmpty);
    expect(q.tasks.batches(), isEmpty);
    expect(f.requests, isEmpty);
  });
  test('混合库升级只恢复已确认的真实任务，共用副本仍可上传', () async {
    await enqueue([await f.bind(Market.honor, file)]);
    f.requests.clear();
    q.tasks.db.execute('''
      INSERT INTO mock_confirmations VALUES(2,1,1,0,'{"environment":"simulation","targets":[]}',0);
      INSERT INTO release_batches(id,paused) VALUES(2,0);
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

  for (final phase in ['staged', 'sending', 'unknown']) {
    test('v9 升级保留 $phase 的草稿、绑定、摘要、确认原文与回执', () async {
      final row = await f.bind(Market.huawei, file);
      await enqueue([row]);
      await q.tick();
      expect(q.tasks.job(1).files.single.receipt, isNotNull);
      final draft = f.repo.read(1)..notes = '下一个版本';
      draft.rows.add(row);
      f.repo.save(draft);
      final db = q.tasks.db;
      db.execute('UPDATE release_jobs SET phase=?', [phase]);
      Map<String, Object> snapshot() => {
        for (final table in [
          'apps',
          'accounts',
          'bindings',
          'drafts',
          'draft_targets',
          'mock_confirmations',
          'release_jobs',
          'release_files',
          'remote_steps',
        ])
          table: q.tasks.db
              .select('SELECT * FROM $table')
              .map((row) => Map.of(row))
              .toList(),
      };
      final original = snapshot();
      db.execute('DROP TABLE pending_bindings; PRAGMA user_version=9');
      await f.local.close();
      f.open();
      q = f.local.queue;
      expect(q.tasks.db.userVersion, 12);
      expect(snapshot(), original);
      expect(f.store.copy(file.hash).existsSync(), isTrue);
      f.requests.clear();
      await q.tick();
      expect(f.requests.where((r) => r.method != 'GET'), isEmpty);
    });
  }

  test('不同账号到期时按并发上限调度，重启仍保留限制', () async {
    await enqueue([
      await f.bind(Market.huawei, file),
      await f.bind(Market.honor, file),
    ]);
    q.configure((parallel: 1, retries: 3, seconds: 5, increasing: true));
    await f.local.close();
    f.open();
    q = f.local.queue;
    await q.tick();
    expect(q.tasks.job(1).phase, TaskPhase.staged);
    expect(q.tasks.job(2).phase, TaskPhase.queued);
    expect(f.calls('file-upload'), isEmpty);
    await q.tick();
    expect(q.tasks.job(2).phase, TaskPhase.staged);
    expect(f.calls('file-upload'), hasLength(1));
  });

  test('日常调度跳过未到期的损坏快照，到期或重启仍校验原确认', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    final db = q.tasks.db;
    fillHistory(f, 2);
    db.execute("UPDATE release_jobs SET phase='waiting',due=500");
    db.execute("UPDATE release_jobs SET due=700 WHERE id=2");
    db.execute("UPDATE mock_confirmations SET payload='{' WHERE id=2");
    expect(q.tasks.dueJobs(499), isEmpty);
    final job = q.tasks.dueJobs(500).single;
    expect(job.id, 1);
    expect(job.files.single.hash, file.hash);
    expect(() => q.tasks.dueJobs(700), throwsFormatException);
    expect(() => q.tasks.pending, throwsFormatException);
  });

  test('同账号候选不能挤占后续账号名额，暂存过期不占并发', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    await q.tick();
    fillHistory(f, 3);
    q.tasks.db.execute(
      "UPDATE mock_confirmations SET revision=revision+100 WHERE id>1",
    );
    await enqueue([await f.bind(Market.honor, file)]);
    final db = q.tasks.db;
    db.execute("UPDATE release_jobs SET phase='queued' WHERE id<=2");
    db.execute("UPDATE release_jobs SET phase='staged' WHERE id=3");
    db.execute("UPDATE release_files SET expires=1 WHERE job=3");
    q.configure((parallel: 2, retries: 3, seconds: 5, increasing: true));
    expect(q.tasks.dueJobs(q.now).map((j) => j.id), [1, 3, 4]);
    expect(q.tasks.dueJobs(q.now, slots: 0).map((j) => j.id), [3]);
    expect(q.tasks.dueJobs(q.now, slots: 1).map((j) => j.id), [1, 3]);
    final busy = {q.tasks.job(1).account};
    expect(q.tasks.dueJobs(q.now, occupied: busy).map((j) => j.id), [3, 4]);
    expect(busy, hasLength(1));
    await q.tick();
    expect(q.tasks.job(2).phase, TaskPhase.queued);
    expect(q.tasks.job(3).phase, TaskPhase.expired);
    expect(q.tasks.job(4).phase, TaskPhase.staged);
  });

  test('千条同账号任务只读取首条，下一轮仍会检查后续任务文件', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    fillHistory(f, 1000);
    final db = q.tasks.db;
    db.execute("UPDATE release_jobs SET phase='queued'");
    db.execute('UPDATE release_files SET size=0 WHERE job=2');
    expect(q.tasks.dueJobs(q.now).single.id, 1);
    db.execute("UPDATE release_jobs SET phase='submitted' WHERE id=1");
    expect(() => q.tasks.dueJobs(q.now), throwsA(isA<DraftError>()));
  });

  test('未到期不解码，暂停不唤醒，取消后的未知结果仍只读核对', () async {
    await enqueue([await f.bind(Market.huawei, file)]);
    final db = q.tasks.db;
    for (final phase in ['waiting', 'processing']) {
      db.execute('UPDATE release_jobs SET phase=?, due=500, paused=0', [phase]);
      expect(q.tasks.dueJobs(499), isEmpty);
      expect(q.tasks.dueJobs(500), isNotEmpty);
      q.pause(1, true);
      expect(q.tasks.dueJobs(500), isEmpty);
      q.pause(1, false);
    }
    db.execute("UPDATE release_jobs SET phase='unknown', stopped=1, due=500");
    expect(q.tasks.dueJobs(499), isEmpty);
    expect(q.tasks.dueJobs(500), isNotEmpty);
    db.execute("UPDATE release_jobs SET phase='staged', stopped=0");
    db.execute("UPDATE release_files SET expires=700");
    expect(q.tasks.dueJobs(699), isEmpty);
    expect(q.tasks.dueJobs(700), isNotEmpty);
  });

  test('升级旧任务缺设备选择时只阻断小米，保留确认、副本和其他渠道', () async {
    final row = await f.bind(Market.xiaomi, file)
      ..action = PublishAction.automatic;
    await enqueue([row, await f.bind(Market.huawei, file)]);
    final db = q.tasks.db;
    db.execute(
      r'''UPDATE mock_confirmations SET payload=json_remove(payload,'$.targets[0].extras.suitableType') WHERE id=1''',
    );
    final old = db
        .select('SELECT payload FROM mock_confirmations')
        .single['payload'];
    await f.local.close();
    f.open();
    q = f.local.queue;
    await q.tick();
    expect(q.tasks.job(1).phase, TaskPhase.blocked);
    expect(q.tasks.job(1).message, contains('设备'));
    expect(f.calls('push'), isEmpty);
    expect(q.tasks.job(2).phase, TaskPhase.staged);
    expect(q.tasks.job(2).files.single.receipt, isNotNull);
    expect(
      q.tasks.db
          .select('SELECT payload FROM mock_confirmations')
          .single['payload'],
      old,
    );
    expect(f.store.copy(file.hash).existsSync(), isTrue);
  });

  test('测试说明误填密码不覆盖已保存草稿，暂存后也不能写入确认记录', () async {
    final row = await f.bind(Market.oppo, file);
    final draft = f.repo.read(1)..notes = '修复登录问题';
    draft.rows.add(row);
    f.repo.save(draft);
    const secret = '密码：synthetic-only';
    for (final value in [
      secret,
      'https://example.invalid/a?signature=private-url',
      'Bearer synthetic-only',
    ]) {
      row.extras['test_desc'] = value;
      expect(
        () => f.repo.save(draft),
        throwsA(
          isA<DraftError>().having(
            (e) => e.message,
            '提示',
            unsafeTestNoteMessage,
          ),
        ),
      );
    }
    expect(f.repo.read(1).rows.single.extras['test_desc'], '无需测试账号');
    await f.repo.confirm(
      await f.repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    await q.tick();
    expect(q.tasks.job(1).phase, TaskPhase.staged);
    expect(
      () => q.submit(
        1,
        PublishAction.automatic,
        '修复登录问题',
        details: {'test_desc': secret},
      ),
      throwsA(isA<DraftError>()),
    );
    expect(q.tasks.steps(1), isNot(contains('consent')));
    expect(q.events(1).toString(), isNot(contains(secret)));
    expect(f.calls('upd'), isEmpty);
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
