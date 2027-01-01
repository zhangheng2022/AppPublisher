import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../models/accounts.dart';
import '../../models/publishing.dart';
import '../../models/release_tasks.dart';
import '../../models/review.dart';
import '../../services/database/package_store.dart';
import '../../services/database/task_store.dart';
import '../../services/stores/store_client.dart';
import '../../services/stores/validation.dart';
part 'live_queue.dart';
part 'review_queue.dart';

class ReleaseQueue {
  ReleaseQueue(this._store, {required this._live, DateTime Function()? clock})
    : clock = clock ?? DateTime.now {
    tasks.onQueued = _notify;
  }
  final PackageStore _store;
  final StoreAccess? _live;
  final _active = <int, StoreClient>{};
  final _verified = <(int, String)>{};
  final _working = <int, int>{};
  final _reviews = <int, Future<void>>{};
  final _reviewAccounts = <int>{};
  int _scanAt = 0;
  final DateTime Function() clock;
  TaskStore get tasks => _store.tasks;
  int get now => clock().millisecondsSinceEpoch;
  final _updates = StreamController<int?>.broadcast();
  final _progress =
      StreamController<
        ({int id, int attempt, String hash, int bytes})
      >.broadcast();
  Stream<int> progress(ReleaseTask job, TransferFile file) => _progress.stream
      .where(
        (e) =>
            e.id == job.id && e.attempt == job.attempt && e.hash == file.hash,
      )
      .map((e) => e.bytes);

  Stream<int?> get updates => _updates.stream;
  Timer? _timer;
  bool _closed = false, _busy = false, _recovered = false;
  bool _updating = false;
  bool get idleForUpdate =>
      !_closed &&
      !_busy &&
      error == null &&
      _working.isEmpty &&
      _reviews.isEmpty &&
      _active.isEmpty;

  bool pauseForUpdate() {
    if (!idleForUpdate || _updating) return false;
    _updating = true;
    return true;
  }

  void resumeAfterUpdate() => _updating = false;
  String? error;
  void _notify([int? batch]) {
    if (!_closed) _updates.add(batch);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    for (final client in _active.values) {
      client.close();
    }
    tasks.onQueued = null;
    _progress.close();
    _updates.close();
  }

  void start() {
    if (_closed || _timer != null) return;
    _timer = Timer.periodic(const Duration(milliseconds: 400), (_) => _run());
    unawaited(_run());
  }

  Future<void> _run() async {
    if (error != null) return;
    try {
      await tick();
    } catch (_) {
      error = '队列已暂停，请检查本地存储后重试。';
      _notify();
    }
  }

  void restart() {
    _recovered = false;
    error = null;
    unawaited(_run());
  }

  QueueSettings get settings => tasks.settings;
  ReleaseBatch? batch(int id) => tasks.batches(id: id).firstOrNull;
  BatchSummary? summary(int id) => tasks.summaries(batch: id).firstOrNull;
  List<BatchSummary> appHistory(int? appId) => tasks.summaries(app: appId);
  Future<Map<int, String>> versions(List<BatchSummary> visible) =>
      tasks.versions.read([for (final b in visible) b.id]);
  void deleteBatches(Set<int> ids) {
    if (_closed || _updating) throw const DraftError('队列暂不可用，请稍后重试');
    _store.transaction(() {
      for (final id in ids) {
        if (summary(id)?.canDelete != true) {
          throw DraftError('批次 #$id 未结束或已删除，本次未删除任何记录');
        }
        tasks.hideBatch(id);
      }
    });
    _notify();
  }

  Review? review(int id) => tasks.job(id).review;
  bool canConfirmSubmission(int id) => tasks.steps(id)['intent'] == 'review';
  List<({int at, String text})> events(int id) => tasks.history(id);

  Map<int, BatchSummary> activeByApp() {
    final active = <int, BatchSummary>{};
    // Summaries are newest first. An older pending decision takes precedence.
    for (final batch in tasks.summaries()) {
      if (batch.group == BatchGroup.finished) continue;
      final previous = active[batch.app];
      if (previous == null || batch.attention && !previous.attention) {
        active[batch.app] = batch;
      }
    }
    return active;
  }

