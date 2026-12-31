import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

class BatchVersions {
  BatchVersions(Database db, this._path) {
    db.updatesSync.listen((event) {
      if (event.tableName == 'mock_confirmations' ||
          event.tableName == 'release_batches') {
        clear();
      }
    });
  }
  final String _path;

  // Immutable confirmation snapshots. Keep at most eight visible pages per library.
  final _pages = <String, Future<Map<int, String>>>{};
  void clear() => _pages.clear();

  Future<Map<int, String>> read(List<int> ids) {
    final key = ids.join(',');
    final cached = _pages[key];
    if (cached != null) return cached;
    if (_pages.length >= 8) _pages.remove(_pages.keys.first);
    final result = _loadVersions(_path, ids);
    _pages[key] = result;
    result.onError((Object error, StackTrace trace) {
      if (_pages[key] == result) _pages.remove(key);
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
}
