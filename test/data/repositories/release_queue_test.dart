import 'package:app_publisher/data/accounts.dart';
import 'package:app_publisher/data/packages.dart';
import 'package:app_publisher/data/publishing.dart';
import 'package:app_publisher/data/release_tasks.dart';
import 'package:app_publisher/data/repositories/release_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../fixtures.dart';
import '../live_fixture.dart';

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
    q = f.packages.queue;
  });
  tearDown(() {
    q.close();
    f.dispose();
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
    f.packages.close();
    f.open();
    q = f.packages.queue;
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
    f.packages.close();
    f.open();
    q = f.packages.queue;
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
    f.packages.close();
    f.open();
    await f.packages.queue.tick();
    expect(f.store.tasks.job(1).phase, TaskPhase.cancelled);
    expect(f.requests, isEmpty);
  });
}
