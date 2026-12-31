import 'dart:convert';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../../models/accounts.dart';
import '../../models/publishing.dart';
import '../../models/review.dart';
import '../../models/release_tasks.dart';

class TaskStore {
  TaskStore(this.db, this._path) {
    db.updatesSync.listen((event) {
      if (event.tableName == 'mock_confirmations' ||
          event.tableName == 'release_batches') {
        clearVersions();
      }
    });
  }
  final String _path;
  final Database db;
  void Function()? onQueued;

  void install() => db.execute('''
    CREATE TABLE IF NOT EXISTS release_batches(
      id INTEGER PRIMARY KEY REFERENCES mock_confirmations, paused INTEGER NOT NULL DEFAULT 0,
      hidden INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS release_jobs(
      id INTEGER PRIMARY KEY AUTOINCREMENT, batch INTEGER NOT NULL REFERENCES release_batches,
      slot INTEGER NOT NULL, market TEXT NOT NULL, identifier TEXT NOT NULL, remote TEXT NOT NULL,
      phase TEXT NOT NULL, paused INTEGER NOT NULL DEFAULT 0, stopped INTEGER NOT NULL DEFAULT 0,
      action TEXT NOT NULL, notes TEXT NOT NULL, message TEXT NOT NULL DEFAULT '',
      retries INTEGER NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0,
      attempt INTEGER NOT NULL DEFAULT 0, automatic INTEGER NOT NULL DEFAULT 0,
      revision INTEGER NOT NULL DEFAULT 0, receipt TEXT, UNIQUE(batch,slot));
    CREATE TABLE IF NOT EXISTS release_files(
      job INTEGER NOT NULL REFERENCES release_jobs, position INTEGER NOT NULL,
      hash TEXT NOT NULL REFERENCES packages, size INTEGER NOT NULL, offset INTEGER NOT NULL DEFAULT 0,
      receipt TEXT, expires INTEGER, PRIMARY KEY(job,position));
    CREATE TABLE IF NOT EXISTS release_events(
      id INTEGER PRIMARY KEY, job INTEGER NOT NULL REFERENCES release_jobs, at INTEGER NOT NULL, detail TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS events_by_job ON release_events(job,id);
    CREATE TABLE IF NOT EXISTS queue_settings(
      id INTEGER PRIMARY KEY, parallel INTEGER, retries INTEGER, seconds INTEGER, increasing INTEGER);
    INSERT OR IGNORE INTO queue_settings VALUES(1,3,3,5,1);
    CREATE TABLE IF NOT EXISTS remote_steps(
      job INTEGER NOT NULL REFERENCES release_jobs, step TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(job,step));
    CREATE INDEX IF NOT EXISTS repairs_by_origin ON remote_steps(value,job) WHERE step='repairOf';
    CREATE TABLE IF NOT EXISTS reviews(
      job INTEGER PRIMARY KEY REFERENCES release_jobs, stage TEXT NOT NULL, source TEXT NOT NULL,
      revision INTEGER NOT NULL DEFAULT 0, checked INTEGER NOT NULL DEFAULT 0, due INTEGER, limited INTEGER NOT NULL DEFAULT 0,
      failures INTEGER NOT NULL DEFAULT 0, detail TEXT NOT NULL DEFAULT '', error TEXT NOT NULL DEFAULT '',
      intent INTEGER, release_receipt TEXT);
    CREATE INDEX IF NOT EXISTS reviews_due ON reviews(due);
  ''');

  void migrateReviews() {
    // Historic manual acknowledgements have stopped=1 but are still submitted.
    db.execute("""
      INSERT OR IGNORE INTO reviews(job,stage,source,due,detail)
      SELECT j.id, CASE WHEN j.market='xiaomi' OR (c.live=1 AND j.stopped=1)
        OR (c.live=1 AND j.market='apple' AND
          (SELECT count(*) FROM remote_steps s WHERE s.job=j.id AND s.step IN ('version','build','review'))<3)
        THEN 'unknown' ELSE 'submitted' END,
        CASE WHEN j.stopped=1 THEN 'manual' ELSE 'local' END,NULL,
        '历史受理记录，请先核对版本'
      FROM release_jobs j JOIN mock_confirmations c ON c.id=j.batch WHERE j.phase='submitted'
    """);
  }

