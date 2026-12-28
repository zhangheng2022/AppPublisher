import 'package:sqlite3/sqlite3.dart';

import '../accounts.dart';
import '../packages.dart';

class AccountStore {
  AccountStore(this._db);
  final Database _db;

  void install() {
    _db.execute('''
        CREATE TABLE IF NOT EXISTS accounts(
          id INTEGER PRIMARY KEY AUTOINCREMENT, market TEXT NOT NULL, alias TEXT NOT NULL,
          demo INTEGER NOT NULL, personal INTEGER NOT NULL, scope TEXT,
          credential TEXT UNIQUE, revision INTEGER NOT NULL DEFAULT 1,
          enabled INTEGER NOT NULL DEFAULT 1, deleting INTEGER NOT NULL DEFAULT 0,
          online INTEGER NOT NULL DEFAULT 0, CHECK ((demo=1 AND credential IS NULL) OR (demo=0 AND credential IS NOT NULL)),
          UNIQUE(id,market,demo)
        );
        CREATE TABLE IF NOT EXISTS bindings(
          id INTEGER PRIMARY KEY AUTOINCREMENT, account INTEGER NOT NULL,
          market TEXT NOT NULL, demo INTEGER NOT NULL, app INTEGER NOT NULL REFERENCES apps,
          platform TEXT NOT NULL, identifier TEXT NOT NULL, remote TEXT NOT NULL, title TEXT NOT NULL,
          matched INTEGER NOT NULL CHECK (matched IN (0,1)),
          FOREIGN KEY(account,market,demo) REFERENCES accounts(id,market,demo),
          FOREIGN KEY(platform,identifier) REFERENCES identities(platform,identifier),
          UNIQUE(market,demo,platform,identifier)
        );
        CREATE TABLE IF NOT EXISTS pending_bindings(
          account INTEGER NOT NULL REFERENCES accounts ON DELETE CASCADE,
          platform TEXT NOT NULL, identifier TEXT NOT NULL, remote TEXT NOT NULL,
          title TEXT NOT NULL, credential TEXT NOT NULL,
          PRIMARY KEY(account,platform,identifier)
        );
        CREATE TABLE IF NOT EXISTS credential_cleanup(key TEXT PRIMARY KEY);
      ''');
  }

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

  Accounts snapshot(Set<int> unavailable) => Accounts(
    [
      for (final row in _db.select(
        'SELECT * FROM accounts WHERE demo=0 ORDER BY market,id',
      ))
        Account(
          id: row['id'] as int,
          market: Market.values.byName(row['market'] as String),
          alias: row['alias'] as String,
          personal: row['personal'] == 1,
          scope: row['scope'] as String?,
          enabled: row['enabled'] == 1,
          deleting: row['deleting'] == 1,
          revision: row['revision'] as int,
          online: row['online'] == 1,
          available: !unavailable.contains(row['id']),
        ),
    ],
    [
      for (final row in _db.select(
        'SELECT * FROM bindings WHERE demo=0 ORDER BY id',
      ))
        AppLink(
          row['id'] as int,
          row['account'] as int,
          (
            appId: row['app'] as int,
            identity: (
              platform: row['platform'] as String,
              identifier: row['identifier'] as String,
            ),
          ),
          (
            identifier: row['identifier'] as String,
            remoteId: row['remote'] as String,
            name: row['title'] as String,
          ),
          row['matched'] == 1,
        ),
    ],
    waiting: [
      for (final row in _db.select(
        '''SELECT p.*, p.credential <> a.credential AS changed
        FROM pending_bindings p JOIN accounts a ON a.id=p.account
        WHERE a.demo=0 AND a.deleting=0''',
      ))
        (
          accountId: row['account'] as int,
          identity: (
            platform: row['platform'] as String,
            identifier: row['identifier'] as String,
          ),
          remote: (
            identifier: row['identifier'] as String,
            remoteId: row['remote'] as String,
            name: row['title'] as String,
          ),
          changed: row['changed'] == 1,
        ),
    ],
    pending: cleanup.length,
  );

