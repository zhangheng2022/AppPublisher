import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../models/accounts.dart';
import '../../models/publishing.dart';

class DraftStore {
  DraftStore(this._db);
  final Database _db;

  void install() => _db.execute('''
    CREATE TABLE IF NOT EXISTS drafts(
      app INTEGER NOT NULL REFERENCES apps, revision INTEGER NOT NULL, notes TEXT NOT NULL, live INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(app,live));
    CREATE TABLE IF NOT EXISTS draft_targets(
      app INTEGER NOT NULL, binding INTEGER NOT NULL, market TEXT NOT NULL,
      identifier TEXT NOT NULL, account INTEGER NOT NULL, account_revision INTEGER NOT NULL,
      remote TEXT NOT NULL, dual INTEGER NOT NULL, first_hash TEXT, second_hash TEXT,
      action TEXT NOT NULL, notes TEXT, live INTEGER NOT NULL DEFAULT 0, extras TEXT NOT NULL, origin INTEGER, package_override INTEGER NOT NULL DEFAULT 1, action_override INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(app,live,binding), UNIQUE(app,live,market,identifier), FOREIGN KEY(app,live) REFERENCES drafts(app,live));
    CREATE TABLE IF NOT EXISTS mock_confirmations(
      id INTEGER PRIMARY KEY AUTOINCREMENT, app INTEGER NOT NULL REFERENCES apps,
      revision INTEGER NOT NULL, created INTEGER NOT NULL, payload TEXT NOT NULL, live INTEGER NOT NULL DEFAULT 0, UNIQUE(app,live,revision));
  ''');

  // Keep both the last committed selection and uncommitted replacements.
  final unsaved = <PublishDraft>{};

  Set<String> get protected => {
    for (final draft in unsaved)
      for (final row in draft.rows) ...row.hashes.nonNulls,
    for (final r in _db.select(
      'SELECT first_hash,second_hash FROM draft_targets',
    ))
      ...r.values.whereType<String>(),
  };

  bool has(int id) =>
      unsaved.any((d) => d.appId == id) ||
      _db.select("SELECT 1 FROM draft_targets WHERE app=? AND live=? LIMIT 1", [
        id,
        1,
      ]).isNotEmpty;

  PublishDraft read(int id) {
    final d = _db.select('SELECT * FROM drafts WHERE app=? AND live=?', [
      id,
      1,
    ]).firstOrNull;
    if (d == null) return PublishDraft(id);
    return PublishDraft(
      id,
      revision: d['revision'] as int,
      notes: d['notes'] as String,
      rows: [
        for (final r in _db.select(
          'SELECT * FROM draft_targets WHERE app=? AND live=? ORDER BY rowid',
          [id, 1],
        ))
          DraftTarget(
            origin: r['origin'] as int?,
            packageOverride: r['package_override'] == 1,
            actionOverride: r['action_override'] == 1,
            extras: Map<String, String>.from(
              jsonDecode(r['extras'] as String) as Map<String, dynamic>,
            ),
            linkId: r['binding'] as int,
            market: Market.values.byName(r['market'] as String),
            identifier: r['identifier'] as String,
            accountId: r['account'] as int,
            accountRevision: r['account_revision'] as int,
            remoteId: r['remote'] as String,
            dual: r['dual'] == 1,
            first: r['first_hash'] as String?,
            second: r['second_hash'] as String?,
            action: PublishAction.values.byName(r['action'] as String),
            notes: r['notes'] as String?,
          ),
      ],
    );
  }

  void merge(int source, int destination) {
    final from = read(source), into = read(destination);
    if (from.rows.isEmpty && from.notes.isEmpty) return;
    if (into.notes != from.notes) {
      // Preserve both sets of inherited notes even when only one draft has rows.
      if (into.rows.isEmpty && from.rows.isEmpty) {
        into.notes = [
          into.notes,
          from.notes,
        ].where((n) => n.isNotEmpty).join('\n');
      } else if (into.notes.isEmpty ||
          from.rows.isEmpty && from.notes.isNotEmpty) {
        for (final row in into.rows) {
          row.notes ??= into.notes;
        }
        into.notes = from.notes;
      } else {
        for (final row in from.rows) {
          row.notes ??= from.notes;
        }
      }
    }
    final common = into.rows
        .where((r) => !r.actionOverride)
        .firstOrNull
        ?.action;
    for (final row in from.rows) {
      if (common != null && row.action != common) row.actionOverride = true;
      into.rows.add(row);
    }
    write(into);
  }

  // Called inside the same transaction as the queue handoff, if any.
  void write(PublishDraft d) {
    if (_db.select('SELECT 1 FROM retired_apps WHERE app=?', [
      d.appId,
    ]).isNotEmpty) {
      throw const DraftError('应用已合并或删除，请返回应用管理');
    }
    _db.execute("INSERT OR IGNORE INTO drafts VALUES(?,0,'',?)", [d.appId, 1]);
    _db.execute(
      'UPDATE drafts SET revision=revision+1,notes=? WHERE app=? AND revision=? AND live=?',
      [d.notes, d.appId, d.revision, 1],
    );
    if (_db.updatedRows != 1) throw const DraftError('草稿已变化，请重新打开');
    _db.execute('DELETE FROM draft_targets WHERE app=? AND live=?', [
      d.appId,
      1,
    ]);
    for (final row in d.rows) {
      _db.execute(
        'INSERT INTO draft_targets(app,binding,market,identifier,account,account_revision,remote,dual,first_hash,second_hash,action,notes,live,extras,origin,package_override,action_override) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          d.appId,
          row.linkId,
          row.market.name,
          row.identifier,
          row.accountId,
          row.accountRevision,
          row.remoteId,
          row.dual ? 1 : 0,
          row.first,
          row.second,
          row.action.name,
          row.notes,
          1,
          jsonEncode(row.extras),
          row.origin,
          row.packageOverride ? 1 : 0,
          row.actionOverride ? 1 : 0,
        ],
      );
    }
  }

  int record(PublishDraft d, String payload) {
    _db.execute(
      'INSERT INTO mock_confirmations(app,revision,created,payload,live) VALUES(?,?,?,?,?)',
      [d.appId, d.revision, DateTime.now().millisecondsSinceEpoch, payload, 1],
    );
    return _db.lastInsertRowId;
  }
}