  Iterable<int> dueReviews(int at) => db
      .select('SELECT job FROM reviews WHERE due<=? ORDER BY due,job', [at])
      .map((r) => r['job'] as int);

  bool reviewing(String market, String identifier, String remote) => db
      .select(
        """
    SELECT 1 FROM reviews v JOIN release_jobs j ON v.job=j.id JOIN mock_confirmations c ON c.id=j.batch
    WHERE c.live=1 AND j.market=? AND (j.identifier=? OR (?<>'' AND j.remote=?))
    AND v.stage NOT IN ('listed','rejected','withdrawn','offline') LIMIT 1
  """,
        [market, identifier, remote, remote],
      )
      .isNotEmpty;

  void updateReview(
    ReleaseTask j,
    int at, {
    required int? due,
    Observation? result,
    Evidence? source,
    String error = '',
    int limited = 0,
    bool releasing = false,
    String? receipt,
    String? event,
  }) {
    final before = j.review!;
    final stage = result?.stage ?? before.stage;
    final origin = source ?? before.source;
    db.execute(
      """UPDATE reviews SET stage=?,source=?,revision=revision+1,checked=?,due=?,limited=?,
      failures=?,detail=?,error=?,intent=coalesce(intent,?),release_receipt=coalesce(release_receipt,?)
      WHERE job=? AND revision=? AND (?=0 OR intent IS NULL)""",
      [
        stage.name,
        origin.name,
        result == null || releasing ? before.checked : at,
        due,
        limited,
        error.isEmpty ? 0 : before.failures + 1,
        result?.detail ?? before.detail,
        error,
        releasing ? at : null,
        receipt,
        j.id,
        before.revision,
        releasing ? 1 : 0,
      ],
    );
    if (db.updatedRows != 1) throw const DraftError('审核记录已更新，请重新核对');
    if (event != null ||
        before.stage != stage ||
        before.source != origin ||
        before.error != error ||
        result != null && before.detail != result.detail) {
      log(
        j.id,
        at,
        event ??
            (error.isNotEmpty
                ? error
                : '${origin.label} · ${stage.label} ${result?.detail ?? ""}'),
      );
    }
  }

  void checkpoint(int id, String step, String value) => db.execute(
    'INSERT OR REPLACE INTO remote_steps VALUES(?,?,?)',
    [id, step, value],
  );
  Map<String, String> steps(int id) => {
    for (final r in db.select(
      'SELECT step,value FROM remote_steps WHERE job=?',
      [id],
    ))
      r['step'] as String: r['value'] as String,
  };

  Set<String> get protected => {
    for (final r in db.select(
      // Either record may survive a damaged file index or confirmation.
      r"""
      SELECT f.hash FROM release_files f JOIN release_jobs j ON j.id=f.job
      WHERE j.phase NOT IN ('submitted','cancelled')
      UNION
      SELECT json_extract(f.value,'$.hash') FROM release_jobs j
      JOIN mock_confirmations c ON c.id=j.batch
      JOIN json_each(CASE WHEN json_valid(c.payload) THEN c.payload END,
                     '$.targets[' || j.slot || '].files') f
      WHERE j.phase NOT IN ('submitted','cancelled') AND f.type='object'
      """,
    ))
      if (r['hash'] case final String hash) hash,
  };

  QueueSettings get settings {
    final r = db.select('SELECT * FROM queue_settings WHERE id=1').single;
    return (
      parallel: r['parallel'] as int,
      retries: r['retries'] as int,
      seconds: r['seconds'] as int,
      increasing: r['increasing'] == 1,
    );
  }

  void configure(QueueSettings s) {
    if (s.parallel < 1 ||
        s.parallel > 20 ||
        s.retries < 0 ||
        s.retries > 10 ||
        s.seconds < 1 ||
        s.seconds > 3600) {
      throw const DraftError('并发数限 1–20，重试次数限 0–10，间隔限 1–3600 秒');
    }
    db.execute(
      'UPDATE queue_settings SET parallel=?,retries=?,seconds=?,increasing=? WHERE id=1',
      [s.parallel, s.retries, s.seconds, s.increasing ? 1 : 0],
    );
  }

