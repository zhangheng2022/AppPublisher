part of 'package_store.dart';

extension _LibraryMigrations on PackageStore {
  void _migrate() {
    const version = 12;
    if (_db.userVersion > version) {
      throw const ImportFailure('请使用新版 AppPublisher 打开此数据库');
    }
    final upgrading = _db.userVersion < 7;
    final removeSimulation = _db.userVersion < 9;
    upgraded = _db.userVersion < version;
    _db.execute(
      upgrading ? 'PRAGMA foreign_keys=OFF' : 'PRAGMA foreign_keys=ON',
    );
    transaction(() {
      _db.execute('''
        CREATE TABLE IF NOT EXISTS apps(id INTEGER PRIMARY KEY, name TEXT NOT NULL, created INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS retired_apps(
          app INTEGER PRIMARY KEY REFERENCES apps,
          successor INTEGER REFERENCES apps CHECK (successor <> app));
        CREATE TABLE IF NOT EXISTS identities(platform TEXT, identifier TEXT, app INTEGER NOT NULL REFERENCES apps, confirmed INTEGER NOT NULL, PRIMARY KEY(platform,identifier));
        CREATE TABLE IF NOT EXISTS packages(
          hash TEXT PRIMARY KEY, filename TEXT NOT NULL, size INTEGER NOT NULL, platform TEXT NOT NULL, identifier TEXT NOT NULL,
          version TEXT NOT NULL, build TEXT NOT NULL, label TEXT, icon BLOB, signature TEXT NOT NULL, signer TEXT,
          app INTEGER REFERENCES apps, conflict TEXT, cached INTEGER NOT NULL, imported INTEGER NOT NULL, used INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS removed_packages(
          hash TEXT PRIMARY KEY REFERENCES packages(hash) ON DELETE CASCADE);
        CREATE TABLE IF NOT EXISTS policy(id INTEGER PRIMARY KEY, mode TEXT NOT NULL, threshold INTEGER NOT NULL);
        INSERT OR IGNORE INTO policy VALUES(1,'manual',3);
      ''');

      // Rebuild parents without rewriting references in the v5 task ledger.
      bool old(String table, String field) {
        final columns = _db.select('PRAGMA table_info($table)');
        return columns.isNotEmpty && !columns.any((r) => r['name'] == field);
      }

      final oldDrafts = upgrading && old('drafts', 'live');
      final oldAccounts = upgrading && old('accounts', 'online');
      if (oldDrafts) {
        _db.execute('''
          CREATE TEMP TABLE old_drafts AS SELECT * FROM drafts;
          CREATE TEMP TABLE old_rows AS SELECT * FROM draft_targets;
          CREATE TEMP TABLE old_snapshots AS SELECT * FROM mock_confirmations;
          DROP TABLE draft_targets; DROP TABLE drafts; DROP TABLE mock_confirmations;
        ''');
      }
      if (oldAccounts) {
        _db.execute('''
          ALTER TABLE accounts ADD COLUMN online INTEGER NOT NULL DEFAULT 0;
          CREATE TEMP TABLE old_links AS SELECT * FROM bindings;
          DROP TABLE bindings;
        ''');
      }
      accounts.install();
      drafts.install();
      if (old('packages', 'apk_kind')) {
        _db.execute('ALTER TABLE packages ADD COLUMN apk_kind TEXT');
      }
      tasks.install();
      if (old('release_batches', 'hidden')) {
        _db.execute(
          'ALTER TABLE release_batches ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (oldAccounts) {
        _db.execute(
          'INSERT INTO bindings SELECT * FROM old_links; DROP TABLE old_links',
        );
      }
      if (oldDrafts) {
        _db.execute("""
          INSERT INTO drafts SELECT *,0 FROM old_drafts;
          INSERT INTO draft_targets SELECT *,0,'{}',NULL,1,1 FROM old_rows;
          INSERT INTO mock_confirmations SELECT *,0 FROM old_snapshots;
          DROP TABLE old_drafts; DROP TABLE old_rows; DROP TABLE old_snapshots;
        """);
      }
      if (old('draft_targets', 'origin')) {
        _db.execute('ALTER TABLE draft_targets ADD COLUMN origin INTEGER');
      }
      _db.execute(
        'CREATE TABLE IF NOT EXISTS cache_cleanup(hash TEXT PRIMARY KEY)',
      );
      if (removeSimulation) _removeSimulation();
      if (upgrading) tasks.migrateReviews();
      if (upgraded && _db.select('PRAGMA foreign_key_check').isNotEmpty) {
        throw const ImportFailure('升级失败，原有引用不完整');
      }
      // Older drafts have no record of which choices were made individually.
      for (final field in ['package_override', 'action_override']) {
        if (old('draft_targets', field)) {
          _db.execute(
            'ALTER TABLE draft_targets ADD COLUMN $field INTEGER NOT NULL DEFAULT 1',
          );
        }
      }
      _db.userVersion = version;
    });
    _db.execute("PRAGMA foreign_keys=ON");
  }

  // Include completed jobs and legacy confirmations with no batch.
  Set<String> _references(int live) {
    final hashes = <String>{
      for (final row in _db.select(
        '''
        SELECT first_hash,second_hash FROM draft_targets WHERE live=?
        UNION ALL SELECT f.hash,NULL FROM release_files f
        JOIN release_jobs j ON j.id=f.job JOIN mock_confirmations c ON c.id=j.batch
        WHERE c.live=?
      ''',
        [live, live],
      ))
        ...row.values.whereType<String>(),
    };
    for (final row in _db.select(
      'SELECT payload FROM mock_confirmations WHERE live=?',
      [live],
    )) {
      final data = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
      final environment = data['environment'];
      if (live == 1
          ? environment != 'live'
          : environment != null && environment != 'simulation') {
        throw const ImportFailure('确认记录的发布环境冲突，已停止升级');
      }
      if (live == 0 && !data.containsKey('targets')) continue;
      for (final target in data['targets'] as List<dynamic>) {
        for (final file in target['files'] as List<dynamic>) {
          hashes.add(file['hash'] as String);
        }
      }
    }
    return hashes;
  }

  void _removeSimulation() {
    if (_db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw const ImportFailure('升级失败，原有引用不完整');
    }
    if (_db.select('''
      SELECT 1 FROM drafts WHERE live NOT IN (0,1)
      UNION ALL SELECT 1 FROM mock_confirmations WHERE live NOT IN (0,1)
      UNION ALL SELECT 1 FROM draft_targets t JOIN bindings b ON b.id=t.binding
        WHERE t.live=b.demo
      LIMIT 1
    ''').isNotEmpty) {
      throw const ImportFailure('历史数据的发布环境冲突，已停止升级');
    }
    final obsolete = _references(0).difference(_references(1));
    for (final hash in obsolete) {
      copy(hash); // Validate cache names before committing the migration.
      _db.execute(
        'INSERT OR IGNORE INTO cache_cleanup SELECT hash FROM packages WHERE hash=?',
        [hash],
      );
    }
    _db.execute('''
      CREATE TEMP TABLE obsolete_jobs AS SELECT id FROM release_jobs
        WHERE batch IN (SELECT id FROM mock_confirmations WHERE live=0);
      DROP TABLE IF EXISTS simulated_calls;
      DELETE FROM reviews WHERE job IN obsolete_jobs;
      DELETE FROM remote_steps WHERE job IN obsolete_jobs;
      DELETE FROM release_events WHERE job IN obsolete_jobs;
      DELETE FROM release_files WHERE job IN obsolete_jobs;
      DELETE FROM release_jobs WHERE id IN obsolete_jobs;
      DROP TABLE obsolete_jobs;
      DELETE FROM release_batches WHERE id IN (SELECT id FROM mock_confirmations WHERE live=0);
      DELETE FROM mock_confirmations WHERE live=0;
      DELETE FROM draft_targets WHERE live=0;
      DELETE FROM drafts WHERE live=0;
      DELETE FROM bindings WHERE demo=1;
      DELETE FROM accounts WHERE demo=1;
    ''');
  }

  void _finishCleanup() {
    final pending = _db.select('SELECT hash FROM cache_cleanup');
    if (pending.isEmpty) return;
    final keep = _references(1);
    for (final row in pending) {
      final hash = row['hash'] as String;
      try {
        if (!keep.contains(hash)) _removeCopy(hash);
        _db.execute('DELETE FROM cache_cleanup WHERE hash=?', [hash]);
      } on FileSystemException {
        // A locked file stays queued until the next open or reimport.
      }
    }
  }
}
