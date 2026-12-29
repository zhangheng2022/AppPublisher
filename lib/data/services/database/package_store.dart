import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../models/packages.dart';
import '../../models/release_tasks.dart';
import 'account_store.dart';
import 'draft_store.dart';
import 'task_store.dart';
import '../packages/package_reader.dart';

part 'library_migrations.dart';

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
  late final accounts = AccountStore(_db, transaction);
  late final drafts = DraftStore(_db);
  late final bool upgraded;
  late final tasks = TaskStore(_db);

  T transaction<T>(T Function() action) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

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
      final store = PackageStore._(root, lock, db);
      store._migrate();
      store._recover();
      store._finishCleanup();
      store._cleanDeleted();
      return store;
    } catch (_) {
      db?.close();
      lock.closeSync();
      rethrow;
    }
  }

  void close() {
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
        for (final row in _db.select(
          'SELECT id,name FROM apps WHERE id NOT IN (SELECT app FROM retired_apps) ORDER BY name',
        ))
          row['id'] as int: row['name'] as String,
      },
      [
        for (final row in _db.select(
          'SELECT * FROM packages WHERE app IS NULL OR app NOT IN (SELECT app FROM retired_apps) ORDER BY imported DESC,rowid DESC',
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
      {
        for (final row in _db.select(
          'SELECT platform,identifier,app FROM identities ORDER BY rowid',
        ))
          (
            platform: row['platform'] as String,
            identifier: row['identifier'] as String,
          ): row['app'] as int,
      },
    );
  }

  int? owner(Identity id) => accounts.owner(id);

  int saveApp(String name, List<Identity> additions, {int? appId}) =>
      transaction(() {
        name = name.trim();
        if (name.isEmpty ||
            name.length > 80 ||
            name.contains(RegExp(r'[\x00-\x1f]'))) {
          throw const ImportFailure('请输入 1 至 80 个字符的应用名称');
        }
        if (appId == null && additions.isEmpty) {
          throw const ImportFailure('请至少填写一个平台的包标识');
        }
        final now = DateTime.now().millisecondsSinceEpoch;
        if (appId == null) {
          _db.execute('INSERT INTO apps(name,created) VALUES(?,?)', [
            name,
            now,
          ]);
        } else {
          _requireActive(appId);
          _db.execute('UPDATE apps SET name=? WHERE id=?', [name, appId]);
          if (_db.updatedRows != 1) throw const ImportFailure('应用不存在');
        }
        final app = appId ?? _db.lastInsertRowId;
        for (final id in additions) {
          if (!validIdentifier(id)) {
            throw ImportFailure('请检查 ${id.platform} 包标识的格式');
          }
          if (owner(id) != null) {
            throw ImportFailure('${id.identifier} 已关联应用，请核对归属');
          }
          _db.execute('INSERT INTO identities VALUES(?,?,?,?)', [
            id.platform,
            id.identifier,
            app,
            now,
          ]);
        }
        return app;
      });

  void _requireActive(int id) {
    if (_db.select(
      'SELECT 1 FROM apps WHERE id=? AND id NOT IN (SELECT app FROM retired_apps)',
      [id],
    ).isEmpty) {
      throw const ImportFailure('应用已合并或删除，请返回应用管理');
    }
  }

  void retireApp(int source, {int? destination}) {
    transaction(() {
      if (source == destination) throw const ImportFailure('请选择不同的应用');
      for (final id in [source, ?destination]) {
        _requireActive(id);
        if (drafts.unsaved.any((d) => d.appId == id)) {
          throw const ImportFailure('有尚未保存的草稿，请先保存');
        }
        if (tasks
            .summaries(app: id)
            .expand((b) => b.jobs)
            .any(
              (j) =>
                  !j.phase.terminal ||
                  j.stage != null && !j.stage!.finished ||
                  j.phase == TaskPhase.submitted && j.stage == null,
            )) {
          throw const ImportFailure('有未结束的发布、审核或上架任务，请先到发布记录处理');
        }
      }
      if (destination != null) {
        drafts.merge(source, destination);
        for (final table in ['bindings', 'packages', 'identities']) {
          _db.execute('UPDATE $table SET app=? WHERE app=?', [
            destination,
            source,
          ]);
        }
        _db.execute('UPDATE retired_apps SET successor=? WHERE successor=?', [
          destination,
          source,
        ]);
      } else {
        _db.execute('DELETE FROM bindings WHERE app=?', [source]);
        _db.execute('DELETE FROM identities WHERE app=?', [source]);
      }
      _db.execute('DELETE FROM draft_targets WHERE app=?', [source]);
      _db.execute('DELETE FROM drafts WHERE app=?', [source]);
      if (destination == null) {
        final protected = {...drafts.protected, ...tasks.protected};
        for (final row in _db.select('SELECT hash FROM packages WHERE app=?', [
          source,
        ])) {
          final hash = row['hash'] as String;
          copy(hash);
          if (protected.contains(hash)) {
            throw const ImportFailure('安装包仍被其他草稿或任务使用');
          }
        }
      }
      _db.execute('INSERT INTO retired_apps VALUES(?,?)', [
        source,
        destination,
      ]);
    });
    if (destination == null) _cleanDeleted();
  }

  // Commit the removal first. A locked copy will be retried at next startup.
  void _cleanDeleted() {
    for (final row in _db.select('''
      SELECT hash FROM packages WHERE app IN (SELECT app FROM retired_apps)
        AND (cached=1 OR hash NOT IN (SELECT hash FROM release_files))
    ''')) {
      final hash = row['hash'] as String;
      try {
        _removeCopy(hash);
        _db.execute(
          'DELETE FROM packages WHERE hash=? AND hash NOT IN (SELECT hash FROM release_files)',
          [hash],
        );
      } on FileSystemException {
        continue;
      }
    }
  }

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
        app=CASE WHEN packages.app IN (SELECT app FROM retired_apps) THEN excluded.app ELSE packages.app END,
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
    transaction(() {
      if (appId == null) {
        _db.execute('INSERT INTO apps(name,created) VALUES(?,?)', [
          name!.trim(),
          now,
        ]);
        appId = _db.lastInsertRowId;
      }
      _requireActive(appId!);
      if (known == null) {
        _db.execute('INSERT INTO identities VALUES(?,?,?,?)', [
          id.platform,
          id.identifier,
          appId,
          now,
        ]);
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
    });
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