  ReleaseTask? rejectedBuild(int app, Map<String, Object?> target) {
    final remote = target['remoteId'];
    final history = db.select(
      """
      SELECT j.id,j.phase FROM release_jobs j JOIN mock_confirmations c ON c.id=j.batch
      WHERE c.live=1 AND market=? AND (identifier=? OR (?<>'' AND remote=?))
        AND phase <> 'cancelled' ORDER BY j.id DESC
      """,
      [target['market'], target['identifier'], remote, remote],
    );
    final files = (target['files'] as List<Object?>)
        .cast<Map<String, Object?>>();
    ReleaseTask? match;
    for (final row in history) {
      if (row['phase'] != 'submitted') {
        throw DraftError('${target["identifier"]} 仍有未结束任务，请先在发布记录中处理');
      }
      final prior = job(row['id'] as int);
      if (!files.any(
        (file) =>
            prior.files.any((f) => f.hash == file['hash']) ||
            prior.containsBuild(
              file['version']! as String,
              file['build']! as String,
            ),
      )) {
        continue;
      }
      // Older rejections may belong to the same chain, never to another binding.
      if (prior.review?.stage != ReviewStage.rejected ||
          prior.app != app ||
          prior.identifier != target['identifier'] ||
          prior.remote != remote ||
          prior.account != target['account'] ||
          prior.input['binding'] != target['binding'] ||
          prior.input['revision'] != target['revision'] ||
          prior.files.length != files.length ||
          prior.files.indexed.any(
            (e) =>
                e.$2.role != files[e.$1]['role'] ||
                e.$2.build != files[e.$1]['build'],
          ) ||
          match == null && prior.id != history.first['id']) {
        throw DraftError('${target["identifier"]} 此构建已提审，请核对最新发布记录');
      }
      match ??= prior;
    }
    if (match != null &&
        target['origin'] != null &&
        target['origin'] != match.id) {
      throw const DraftError('驳回记录已更新，请从最新记录带回草稿');
    }
    return match;
  }

  // Must run in the same transaction that consumes the draft.
  void enqueue(int app, int batch, List<Map<String, Object?>> targets) {
    if (db.select('SELECT id FROM mock_confirmations WHERE id=? AND live=1', [
      batch,
    ]).isEmpty) {
      throw const DraftError('缺少真实发布确认');
    }
    db.execute('INSERT INTO release_batches(id) VALUES(?)', [batch]);
    for (final (slot, t) in targets.indexed) {
      final remote = t['remoteId'] as String;
      if (reviewing(
        t['market']! as String,
        t['identifier']! as String,
        remote,
      )) {
        throw const DraftError('该应用仍有待核实的审核或上架记录');
      }
      if (t['origin'] case final int origin) {
        final prior = job(origin);
        if (prior.review?.stage != ReviewStage.rejected ||
            prior.review?.resolution?.batch != null ||
            prior.market.name != t['market'] ||
            prior.identifier != t['identifier'] ||
            prior.remote != remote) {
          throw const DraftError('关联的审核记录已变化，请重新确认');
        }
      }
      final repeat = rejectedBuild(app, t);
      if (repeat?.review?.revision != t['repeatRevision'] ||
          repeat != null && repeat.id != t['origin']) {
        throw const DraftError('驳回记录已变化，请重新预检');
      }
      final files = t['files'] as List<Object?>;
      db.execute(
        'INSERT INTO release_jobs(batch,slot,market,identifier,remote,phase,action,notes) VALUES(?,?,?,?,?,?,?,?)',
        [
          batch,
          slot,
          t['market'],
          t['identifier'],
          remote,
          TaskPhase.queued.name,
          t['action'],
          t['notes'],
        ],
      );
      final id = db.lastInsertRowId;
      if (t['origin'] case final int origin) {
        checkpoint(id, 'repairOf', '$origin');
        log(origin, DateTime.now().millisecondsSinceEpoch, '修复目标已进入批次 #$batch');
      }
      for (final (position, obj) in files.indexed) {
        final file = obj! as Map<String, Object?>;
        db.execute(
          'INSERT INTO release_files(job,position,hash,size) SELECT ?,?,hash,size FROM packages WHERE hash=? AND cached=1',
          [id, position, file['hash']],
        );
        if (db.updatedRows != 1) throw const DraftError('副本不可用，请重新预检');
      }
      log(id, DateTime.now().millisecondsSinceEpoch, '已确认并加入发布队列');
    }
  }

