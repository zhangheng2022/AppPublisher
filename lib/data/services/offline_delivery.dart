import 'package:sqlite3/sqlite3.dart';

import '../accounts.dart';
import '../release_tasks.dart';

enum Outcome { accepted, interrupted, limited, rejected, missing }

typedef CallResult = ({Outcome outcome, int at});

// The simulated store commits separately from the client so a restart can
// recover a lost response without replaying a write.
class OfflineDelivery {
  OfflineDelivery(this._db);
  final Database _db;

  Outcome respond(ReleaseTask task) => switch (task.market) {
    Market.honor when task.attempt == 1 => Outcome.interrupted,
    Market.apple ||
    Market.huawei ||
    Market.honor ||
    Market.xiaomi ||
    Market.oppo ||
    Market.vivo ||
    Market.tencent => Outcome.accepted,
  };

  bool send(ReleaseTask job, int now) {
    final result = respond(job);
    if (result == Outcome.missing) return false;
    _db.execute('INSERT INTO simulated_calls VALUES(?,?,?,?,?)', [
      job.id,
      job.attempt,
      job.step,
      result.name,
      now,
    ]);
    return job.market != Market.tencent || job.step != 'review';
  }

  bool verified(int id, TransferFile file) => _db
      .select(
        """SELECT 1 FROM simulated_calls WHERE job=? AND step=? AND result='accepted'
       AND 'SIM-' || job || '-' || attempt = ?""",
        [id, file.role, file.receipt],
      )
      .isNotEmpty;

  CallResult? query(ReleaseTask job) {
    final r = _db.select(
      'SELECT result,at FROM simulated_calls WHERE job=? AND attempt=? AND step=?',
      [job.id, job.attempt, job.step],
    ).firstOrNull;
    return r == null
        ? null
        : (
            outcome: Outcome.values.byName(r['result'] as String),
            at: r['at'] as int,
          );
  }

  // Short, synthetic lifetimes for deterministic rehearsal, not vendor limits.
  int? lifetime(Market market) => switch (market) {
    Market.vivo => const Duration(minutes: 10).inMilliseconds,
    Market.oppo || Market.tencent => const Duration(days: 2).inMilliseconds,
    _ => null,
  };
}
