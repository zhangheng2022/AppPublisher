import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../accounts.dart';
import '../publishing.dart';
import '../release_tasks.dart';
import '../review.dart';
import '../services/offline_delivery.dart';
import '../services/package_store.dart';
import '../services/task_store.dart';
import '../services/stores/store_client.dart';
import '../services/stores/validation.dart';
part 'live_queue.dart';
part 'review_queue.dart';

class ReleaseQueue {
  ReleaseQueue(
    this._store, {
    DateTime Function()? clock,
    OfflineDelivery? delivery,
  }) : clock = clock ?? DateTime.now,
       delivery = delivery ?? OfflineDelivery(_store.tasks.db) {
    tasks.onQueued = _notify;
  }
  final PackageStore _store;
  final _active = <int, StoreClient>{};
  final _verified = <(int, String)>{};
  final _working = <int>{};
  final _reviews = <int, Future<void>>{};
  final _reviewAccounts = <int>{};
  int _scanAt = 0;
  final DateTime Function() clock;
  final OfflineDelivery delivery;
  TaskStore get tasks => _store.tasks;
  int get now => clock().millisecondsSinceEpoch;
  final _updates = StreamController<void>.broadcast();
  Stream<void> get updates => _updates.stream;
  Timer? _timer;
  bool _closed = false, _busy = false, _recovered = false;
  String? error;
  void _notify() {
    if (!_closed) _updates.add(null);
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    for (final client in _active.values) {
      client.close();
    }
    tasks.onQueued = null;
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

  void configure(QueueSettings settings) {
    tasks.configure(settings);
    _notify();
  }

  void _save(ReleaseTask job, [String? event]) {
    _store.accounts.transaction(() => tasks.save(job, now, event));
    _notify();
  }

  void _move(ReleaseTask job, TaskPhase phase, String message) {
    job.phase = phase;
    job.message = message;
    _save(job, message);
  }

  void _command(
    int batch,
    int? target,
    void Function(ReleaseTask) action, {
    bool? pause,
  }) {
    _store.accounts.transaction(() {
      final b = tasks.batches(id: batch).single;
      if (target == null && pause != null) tasks.pauseBatch(batch, pause);
      for (final j in b.jobs) {
        if ((target == null || j.id == target) && !j.phase.terminal) action(j);
      }
    });
    _notify();
  }

  void pause(int batch, bool value, {int? target}) {
    _command(batch, target, (j) {
      if (j.stopped) return;
      if (target != null) j.paused = value;
      if (value && j.live) _active[j.id]?.close();
      if (value &&
          j.phase.running &&
          !(j.live && j.phase == TaskPhase.processing)) {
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
      if (j.live) _active[j.id]?.close();
      j.stopped = true;
      j.paused = false;
      j.phase =
          j.phase.uncertain ||
              j.live &&
                  j.phase == TaskPhase.processing &&
                  j.market == Market.oppo
          ? TaskPhase.unknown
          : TaskPhase.cancelled;
      j.message = j.phase.uncertain ? '已停止后续操作，仍需核实已发送的请求' : '已取消后续操作，保留已有回执';
      tasks.save(j, now, j.message);
    });
  }

  bool retryLimited(ReleaseTask j) =>
      j.due > now && (j.live || delivery.query(j)?.outcome == Outcome.limited);

  void retry(int id) {
    final j = tasks.job(id);
    if (j.held ||
        j.stopped ||
        !(j.phase == TaskPhase.failed ||
            j.phase == TaskPhase.blocked ||
            j.phase == TaskPhase.waiting)) {
      return;
    }
    if (retryLimited(j)) throw DraftError(j.live ? '请等重试间隔结束' : '请等限流结束后再试');
    final last = j.live ? null : delivery.query(j);
    if (last?.outcome == Outcome.rejected) {
      throw const DraftError('渠道已拒绝，请取消此目标并修复资料后重新确认');
    }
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
        !(j.market.manual && action == PublishAction.manual)) {
      throw const DraftError('请选择上线方式');
    }
    final issue = j.live
        ? j.market.liveProblem(action, notes)
        : j.market.reviewProblem(action, notes);
    if (issue != null) throw DraftError(issue);
    final fields = {
      if (j.live) ...Fields.from(object(j.input['extras'])),
      ...details,
    };
    if (j.live) {
      try {
        checkExtra(j.market, fields);
      } on StoreFailure catch (e) {
        throw DraftError(e.message);
      }
    }
    j.action = action;
    j.notes = notes;
    j.phase = TaskPhase.queued;
    j.message = '已确认继续提审 · ${action.label}';
    _store.accounts.transaction(() {
      if (j.live) {
        tasks.checkpoint(
          j.id,
          'consent',
          jsonEncode([action.name, notes, fields]),
        );
      }
      tasks.save(j, now, j.message);
    });
    _notify();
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

  void reconcile(int id) {
    final j = tasks.job(id);
    if (!j.phase.uncertain) return;
    if (j.live) {
      if (!_working.contains(id)) {
        j.due = 0;
        _save(j);
      }
      return;
    }
    final reply = delivery.query(j);
    if (reply == null) {
      if (j.phase == TaskPhase.unknown && j.due > now) return;
      j.due = now + 30000;
      const message = '暂时查不到受理结果，请核实回执，禁止重发';
      final changed = j.message != message;
      j.phase = TaskPhase.unknown;
      j.message = message;
      _save(j, changed ? message : null);
      return;
    }
    if (reply.outcome != Outcome.accepted) {
      if (j.stopped) {
        _move(j, TaskPhase.cancelled, '核实未受理，已取消');
        return;
      }
      if (reply.outcome == Outcome.rejected) {
        _move(j, TaskPhase.blocked, '模拟渠道拒绝，请检查发布资料');
        return;
      }
      final s = tasks.settings;
      final limited = reply.outcome == Outcome.limited;
      final reason = limited ? '渠道限流' : '传输中断，已核实未受理';
      final delay = s.seconds * (s.increasing ? pow(3, j.retries).toInt() : 1);
      final auto = j.retries < s.retries;
      j.due = now + 1000 * max(limited ? 60 : 0, auto ? delay : 0);
      j.automatic = auto;
      _move(
        j,
        auto ? TaskPhase.waiting : TaskPhase.failed,
        auto ? '$reason，等待重试' : '$reason，请手动重试',
      );
      return;
    }
    final receipt = 'SIM-${j.id}-${j.attempt}';
    j.retries = 0;
    j.due = 0;
    final file = j.next;
    if (file == null) {
      j.receipt = receipt;
      _move(j, TaskPhase.submitted, '已核实提审受理 · $receipt');
      return;
    }
    file.receipt = receipt;
    file.offset = file.size;
    final life = delivery.lifetime(j.market);
    file.expires = life == null ? null : reply.at + life;
    if (j.stopped) {
      _move(j, TaskPhase.cancelled, '已保留文件回执 $receipt，后续操作已取消');
    } else if (j.market == Market.apple) {
      j.due = now + 2400;
      _move(j, TaskPhase.processing, '上传完成，等待模拟构建处理');
    } else {
      _afterFile(j);
    }
  }

  void _afterFile(ReleaseTask j) {
    if (j.next != null) {
      _move(j, TaskPhase.queued, '已有文件回执，继续核对下一份');
    } else if (j.action == PublishAction.upload) {
      _move(j, TaskPhase.staged, '已收到全部文件回执，继续提审须再次确认');
    } else {
      _move(j, TaskPhase.queued, '文件已就绪，等待执行已确认的提审');
    }
  }

  void _dispatch(ReleaseTask j) {
    if (j.automatic) j.retries++;
    j.automatic = false;
    j.attempt++;
    j.due = 0;
    // Commit intent first. Recovery may only query this attempt, never replay it.
    _move(j, TaskPhase.sending, '第 ${j.attempt} 次请求 · ${j.next?.name ?? "提审"}');
    if (!delivery.send(j, now)) {
      final pending = tasks.job(j.id);
      pending.due = now + 4000;
      _move(pending, TaskPhase.unknown, '回执丢失，等待只读核实');
    }
  }

  String? _identityIssue(ReleaseTask j) {
    final data = _store.accounts.snapshot({});
    final account = data.find(j.account);
    final link = data.links
        .where((l) => l.id == j.input['binding'])
        .firstOrNull;
    if (account == null ||
        (j.live ? (account.demo || !account.online) : !account.demo) ||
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
      if (!job.live && f.receipt != null && !delivery.verified(job.id, f)) {
        issue = '无法核实原文件回执，请核对记录';
        break;
      }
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
    } else if (j.live && unverified(j) != null) {
      _move(j, TaskPhase.verifyReceipt, '请先到商店后台核实暂存回执是否仍有效');
    } else if (j.live) {
      await _deliver(j);
    } else if (j.next != null) {
      _move(
        j,
        TaskPhase.uploading,
        '${j.next!.offset > 0 ? "从已核实的模拟断点继续" : "开始上传"} · ${j.next!.name}',
      );
    } else if (j.market == Market.apple && j.due > now) {
      _move(j, TaskPhase.processing, '等待构建处理');
    } else if (j.action != PublishAction.upload) {
      _dispatch(j);
    } else {
      _afterFile(j);
    }
  }

  void _advance(ReleaseTask job) {
    if (job.live) return;
    if (job.phase.uncertain) {
      if (job.due <= now) reconcile(job.id);
      return;
    }
    if (job.held || job.stopped) return;
    if (job.phase == TaskPhase.staged && job.files.any((f) => f.expired(now))) {
      _move(job, TaskPhase.expired, '文件回执过期，需确认后重传');
      return;
    }
    if (job.phase == TaskPhase.processing) {
      if (job.due <= now) _afterFile(job);
      return;
    }
    if (job.phase != TaskPhase.uploading) return;
    final file = job.next!;
    final issue = _identityIssue(job);
    if (issue != null) {
      _move(job, TaskPhase.blocked, issue);
      return;
    }
    // In the offline channel every simulated chunk is acknowledged locally.
    final end = file.offset + (file.size + 11) ~/ 12;
    if (end >= file.size) {
      _dispatch(job);
    } else {
      file.offset = end;
      _save(job);
    }
  }

  Future<void> tick() async {
    if (_closed || _busy) return;
    _busy = true;
    try {
      if (_recovered && !tasks.hasWork(now)) return;
      final pending = tasks.pending;
      if (!_recovered) {
        for (final job in pending) {
          if (job.live && job.phase.uncertain) {
            job.due = 0;
            _move(job, TaskPhase.unknown, '重启后只读核对商店结果');
          } else if (job.live && job.phase == TaskPhase.processing) {
            continue;
          } else if (job.phase.running ||
              (job.phase == TaskPhase.staged && !job.held)) {
            _move(job, TaskPhase.queued, '重启后重新核对');
          } else if (job.phase.uncertain) {
            reconcile(job.id);
          }
        }
        _recovered = true;
      } else {
        for (final job in pending) {
          _advance(job);
        }
      }
      if (pending.isEmpty) return;
      final jobs = tasks.pending;
      final running = jobs.where(
        (j) => j.live
            ? _working.contains(j.id)
            : j.active || j.phase == TaskPhase.sending,
      );
      final occupied = {..._reviewAccounts, ...running.map((j) => j.account)};
      final limit = tasks.settings.parallel;
      var count = running.length;
      final work = <Future<void>>[];
      for (final j in jobs) {
        if (count >= limit) break;
        if (_working.contains(j.id)) continue;
        final poll =
            j.live &&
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
        if (j.live) {
          _working.add(j.id);
          final future = _workLive(j, poll);
          if (_timer == null) {
            work.add(future);
          } else {
            unawaited(future);
          }
        } else {
          work.add(_verify(j));
        }
      }
      await Future.wait(work);
      if (!_closed && jobs.any((j) => j.phase == TaskPhase.waiting)) _notify();
    } finally {
      _busy = false;
      if (!_closed && error == null && (_timer == null || now >= _scanAt)) {
        _scanAt = now + 5000;
        await _pollDue();
      }
    }
  }
}