  // Keep the confirmed app ID immutable. Only the history owner follows merges.
  static const _owner = 'COALESCE(retired.successor,c.app)';
  static const _history = 'LEFT JOIN retired_apps retired ON retired.app=c.app';
  // repairOf is written at enqueue. Only an accepted submission resolves the old job.
  static const _resolution = """
    CASE WHEN v.stage='rejected' THEN (
      SELECT n.batch FROM remote_steps s JOIN release_jobs n ON n.id=s.job
      JOIN mock_confirmations nc ON nc.id=n.batch
      WHERE s.step='repairOf' AND s.value=CAST(j.id AS TEXT)
        AND n.id>j.id AND n.phase='submitted' AND nc.live=1
        AND n.market=j.market AND n.identifier=j.identifier AND n.remote=j.remote
      ORDER BY n.id LIMIT 1
    ) END AS resubmitted,
    EXISTS(SELECT 1 FROM remote_steps WHERE job=j.id AND step='rejectionClosed') AS dismissed
  """;

  RejectionResolution? _readResolution(Row row) {
    if (row['stage'] != 'rejected') return null;
    final batch = row['resubmitted'] as int?;
    return batch != null || row['dismissed'] == 1
        ? RejectionResolution(batch)
        : null;
  }

  static const _join =
      '''
    SELECT j.*,b.paused AS batch_pause,c.app AS original_app,$_owner AS app,c.live,c.payload,c.created,s.value AS consent,v.stage,v.source,v.revision AS review_revision,v.checked,v.due AS review_due,v.limited,v.failures,v.detail,v.error,v.intent,v.release_receipt,$_resolution FROM release_jobs j
      JOIN release_batches b ON b.id=j.batch JOIN mock_confirmations c ON c.id=b.id $_history LEFT JOIN reviews v ON v.job=j.id
      LEFT JOIN remote_steps s ON s.job=j.id AND s.step='consent' ''';

  ReleaseTask _read(Row r, {List<Row>? fileRows}) {
    final batch = jsonDecode(r['payload'] as String) as Map<String, dynamic>;
    if (r['live'] != 1 ||
        batch['environment'] != 'live' ||
        batch['app'] != r['original_app']) {
      throw const DraftError('任务环境或应用不匹配');
    }
    final data =
        (batch['targets'] as List<dynamic>)[r['slot'] as int]
            as Map<String, dynamic>;
    if (r['market'] != data['market'] ||
        r['identifier'] != data['identifier'] ||
        r['remote'] != data['remoteId']) {
      throw const DraftError('任务目标与确认记录不一致');
    }
    final changed =
        r['action'] != data['action'] || r['notes'] != data['notes'];
    if (data['apkIcon'] == true && batch['acceptedApkIcon'] != true) {
      throw const DraftError('缺少小米 APK 图标确认');
    }
    if (data['resumeDraft'] != null && batch['acceptedDraft'] != true) {
      throw const DraftError('缺少 Apple 草稿确认');
    }
    if (data['signatureRisk'] == true &&
        batch['acceptedSignatureRisk'] != true) {
      throw const DraftError('缺少签名风险确认');
    }
    if (changed) {
      final saved = r['consent'] as String?;
      final consent = saved == null ? null : jsonDecode(saved);
      if (data['action'] != 'upload' ||
          consent is! List<dynamic> ||
          consent.length != 3 ||
          consent.first != r['action'] ||
          consent[1] != r['notes'] ||
          consent.last is! Map<String, dynamic>) {
        throw const DraftError('任务与真实发布确认不匹配');
      }
      if (data['manualKeys'] case final List<dynamic> keys) {
        final original = data['extras'] as Map<String, dynamic>;
        for (final e in (consent.last as Map<String, dynamic>).entries) {
          if (original[e.key] != e.value) keys.add(e.key);
        }
      }
      data['extras'] = consent.last;
    }
    final inputs = data['files'] as List<dynamic>;
    final files = <TransferFile>[];
    for (final f
        in fileRows ??
            db.select(
              'SELECT * FROM release_files WHERE job=? ORDER BY position',
              [r['id']],
            )) {
      final size = f['size'] as int, offset = f['offset'] as int;
      if (size <= 0 || offset < 0 || offset > size) {
        throw const DraftError('任务文件长度或进度异常');
      }
      final spec = inputs[f['position'] as int] as Map<String, dynamic>;
      if (f['hash'] != spec['hash']) throw const DraftError('文件引用与确认记录不一致');
      files.add(
        TransferFile(
          f['hash'] as String,
          spec['filename'] as String,
          spec['role'] as String,
          spec['version'] as String,
          spec['build'] as String,
          size,
          offset: offset,
          receipt: f['receipt'] as String?,
          expires: f['expires'] as int?,
        ),
      );
    }
    if (files.length != inputs.length || files.isEmpty) {
      throw const DraftError('任务文件记录不完整');
    }
    return ReleaseTask(
      review: r['stage'] == null
          ? null
          : Review(
              stage: ReviewStage.values.byName(r['stage'] as String),
              source: Evidence.values.byName(r['source'] as String),
              revision: r['review_revision'] as int,
              checked: r['checked'] as int,
              due: (r['review_due'] as int?) ?? 0,
              limited: r['limited'] as int,
              failures: r['failures'] as int,
              detail: r['detail'] as String,
              error: r['error'] as String,
              intent: r['intent'] as int?,
              receipt: r['release_receipt'] as String?,
              resolution: _readResolution(r),
            ),
      id: r['id'] as int,
      batch: r['batch'] as int,
      app: r['app'] as int,
      input: data,
      files: files,
      phase: TaskPhase.values.byName(r['phase'] as String),
      paused: r['paused'] == 1,
      batchPaused: r['batch_pause'] == 1,
      stopped: r['stopped'] == 1,
      action: PublishAction.values.byName(r['action'] as String),
      notes: r['notes'] as String,
      message: r['message'] as String,
      retries: r['retries'] as int,
      due: r['due'] as int,
      attempt: r['attempt'] as int,
      automatic: r['automatic'] == 1,
      revision: r['revision'] as int,
      receipt: r['receipt'] as String?,
    );
  }

