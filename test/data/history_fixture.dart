import 'publish_fixture.dart';

// Repeat a single synthetic one-job batch for read-only history scenarios.
void fillHistory(PublishFixture f, int count) {
  final tasks = f.store.tasks;
  final db = tasks.db;
  final previous =
      db.select('SELECT MAX(id) AS id FROM release_batches').single['id']
          as int;
  db.execute("UPDATE release_jobs SET phase='submitted'");
  f.store.accounts.transaction(() {
    for (var i = previous + 1; i <= count; i++) {
      db.execute(
        'INSERT INTO mock_confirmations SELECT ?,app,revision+?,created,payload,live FROM mock_confirmations WHERE id=1',
        [i, i],
      );
      db.execute('INSERT INTO release_batches(id) VALUES(?)', [i]);
      db.execute(
        '''INSERT INTO release_jobs(id,batch,slot,market,identifier,remote,phase,action,notes)
          SELECT ?,?,slot,market,identifier,remote,phase,action,notes FROM release_jobs WHERE id=1''',
        [i, i],
      );
      db.execute(
        'INSERT INTO release_files(job,position,hash,size) SELECT ?,position,hash,size FROM release_files WHERE job=1',
        [i],
      );
    }
    tasks.migrateReviews();
  });
}
