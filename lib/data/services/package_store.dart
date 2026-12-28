import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../packages.dart';
import 'account_store.dart';
import 'draft_store.dart';
import 'task_store.dart';
import 'stores/store_client.dart';
import 'package_reader.dart';

Future<Directory> libraryDirectory() async {
  final local = Platform.environment['LOCALAPPDATA'];
  final base = Platform.isWindows && local != null
      ? p.join(local, 'AppPublisher')
      : (await getApplicationSupportDirectory()).path;
  return Directory(p.join(base, 'packages'));
}

class PackageStore {
  PackageStore._(this.root, this._lock, this._db);
  final Directory root;
  final RandomAccessFile _lock;
  final Database _db;
  late final accounts = AccountStore(_db);
  late final drafts = DraftStore(_db);
  StoreAccess? live;
  late final bool upgraded;
  late final tasks = TaskStore(_db);

  static PackageStore open(Directory root) {
    root.createSync(recursive: true);
    final lock = File(p.join(root.path, 'library.lock'))
        .openSync(mode: FileMode.append);
    Database? db;
    try {
      lock.lockSync(FileLock.exclusive);
      db = sqlite3.open(p.join(root.path, 'library.sqlite'));
      // A short-lived SQLite reader can otherwise interrupt a queue commit.
      db.execute('PRAGMA busy_timeout=250');
      if (db.userVersion > 9) {
        throw const ImportFailure('请使用新版 AppPublisher 打开此数据库');
      }
      db.execute('''
        PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS apps(id INTEGER PRIMARY KEY, name TEXT NOT NULL, created INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS identities(platform TEXT, identifier TEXT, app INTEGER NOT NULL REFERENCES apps, confirmed INTEGER NOT NULL, PRIMARY KEY(platform,identifier));
        CREATE TABLE IF NOT EXISTS packages(
          hash TEXT PRIMARY KEY, filename TEXT NOT NULL, size INTEGER NOT NULL, platform TEXT NOT NULL, identifier TEXT NOT NULL,
          version TEXT NOT NULL, build TEXT NOT NULL, label TEXT, icon BLOB, signature TEXT NOT NULL, signer TEXT,
          app INTEGER REFERENCES apps, conflict TEXT, cached INTEGER NOT NULL, imported INTEGER NOT NULL, used INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS policy(id INTEGER PRIMARY KEY, mode TEXT NOT NULL, threshold INTEGER NOT NULL);
        INSERT OR IGNORE INTO policy VALUES(1,'manual',3);
      ''');
      final store = PackageStore._(root, lock, db);
      final database = db;
      final upgrading = database.userVersion < 7;
      store.upgraded = database.userVersion < 9;
      if (upgrading) database.execute('PRAGMA foreign_keys=OFF');
      store.accounts.transaction(() {
        // Rebuild parents without rewriting references in the v5 task ledger.
        bool old(String table, String field) {
          final columns = database.select('PRAGMA table_info($table)');
          return columns.isNotEmpty && !columns.any((r) => r['name'] == field);
        }

        final drafts = upgrading && old('drafts', 'live');
        final accounts = upgrading && old('accounts', 'online');
        if (drafts) {
          database.execute('''
          CREATE TEMP TABLE old_drafts AS SELECT * FROM drafts;
          CREATE TEMP TABLE old_rows AS SELECT * FROM draft_targets;
          CREATE TEMP TABLE old_snapshots AS SELECT * FROM mock_confirmations;
          DROP TABLE draft_targets; DROP TABLE drafts; DROP TABLE mock_confirmations;
        ''');
        }
        if (accounts) {
          database.execute('''
          ALTER TABLE accounts ADD COLUMN online INTEGER NOT NULL DEFAULT 0;
          CREATE TEMP TABLE old_links AS SELECT * FROM bindings;
          DROP TABLE bindings;
        ''');
        }
        store.accounts.install();
        store.drafts.install();
        if (!database
            .select('PRAGMA table_info(packages)')
            .any((r) => r['name'] == 'apk_kind')) {
          database.execute('ALTER TABLE packages ADD COLUMN apk_kind TEXT');
        }
        store.tasks.install();
        if (accounts) {
          database.execute(
            'INSERT INTO bindings SELECT * FROM old_links; DROP TABLE old_links',
          );
        }
        if (drafts) {
          database.execute("""
          INSERT INTO drafts SELECT *,0 FROM old_drafts;
          INSERT INTO draft_targets SELECT *,0,'{}',NULL,1,1 FROM old_rows;
          INSERT INTO mock_confirmations SELECT *,0 FROM old_snapshots;
          DROP TABLE old_drafts; DROP TABLE old_rows; DROP TABLE old_snapshots;
        """);
        }
        if (old('draft_targets', 'origin')) {
          database.execute(
            'ALTER TABLE draft_targets ADD COLUMN origin INTEGER',
          );
        }
        database.execute(
          'CREATE TABLE IF NOT EXISTS cache_cleanup(hash TEXT PRIMARY KEY)',
        );
        if (store.upgraded) store._removeSimulation();
        if (upgrading) store.tasks.migrateReviews();
        if (store.upgraded &&
            database.select('PRAGMA foreign_key_check').isNotEmpty) {
          throw const ImportFailure('升级失败，原有引用不完整');
        }
        // Older drafts have no record of which choices were made individually.
        for (final field in ['package_override', 'action_override']) {
          if (old('draft_targets', field)) {
            database.execute(
              'ALTER TABLE draft_targets ADD COLUMN $field INTEGER NOT NULL DEFAULT 1',
            );
          }
        }
        database.userVersion = 9;
      });
      database.execute("PRAGMA foreign_keys=ON");
      store._recover();
      store._finishCleanup();
      return store;
    } catch (_) {
      db?.close();
      lock.closeSync();
      rethrow;
    }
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

  void close() {
    live?.close();
    _db.close();
    _lock.closeSync();
  }

  File get staging => File(p.join(root.path, 'incoming.part'));

  File copy(String hash) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw const ImportFailure('缓存标识无效');
    }
    return File(p.join(root.path, '$hash.bin'));
  }

  void _recover() {
    if (_db.select('PRAGMA quick_check').single.values.first != 'ok') {
      throw const ImportFailure('索引异常，已暂停清理');
    }
    if (staging.existsSync()) staging.deleteSync();
    for (final row in _db.select('SELECT hash,size,cached FROM packages')) {
      final hash = row['hash'] as String;
      final file = copy(hash);
      final valid =
          FileSystemEntity.typeSync(file.path, followLinks: false) ==
              FileSystemEntityType.file &&
          file.lengthSync() == row['size'];
      if (valid != (row['cached'] == 1)) _mark(hash, valid);
    }
  }

  void _mark(String hash, bool exists) => _db.execute(
    'UPDATE packages SET cached=? WHERE hash=?',
    [exists ? 1 : 0, hash],
  );

  Library snapshot() {
    final policy = _db.select('SELECT * FROM policy WHERE id=1').single;
    return Library(
      {
        for (final row in _db.select('SELECT id,name FROM apps ORDER BY name'))
          row['id'] as int: row['name'] as String,
      },
      [
        for (final row in _db.select(
          'SELECT * FROM packages ORDER BY imported DESC,rowid DESC',
        ))
          LocalPackage(
            hash: row['hash'] as String,
            filename: row['filename'] as String,
            size: row['size'] as int,
            info: PackageInfo(
              identity: (
                platform: row['platform'] as String,
                identifier: row['identifier'] as String,
              ),
              version: row['version'] as String,
              build: row['build'] as String,
              apkKind: row['apk_kind'] == null
                  ? null
                  : ApkKind.values.byName(row['apk_kind'] as String),
              label: row['label'] as String?,
              icon: row['icon'] as Uint8List?,
              signature: (
                status: Signature.values.byName(row['signature'] as String),
                signer: row['signer'] as String?,
              ),
            ),
            appId: row['app'] as int?,
            conflict: row['conflict'] as String?,
            cached: row['cached'] == 1,
            used: DateTime.fromMillisecondsSinceEpoch(row['used'] as int),
          ),
      ],
      (
        mode: CleanupMode.values.byName(policy['mode'] as String),
        limit: policy['threshold'] as int,
      ),
    );
  }

  int? owner(Identity id) =>
      _db.select(
            'SELECT app FROM identities WHERE platform=? AND identifier=?',
            [id.platform, id.identifier],
          ).firstOrNull?['app']
          as int?;

  void register(
    String hash,
    String name,
    int size,
    PackageInfo info,
    int? app,
    String? conflict,
    bool reuse,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = info.identity;
    _db.execute('DELETE FROM cache_cleanup WHERE hash=?', [hash]);
    _db.execute(
      '''
      INSERT INTO packages VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(hash) DO UPDATE SET used=excluded.used, apk_kind=excluded.apk_kind,
        signature=CASE WHEN excluded.signature='detected' THEN signature ELSE excluded.signature END,
        signer=coalesce(excluded.signer,signer)
    ''',
      [
        hash,
        name,
        size,
        id.platform,
        id.identifier,
        info.version,
        info.build,
        info.label,
        info.icon,
        info.signature.status.name,
        info.signature.signer,
        app,
        conflict,
        0,
        now,
        now,
        info.apkKind?.name,
      ],
    );
    // Persist the index first. Recovery can then reconcile either side of the rename.
    if (!reuse) staging.renameSync(copy(hash).path);
    _mark(hash, true);
  }

  void block(String hash, Signature signature) {
    _db.execute('UPDATE packages SET signature=? WHERE hash=?', [
      signature.name,
      hash,
    ]);
  }

  void setKind(String hash, ApkKind kind) => _db.execute(
    'UPDATE packages SET apk_kind=? WHERE hash=?',
    [kind.name, hash],
  );

  void confirm(LocalPackage item, {int? appId, String? name}) {
    final id = item.info.identity;
    final known = owner(id);
    if (known != null && appId != known) {
      throw const ImportFailure('此标识已关联其他应用，请核对归属');
    }
    if (appId == null &&
        (name == null || name.trim().isEmpty || name.trim().length > 80)) {
      throw const ImportFailure('请输入 1 至 80 个字符的应用名称');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('BEGIN IMMEDIATE');
    try {
      if (appId == null) {
        _db.execute('INSERT INTO apps(name,created) VALUES(?,?)', [
          name!.trim(),
          now,
        ]);
        appId = _db.lastInsertRowId;
      }
      if (known == null) {
        _db.execute('INSERT INTO identities VALUES(?,?,?,?)', [
          id.platform,
          id.identifier,
          appId,
          now,
        ]);
      }
      if (known == null) {
        _db.execute(
          '''UPDATE packages SET app=?,used=?
          WHERE platform=? AND identifier=? AND app IS NULL AND cached=1
          AND conflict IS NULL AND signature=? AND signer IS ?''',
          [
            appId,
            now,
            id.platform,
            id.identifier,
            item.info.signature.status.name,
            item.info.signature.signer,
          ],
        );
      }
      _db.execute(
        'UPDATE packages SET app=?,conflict=NULL,used=? WHERE hash=?',
        [appId, now, item.hash],
      );
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void savePolicy(Policy policy) => _db.execute(
    'UPDATE policy SET mode=?, threshold=? WHERE id=1',
    [policy.mode.name, policy.limit],
  );

  void touch(String hash) => _db.execute(
    'UPDATE packages SET used=? WHERE hash=?',
    [DateTime.now().millisecondsSinceEpoch, hash],
  );

  int remove(LocalPackage item) => _removeCopy(item.hash);

  int _removeCopy(String hash) {
    final file = copy(hash);
    var freed = 0;
    if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
        FileSystemEntityType.file) {
      final size = file.lengthSync();
      file.deleteSync();
      freed = size;
    }
    _mark(hash, false);
    return freed;
  }
}