  List<ReleaseTask> dueJobs(int now) => _pending(
    '''
    WHERE j.id IN (
      SELECT j.id FROM release_jobs j JOIN release_batches b ON j.batch=b.id
      WHERE (j.phase='unknown' AND j.due<=?1) OR
      (b.paused=0 AND j.paused=0 AND j.stopped=0 AND
        (j.phase='queued' OR (j.phase IN ('processing','waiting') AND j.due<=?1) OR
         (j.phase='staged' AND EXISTS(SELECT 1 FROM release_files f WHERE f.job=j.id AND f.expires<=?1))))
    )''',
    [now],
  );

  Map<int, List<Row>> _files(String filter, List<Object?> args) {
    final files = <int, List<Row>>{};
    for (final row in db.select('''
      SELECT f.* FROM release_files f JOIN release_jobs j ON j.id=f.job
      JOIN release_batches b ON b.id=j.batch
      JOIN mock_confirmations c ON c.id=j.batch $_history $filter ORDER BY f.job,f.position
    ''', args)) {
      (files[row['job'] as int] ??= []).add(row);
    }
    return files;
  }

  List<ReleaseTask> get pending =>
      _pending("WHERE j.phase NOT IN ('cancelled','submitted')", const []);

  List<ReleaseTask> _pending(String filter, List<Object?> args) {
    final records = db.select('$_join $filter ORDER BY j.id', args);
    if (records.isEmpty) return [];
    final files = _files(filter, args);
    return [
      for (final row in records)
        _read(row, fileRows: files[row['id']] ?? const []),
    ];
  }

  Map<String, String> lastMaterials(int app, DraftTarget row, String language) {
    final match = db.select(
      '''
      SELECT j.id FROM release_jobs j JOIN mock_confirmations c ON c.id=j.batch $_history
      WHERE $_owner=? AND c.live=1 AND j.market=? AND j.identifier=? AND j.remote=?
        AND j.action<>'upload' AND j.phase<>'cancelled'
      ORDER BY j.id DESC LIMIT 1
    ''',
      [app, row.market.name, row.identifier, row.remoteId],
    );
    if (match.isEmpty) return {};
    try {
      final previous = job(match.single['id'] as int);
      final input = previous.input;
      if (previous.account != row.accountId ||
          input['binding'] != row.linkId ||
          input['revision'] != row.accountRevision ||
          (input['language'] ?? '') != language) {
        return {};
      }
      return {
        for (final e in previous.extras.entries)
          if (row.market.fieldsForUpdate.containsKey(e.key) &&
              e.key != localizedNotes &&
              e.key != 'privacyUrl' &&
              !screenshots.containsKey(e.key) &&
              e.value.trim().isNotEmpty &&
              reusableTestNote(e) &&
              (!e.key.endsWith('_url') || !e.value.contains(RegExp('[?@#]'))))
            e.key: e.value,
      };
    } catch (_) {
      // An unreadable confirmation must not supply defaults to a new release.
      return {};
    }
  }