  Map<int, String> get credentials => {
    for (final row in _db.select(
      'SELECT id,credential FROM accounts WHERE demo=0 AND deleting=0',
    ))
      row['id'] as int: row['credential'] as String,
  };
  List<String> get cleanup => [
    for (final row in _db.select('SELECT key FROM credential_cleanup'))
      row['key'] as String,
  ];
  void schedule(String key) =>
      _db.execute('INSERT OR IGNORE INTO credential_cleanup VALUES(?)', [key]);
  void _forget(String key) =>
      _db.execute('DELETE FROM credential_cleanup WHERE key=?', [key]);
  void cleared(String key) => transaction(() {
    _db.execute('DELETE FROM accounts WHERE credential=? AND deleting=1', [
      key,
    ]);
    _forget(key);
  });

  int saveInTransaction({
    required Account? old,
    required Market market,
    required String alias,
    required bool personal,
    required String? scope,
    required String? key,
    bool enabled = true,
  }) {
    if (key != null) _forget(key);
    if (old == null) {
      _db.execute(
        'INSERT INTO accounts(market,alias,demo,personal,scope,credential,enabled) VALUES(?,?,?,?,?,?,?)',
        [market.name, alias, 0, personal ? 1 : 0, scope, key, enabled ? 1 : 0],
      );
      return _db.lastInsertRowId;
    }
    if (key != null) {
      schedule(credentials[old.id]!);
    }
    _db.execute('UPDATE bindings SET matched=0 WHERE account=?', [old.id]);
    _db.execute(
      'UPDATE accounts SET online=0,alias=?,credential=coalesce(?,credential),revision=revision+1 WHERE id=?',
      [alias, key, old.id],
    );
    return old.id;
  }

  void enable(int id, bool enabled) => transaction(() {
    _db.execute(
      'UPDATE accounts SET online=0,enabled=?,revision=revision+1 WHERE id=?',
      [enabled ? 1 : 0, id],
    );
    _db.execute('UPDATE bindings SET matched=0 WHERE account=?', [id]);
  });

  void connect(Account a, bool value) => transaction(() {
    _db.execute(
      "UPDATE accounts SET online=?,revision=revision+1 WHERE id=? AND demo=0 AND revision=? AND enabled=1 AND deleting=0",
      [value ? 1 : 0, a.id, a.revision],
    );
    if (_db.updatedRows != 1) throw const AccountError('账号已变化');
    _db.execute('UPDATE bindings SET matched=0 WHERE account=?', [a.id]);
  });

  int? owner(Identity id) =>
      _db.select(
            'SELECT app FROM identities WHERE platform=? AND identifier=?',
            [id.platform, id.identifier],
          ).firstOrNull?['app']
          as int?;

  void deferBinding(int account, Identity id, StoreApp remote) {
    _db.execute(
      '''INSERT INTO pending_bindings(account,platform,identifier,remote,title,credential)
      SELECT id,?,?,?,?,credential FROM accounts WHERE id=? AND demo=0 AND deleting=0''',
      [id.platform, id.identifier, remote.remoteId, remote.name, account],
    );
  }

  void forgetBinding(int account, Identity id) => _db.execute(
    'DELETE FROM pending_bindings WHERE account=? AND platform=? AND identifier=?',
    [account, id.platform, id.identifier],
  );

  bool owns(AppTarget target) => _db.select(
    'SELECT 1 FROM identities WHERE app=? AND platform=? AND identifier=?',
    [target.appId, target.identity.platform, target.identity.identifier],
  ).isNotEmpty;

  void removeLink(int id) =>
      _db.execute('DELETE FROM bindings WHERE id=?', [id]);

  void bind(
    Account account,
    AppTarget target,
    StoreApp app,
    bool matched, {
    int? replace,
  }) {
    if (!owns(target)) throw const AccountError('请先在应用详情中确认包标识');
    if (replace != null) removeLink(replace);
    _db.execute(
      'INSERT INTO bindings(account,market,demo,app,platform,identifier,remote,title,matched) VALUES(?,?,?,?,?,?,?,?,?)',
      [
        account.id,
        account.market.name,
        0,
        target.appId,
        target.identity.platform,
        target.identity.identifier,
        app.remoteId,
        app.name,
        matched ? 1 : 0,
      ],
    );
    forgetBinding(account.id, target.identity);
  }

  void retire(Account account) {
    _db.execute('DELETE FROM pending_bindings WHERE account=?', [account.id]);
    schedule(credentials[account.id]!);
    _db.execute(
      'UPDATE accounts SET deleting=1,enabled=0,revision=revision+1 WHERE id=?',
      [account.id],
    );
  }
}