  ({
    int total,
    int pending,
    BatchSummary? active,
    int matched,
    int pages,
    int current,
    Map<String, int> states,
    Map<int, String> apps,
    Set<Market> channels,
    List<BatchSummary> visible,
  })
  historyPage({
    int? appId,
    int? app,
    Market? market,
    String? status,
    BatchGroup? group,
    bool filters = false,
    int page = 0,
  }) {
    const pageSize = 20;
    final all = appHistory(appId);
    final states = <String, int>{};
    final apps = {for (final batch in all) batch.app: batch.name};
    final channels = all.expand((b) => b.jobs).map((j) => j.market).toSet();
    final pending = all.where((b) => b.attention).length;
    final scoped = all.where(
      (b) =>
          (app == null || b.app == app) && (group == null || b.group == group),
    );
    final filtered = <BatchSummary>[];
    for (final b in scoped) {
      final jobs = b.jobs.where((j) => market == null || j.market == market);
      for (final j in jobs) {
        if (j.stage != null || filters) {
          states.update(j.status, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      if (jobs.any((j) => status == null || j.status == status)) {
        filtered.add(b);
      }
    }
    final pages = (filtered.length + pageSize - 1) ~/ pageSize;
    final current = page >= 0 && page < pages ? page : 0;
    final rows = filtered.skip(current * pageSize).take(pageSize).toList();
    return (
      total: all.length,
      pending: pending,
      active: appId == null
          ? null
          : all
                .where(
                  (b) =>
                      pending > 0 ? b.attention : b.group == BatchGroup.running,
                )
                .firstOrNull,
      matched: filtered.length,
      pages: pages,
      current: current,
      states: states,
      apps: apps,
      channels: channels,
      visible: rows,
    );
  }

  void configure(QueueSettings settings) {
    tasks.configure(settings);
    _notify();
  }

  void _save(ReleaseTask job, [String? event]) {
    _store.transaction(() => tasks.save(job, now, event));
    _notify(event == null ? null : job.batch);
  }

  void _move(ReleaseTask job, TaskPhase phase, String message) {
    job.phase = phase;
    job.message = message;
    _save(job, message);
  }

  void _taskFailed(ReleaseTask job, String message) {
    _move(
      job,
      job.stopped ? TaskPhase.cancelled : TaskPhase.taskFailed,
      job.stopped ? '已取消后续操作，$message' : '$message，取消此目标后重新预检',
    );
  }

  void _command(
    int batch,
    int? target,
    void Function(ReleaseTask) action, {
    bool? pause,
  }) {
    _store.transaction(() {
      final b = tasks.batches(id: batch).single;
      if (target == null && pause != null) tasks.pauseBatch(batch, pause);
      for (final j in b.jobs) {
        if ((target == null || j.id == target) && !j.phase.terminal) action(j);
      }
    });
    _notify(batch);
  }

  void pause(int batch, bool value, {int? target}) {
    _command(batch, target, (j) {
      if (j.stopped) return;
      if (target != null) j.paused = value;
      if (value) _active[j.id]?.close();
      if (value && j.phase.running && j.phase != TaskPhase.processing) {
        j.phase = TaskPhase.queued;
      }
      tasks.save(
        j,
        now,
        '${target == null ? "批次" : "目标"}${value ? "暂停" : "恢复"}',
      );
    }, pause: value);
  }

  void cancel(int batch, {int? target}) {
    _command(batch, target, (j) {
      if (j.stopped) return;
      _active[j.id]?.close();
      j.stopped = true;
      j.paused = false;
      j.phase =
          j.phase.uncertain ||
              j.phase == TaskPhase.processing && j.market == Market.oppo
          ? TaskPhase.unknown
          : TaskPhase.cancelled;
      j.message = j.phase.uncertain ? '已停止后续操作，仍需核实已发送的请求' : '已取消后续操作，保留已有回执';
      tasks.save(j, now, j.message);
    });
  }

  bool retryLimited(ReleaseTask j) => j.due > now;

  void retry(int id) {
    final j = tasks.job(id);
    if (j.held ||
        j.stopped ||
        !(j.phase == TaskPhase.failed ||
            j.phase == TaskPhase.blocked ||
            j.phase == TaskPhase.waiting)) {
      return;
    }
    if (retryLimited(j)) throw const DraftError('请等重试间隔结束');
    j.automatic = false;
    j.due = 0;
    _move(j, TaskPhase.queued, '手动重试，重新核对文件与账号');
  }

  void submit(
    int id,
    PublishAction action,
    String notes, {
    Map<String, String> details = const {},
  }) {
    final j = tasks.job(id);
    if (j.phase != TaskPhase.staged ||
        j.held ||
        j.stopped ||
        j.files.any((f) => f.expired(now))) {
      throw const DraftError('目标已变化，请重新核对');
    }
    if (action != PublishAction.automatic &&
        action != PublishAction.scheduled &&
        !(j.market.liveManual && action == PublishAction.manual)) {
      throw const DraftError('请选择上线方式');
    }
    final issue = j.market.liveProblem(action, notes);
    if (issue != null) throw DraftError(issue);
    if (j.market == Market.honor &&
        (j.extras['languageId'] == null || details.containsKey('languageId'))) {
      throw const DraftError('请保留原任务，重新预检并确认荣耀更新语言');
    }
    final fields = {...j.extras, ...details};
    try {
      checkSchedule(action, fields, now);
      checkExtra(
        j.market,
        fields,
        store: {
          for (final key
              in (j.input['storeKeys'] as List<dynamic>? ?? const [])
                  .cast<String>())
            key: ?j.extras[key],
        },
      );
    } on StoreFailure catch (e) {
      throw DraftError(e.message);
    }
    j.action = action;
    j.notes = notes;
    j.phase = TaskPhase.queued;
    j.message = '已确认继续提审 · ${action.label}';
    _store.transaction(() {
      tasks.checkpoint(
        j.id,
        'consent',
        jsonEncode([action.name, notes, fields]),
      );
      tasks.save(j, now, j.message);
    });
    _notify(j.batch);
  }

  void reupload(int id) {
    final j = tasks.job(id);
    if (j.held || j.stopped || j.phase != TaskPhase.expired) return;
    for (final f in j.files.where((f) => f.expired(now))) {
      _verified.remove((id, f.hash));
      f.receipt = null;
      f.expires = null;
      f.offset = 0;
    }
    j.retries = 0;
    _move(j, TaskPhase.queued, '已确认重传过期文件');
  }

  int pollLimitedUntil(int id) =>
      int.tryParse(tasks.steps(id)['pollLimitedUntil'] ?? '') ?? 0;

  void reconcile(int id) {
    final j = tasks.job(id);
    if (!j.phase.uncertain) return;
    if (pollLimitedUntil(id) > now) throw const DraftError('请等商店查询限流结束');
    if (!_working.containsKey(id)) {
      j.due = 0;
      _save(j);
    }
  }

  String? _identityIssue(ReleaseTask j) {
    final data = _store.accounts.snapshot({});
    final account = data.find(j.account);
    final link = data.links
        .where((l) => l.id == j.input['binding'])
        .firstOrNull;
    if (account == null ||
        !account.online ||
        !account.usable ||
        account.market != j.market ||
        account.revision != j.input['revision'] ||
        link == null ||
        !link.matched ||
        link.accountId != account.id ||
        link.target.appId != j.app ||
        link.target.identity.identifier != j.identifier ||
        link.target.identity.platform != j.market.platform ||
        link.remote.remoteId != j.remote ||
        !_store.accounts.owns(link.target)) {
      return '账号或绑定已变更，请核对渠道配置并重新确认';
    }
    return null;
  }

  Future<void> _verify(ReleaseTask job) async {
    _move(job, TaskPhase.checking, '正在复核缓存与绑定');
    final revision = job.revision + 1;
    String? issue;
    final library = _store.snapshot();
    for (final f in job.files) {
      final item = library.find(f.hash);
      if (item == null ||
          !item.cached ||
          item.appId != job.app ||
          item.info.identity.identifier != job.identifier ||
          item.info.identity.platform != job.market.platform ||
          item.info.version != f.version ||
          item.info.build != f.build ||
          item.info.signature.status.blocked) {
        issue = '原安装包不可用，请恢复并重新核验';
        break;
      }
      try {
        final file = _store.copy(f.hash);
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
                FileSystemEntityType.file ||
            await file.length() != f.size ||
            (await sha256.bind(file.openRead()).single).toString() != f.hash) {
          issue = '缓存缺失或摘要变化，请重新导入原文件';
          break;
        }
      } catch (_) {
        issue = '副本读取失败，请重新导入原文件';
        break;
      }
      if (_closed) return;
    }
    if (_closed) return;
    final j = tasks.job(job.id);
    if (j.revision != revision || j.phase != TaskPhase.checking || j.held) {
      return;
    }
    issue ??= _identityIssue(j);
    if (issue != null) {
      _move(j, TaskPhase.blocked, issue);
    } else if (j.files.any((f) => f.expired(now))) {
      _move(j, TaskPhase.expired, '文件回执过期，需确认后重传');
    } else if (unverified(j) != null) {
      _move(j, TaskPhase.verifyReceipt, '请先到商店后台核实暂存回执是否仍有效');
    } else {
      await _deliver(j);
    }
  }

  Future<void> tick() async {
    if (_closed || _busy || _updating) return;
    _busy = true;
    try {
      final occupied = {..._reviewAccounts, ..._working.values};
      final limit = tasks.settings.parallel;
      var count = _working.length;
      var jobs = _recovered
          ? tasks.dueJobs(now, slots: limit - count, occupied: occupied)
          : tasks.pending;
      if (!_recovered) {
        var changed = false;
        for (final job in jobs) {
          if (job.market == Market.oppo &&
              job.stopped &&
              job.phase == TaskPhase.taskFailed) {
            changed = true;
            _taskFailed(job, 'OPPO 任务处理失败');
          } else if (job.phase.uncertain) {
            changed = true;
            job.due = pollLimitedUntil(job.id);
            _move(job, TaskPhase.unknown, '重启后只读核对商店结果');
          } else if (job.phase == TaskPhase.processing) {
            continue;
          } else if (job.phase.running ||
              (job.phase == TaskPhase.staged && !job.held)) {
            changed = true;
            _move(job, TaskPhase.queued, '重启后重新核对');
          }
        }
        _recovered = true;
        if (changed) jobs = tasks.pending;
      }
      if (jobs.isEmpty) return;
      final work = <Future<void>>[];
      for (final j in jobs) {
        if (_working.containsKey(j.id)) continue;
        if (j.phase == TaskPhase.staged &&
            !j.held &&
            !j.stopped &&
            j.files.any((f) => f.expired(now))) {
          _move(j, TaskPhase.expired, '文件回执过期，需确认后重传');
          continue;
        }
        if (count >= limit) continue;
        final poll =
            (j.phase == TaskPhase.unknown ||
                j.phase == TaskPhase.processing && !j.held) &&
            j.due <= now;
        if (!poll &&
            (j.held ||
                j.stopped ||
                !(j.phase == TaskPhase.queued ||
                    j.phase == TaskPhase.waiting && j.due <= now))) {
          continue;
        }
        if (!occupied.add(j.account)) continue;
        count++;
        _working[j.id] = j.account;
        final future = _workLive(j, poll);
        if (_timer == null) {
          work.add(future);
        } else {
          unawaited(future);
        }
      }
      await Future.wait(work);
    } finally {
      _busy = false;
      if (!_closed && error == null && (_timer == null || now >= _scanAt)) {
        _scanAt = now + 5000;
        await _pollDue();
      }
    }
  }
}