  ReleaseTask job(int id) =>
      _read(db.select('$_join WHERE j.id=?', [id]).single);
  void hideBatch(int id) =>
      db.execute('UPDATE release_batches SET hidden=1 WHERE id=?', [id]);

  List<BatchSummary> summaries({
    int? app,
    int? batch,
    bool includeHidden = false,
  }) {
    final result = <BatchSummary>[];
    for (final r in db.select(
      '''
      SELECT j.batch,$_owner AS app,a.name,c.created,j.market,j.phase,j.paused,b.paused AS batch_pause,
             v.stage,v.source,v.error,$_resolution
      FROM release_jobs j JOIN release_batches b ON b.id=j.batch
      JOIN mock_confirmations c ON c.id=b.id $_history JOIN apps a ON a.id=$_owner
      LEFT JOIN reviews v ON v.job=j.id
      WHERE c.live=1 ${includeHidden ? '' : 'AND b.hidden=0'}
        ${app == null ? '' : 'AND $_owner=?'} ${batch == null ? '' : 'AND j.batch=?'}
      ORDER BY j.batch DESC,j.slot''',
      [?app, ?batch],
    )) {
      final id = r['batch'] as int;
      if (result.isEmpty || result.last.id != id) {
        result.add(
          BatchSummary(
            id,
            r['app'] as int,
            r['name'] as String,
            r['created'] as int,
          ),
        );
      }
      result.last.jobs.add(
        TaskSummary(
          Market.values.byName(r['market'] as String),
          TaskPhase.values.byName(r['phase'] as String),
          r['paused'] == 1,
          r['batch_pause'] == 1,
          r['stage'] == null
              ? null
              : ReviewStage.values.byName(r['stage'] as String),
          r['source'] == null
              ? null
              : Evidence.values.byName(r['source'] as String),
          (r['error'] as String?)?.isNotEmpty ?? false,
          _readResolution(r),
        ),
      );
    }
    return result;
  }

  // Immutable confirmation snapshots. Keep at most eight visible pages per library.
  final _versions = <String, Future<Map<int, String>>>{};
  void clearVersions() => _versions.clear();

  Future<Map<int, String>> versions(List<int> ids) {
    final key = ids.join(',');
    final cached = _versions[key];
    if (cached != null) return cached;
    if (_versions.length >= 8) _versions.remove(_versions.keys.first);
    final result = _loadVersions(_path, ids);
    _versions[key] = result;
    result.onError((Object error, StackTrace trace) {
      if (_versions[key] == result) _versions.remove(key);
      return <int, String>{};
    });
    return result;
  }

  static Future<Map<int, String>> _loadVersions(String path, List<int> ids) =>
      Isolate.run(() => _readVersions(path, ids));

  static Map<int, String> _readVersions(String path, List<int> ids) {
    final reader = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      reader.execute('PRAGMA busy_timeout=250');
      // Release the read lock between batches so uploads can commit.
      final query = reader.prepare('''SELECT CASE WHEN json_valid(c.payload)
        THEN json_extract(c.payload,'\$.targets[' || j.slot || '].files[0].version') END AS version
        FROM release_jobs j JOIN mock_confirmations c ON c.id=j.batch
        JOIN release_batches b ON b.id=j.batch
        WHERE j.batch=? AND b.hidden=0 ORDER BY j.slot''');
      try {
        final versions = <int, String>{};
        for (final id in ids) {
          final values = <String>{};
          for (final row in query.select([id])) {
            final value = row['version'];
            values.add(value is String && value.isNotEmpty ? value : '版本记录异常');
          }
          if (values.isNotEmpty) versions[id] = values.join(' / ');
        }
        return versions;
      } finally {
        query.close();
      }
    } finally {
      reader.close();
    }
  }

  List<ReleaseBatch> batches({int? id, int? app}) {
    final where = [
      'b.hidden=0',
      if (id != null) 'j.batch=?',
      if (app != null) '$_owner=?',
    ];
    final filter = 'WHERE ${where.join(' AND ')}';
    final args = [?id, ?app];
    final files = _files(filter, args);
    final result = <ReleaseBatch>[];
    final names = {
      for (final row in db.select('SELECT id,name FROM apps'))
        row['id'] as int: row['name'] as String,
    };
    for (final r in db.select(
      '$_join $filter ORDER BY j.batch DESC, j.slot',
      args,
    )) {
      final task = _read(r, fileRows: files[r['id']] ?? const []);
      if (result.isEmpty || result.last.id != task.batch) {
        result.add(
          ReleaseBatch(
            task.batch,
            task.app,
            names[task.app]!,
            r['created'] as int,
            task.batchPaused,
            [],
          ),
        );
      }
      result.last.jobs.add(task);
    }
    return result;
  }

  void pauseBatch(int id, bool value) => db.execute(
    'UPDATE release_batches SET paused=? WHERE id=?',
    [value ? 1 : 0, id],
  );
  void log(int job, int at, String message) => db.execute(
    'INSERT INTO release_events(job,at,detail) VALUES(?,?,?)',
    [job, at, message],
  );
  List<({int at, String text})> history(int job) => [
    for (final r in db.select(
      'SELECT at,detail FROM release_events WHERE job=? ORDER BY id DESC',
      [job],
    ))
      (at: r['at'] as int, text: r['detail'] as String),
  ];

  // Called in the same transaction as the authorization and binding check.
  bool saveProgress(
    ReleaseTask job,
    TransferFile file,
    int bytes, {
    required int attempt,
    required int revision,
  }) {
    if (bytes < 0 || bytes > file.size) return false;
    db.execute(
      """
      UPDATE release_files SET offset=?
      WHERE job=? AND position=? AND hash=? AND size=? AND receipt IS NULL
        AND offset<=? AND EXISTS (
          SELECT 1 FROM release_jobs j JOIN release_batches b ON b.id=j.batch
          WHERE j.id=release_files.job AND j.batch=? AND j.attempt=? AND j.revision=?
          AND j.phase='sending' AND j.paused=0 AND j.stopped=0 AND b.paused=0 AND b.hidden=0)
    """,
      [
        bytes,
        job.id,
        job.files.indexOf(file),
        file.hash,
        file.size,
        bytes,
        job.batch,
        attempt,
        revision,
      ],
    );
    if (db.updatedRows != 1) return false;
    db.execute(
      'UPDATE release_jobs SET revision=revision+1 WHERE id=? AND revision=?',
      [job.id, revision],
    );
    if (db.updatedRows != 1) throw const DraftError('任务状态已变化，请刷新');
    return true;
  }

  void save(ReleaseTask j, int at, [String? event]) {
    db.execute(
      '''UPDATE release_jobs SET phase=?,paused=?,stopped=?,action=?,notes=?,message=?,
      retries=?,due=?,attempt=?,automatic=?,revision=revision+1,receipt=? WHERE id=? AND revision=?''',
      [
        j.phase.name,
        j.paused ? 1 : 0,
        j.stopped ? 1 : 0,
        j.action.name,
        j.notes,
        j.message,
        j.retries,
        j.due,
        j.attempt,
        j.automatic ? 1 : 0,
        j.receipt,
        j.id,
        j.revision,
      ],
    );
    if (db.updatedRows != 1) throw const DraftError('任务状态已变化，请刷新');
    for (final (index, f) in j.files.indexed) {
      db.execute(
        'UPDATE release_files SET offset=?,receipt=?,expires=? WHERE job=? AND position=?',
        [f.offset, f.receipt, f.expires, j.id, index],
      );
    }
    if (j.phase == TaskPhase.submitted) {
      final manual = j.stopped;
      final offline =
          manual || (j.market.name == 'xiaomi' && j.input['queryLive'] != true);
      db.execute(
        'INSERT OR IGNORE INTO reviews(job,stage,source,due,detail) VALUES(?,?,?,?,?)',
        [
          j.id,
          offline ? 'unknown' : 'submitted',
          manual ? 'manual' : 'local',
          offline ? null : at + 15000,
          offline ? '请在商店后台核实本次版本' : '',
        ],
      );
    }
    if (event != null) log(j.id, at, event);
  }
}
