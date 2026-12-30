part of 'release_queue.dart';

extension ReviewQueue on ReleaseQueue {
  bool reviewing(int id) => _reviews.containsKey(id);

  bool _occupied(int account) =>
      _reviewAccounts.contains(account) ||
      tasks.pending.any(
        (j) =>
            j.account == account &&
            (_working.contains(j.id) ||
                j.phase.running ||
                j.phase == TaskPhase.sending),
      );

  Future<void> _pollDue() async {
    for (final id in tasks.dueReviews(now)) {
      if (_closed || _reviews.length >= tasks.settings.parallel) break;
      final j = tasks.job(id);
      if (_occupied(j.account)) continue;
      final future = refreshReview(id);
      if (_timer == null) {
        await future;
      } else {
        unawaited(
          future.catchError((Object e) {
            if (!_closed) {
              error = '审核记录写入失败，请检查本地存储';
              _notify();
            }
          }),
        );
      }
    }
  }

  Future<void> refreshReview(int id) => _beginReview(id, null);
  Future<void> releaseVersion(int id, {required int revision}) =>
      _beginReview(id, revision);

  Future<void> _beginReview(int id, int? releaseRevision) {
    if (_updating) throw const DraftError('正在准备更新，请稍后重试');
    if (_closed) throw const DraftError('队列已关闭');
    final pending = _reviews[id];
    if (pending != null && releaseRevision == null) return pending;
    final j = tasks.job(id), r = j.review;
    if (r == null) {
      throw const DraftError('请在后台核对该版本');
    }
    if (r.resolution != null && releaseRevision == null) {
      return Future.value();
    }
    if (pending != null || _occupied(j.account)) {
      throw const DraftError('当前账号正在执行操作，请稍后再试');
    }
    if (r.limited > now) throw const DraftError('请等商店限流结束后再试');
    if (releaseRevision != null &&
        (releaseRevision != r.revision ||
            !r.canRelease ||
            j.action != PublishAction.manual ||
            j.market != Market.apple ||
            r.source != Evidence.store)) {
      throw const DraftError('无法放行，请重新核对版本和授权');
    }
    _reviewAccounts.add(j.account);
    final work = _inspectReview(j, releaseRevision != null).whenComplete(() {
      _reviews.remove(id);
      _reviewAccounts.remove(j.account);
      _active.remove(id)?.close();
      _notify();
    });
    _reviews[id] = work;
    _notify();
    return work;
  }

  int? _nextReview(ReviewStage stage, ReleaseTask job) {
    if (stage.finished || stage == ReviewStage.conflict) return null;
    if (job.market == Market.honor) {
      return now + const Duration(hours: 3).inMilliseconds;
    }
    final minutes = switch (stage) {
      ReviewStage.processing || ReviewStage.releasing => 5,
      ReviewStage.ready => 60,
      _ => 15,
    };
    return now + minutes * 60000 + (job.id * 7919) % 30000;
  }

  void _record(
    ReleaseTask j,
    Observation result, {
    required Evidence source,
    bool intent = false,
    String? receipt,
    String? event,
  }) {
    final manual = source == Evidence.manual;
    if (!manual &&
        j.action == PublishAction.scheduled &&
        result.stage == ReviewStage.processing) {
      final instant = releaseInstant(j.extras[releaseTimeKey]);
      if (instant != null && instant.millisecondsSinceEpoch > now) {
        result = const Observation(
          ReviewStage.scheduled,
          '商店待上架，实际可用时间以在架核实为准',
        );
      }
    }
    _store.transaction(
      () => tasks.updateReview(
        j,
        now,
        result: result,
        source: source,
        due:
            manual ||
                j.market == Market.xiaomi && result.stage == ReviewStage.unknown
            ? null
            : _nextReview(result.stage, j),
        limited: manual ? j.review!.limited : 0,
        releasing: intent,
        receipt: receipt,
        event: event,
      ),
    );
    _notify(
      j.review?.stage == result.stage && j.review?.source == source
          ? null
          : j.batch,
    );
  }

  Future<void> _inspectReview(ReleaseTask job, bool release) async {
    final id = job.id;
    var j = job;
    const source = Evidence.store;
    bool current() {
      if (_closed) return false;
      final latest = tasks.job(id).review;
      return latest?.revision == j.review!.revision &&
          latest?.resolution == null;
    }

    try {
      final api = await _session(j);
      if (!current()) return;
      var result = await api.reviewStatus(j);
      if (!current()) return;
      require(_identityIssue(j) == null, '账号或绑定已变化，请重新核实');
      // A version-only query may still return the previous submission's rejection.
      if (j.repeatsBuild && api.checkpoints['seenReview'] == null) {
        final reviewId = api.checkpoints['review'];
        final newSubmission =
            (j.market == Market.honor || j.market == Market.apple) &&
            reviewId != null &&
            reviewId != tasks.steps(j.origin!)['review'];
        if (result.stage == ReviewStage.reviewing) {
          api.remember('seenReview', '1');
        } else if (result.stage == ReviewStage.rejected && !newSubmission) {
          result = const Observation(
            ReviewStage.unknown,
            '同号构建曾被驳回，无法确认此次审核结果，请在后台核实',
          );
        }
      }
      final old = j.review!;
      // An inconclusive lookup is not evidence against a manual decision.
      if (old.source == Evidence.manual &&
          result.stage == ReviewStage.unknown) {
        return;
      }
      if (old.source == Evidence.manual &&
          old.stage != ReviewStage.unknown &&
          old.stage != ReviewStage.conflict &&
          old.stage != result.stage) {
        _record(
          j,
          Observation(
            ReviewStage.conflict,
            '人工记录为${old.stage.label}，接口显示${result.stage.label}，请核实',
          ),
          source: source,
        );
        return;
      }
      if (old.stage.finished && old.stage != result.stage) return;
      if (old.intent != null &&
          !result.stage.finished &&
          now - old.intent! >= const Duration(days: 1).inMilliseconds) {
        _record(
          j,
          const Observation(
            ReviewStage.releasing,
            '放行已超过 24 小时，请核对商店后台。不会重新发送请求。',
          ),
          source: source,
        );
        return;
      }
      if (!release || result.stage != ReviewStage.ready) {
        if (old.intent != null &&
            !result.stage.finished &&
            result.stage != ReviewStage.processing) {
          _record(
            j,
            Observation(
              ReviewStage.releasing,
              '已记录放行意图，商店最新状态为${result.stage.label}，仅可查询',
            ),
            source: source,
          );
        } else {
          _record(j, result, source: source);
        }
        return;
      }
      void claim() {
        require(
          current() && _identityIssue(j) == null && j.review!.canRelease,
          '账号或目标变化，已停止放行',
        );
        _record(
          j,
          const Observation(ReviewStage.releasing, '放行请求待核实'),
          source: source,
          intent: true,
          event: '已二次确认放行 · 第 1 次请求 · ${j.identifier} (${j.builds})',
        );
        j = tasks.job(id);
      }

      api.beforeWrite = claim;
      final receipt = await api.releaseApple(
        j.remote,
        api.checkpoints['version']!,
        build: api.checkpoints['build']!,
        confirmed: true,
      );
      if (!current()) return;
      _record(
        j,
        const Observation(ReviewStage.processing, '已请求上架，等待确认实际在架版本'),
        source: source,
        receipt: receipt,
      );
    } catch (e) {
      if (!current()) return;
      final old = j.review!;
      final issue = _identityIssue(j);
      final retry = e is StoreFailure ? e.retryAfter : null;
      final limited = retry == null ? 0 : now + retry * 1000;
      final delay = min(3600000, 60000 * (1 << min(6, old.failures)));
      final reason =
          issue ??
          (old.intent != null
              ? '放行结果待核实，禁止重发'
              : e is StoreFailure
              ? e.message
              : '商店数据不完整，未改变审核结论');
      _store.transaction(
        () => tasks.updateReview(
          j,
          now,
          error: reason,
          limited: limited,
          due:
              issue != null ||
                  old.stage.finished ||
                  old.source == Evidence.manual
              ? null
              : max(limited, now + delay),
        ),
      );
    }
  }

  void finishRejection(int id, {required int revision}) {
    final batch = _store.transaction(() {
      final job = tasks.job(id);
      final r = job.review;
      if (_closed ||
          _updating ||
          reviewing(id) ||
          r == null ||
          r.revision != revision ||
          r.resolution != null ||
          r.source != Evidence.manual ||
          r.stage != ReviewStage.rejected) {
        throw const DraftError('审核记录已更新或正在核对，请刷新后再试');
      }
      tasks.checkpoint(id, 'rejectionClosed', '1');
      tasks.log(id, now, '已结束处理，保留人工驳回记录');
      return job.batch;
    });
    _notify(batch);
  }

  void recordReview(
    int id, {
    required int revision,
    required String identifier,
    required String version,
    required String builds,
    required ReviewStage stage,
    String note = '',
  }) {
    final j = tasks.job(id);
    final old = j.review;
    if (reviewing(id) ||
        old == null ||
        old.resolution != null ||
        old.revision != revision ||
        identifier != j.identifier ||
        version != j.version ||
        builds != j.builds ||
        !{
          ReviewStage.listed,
          ReviewStage.rejected,
          ReviewStage.reviewing,
        }.contains(stage)) {
      throw const DraftError('请核对最新目标、完整包标识、版本及构建号');
    }
    if (old.stage.finished && old.source != Evidence.manual) {
      throw const DraftError('已由商店确认的结果不可覆盖');
    }
    if (note.isNotEmpty && !safeReviewText(note)) {
      throw const DraftError('备注限 300 字，不能含网址或凭证');
    }
    final conflict =
        old.source == Evidence.store &&
        {ReviewStage.ready, ReviewStage.processing}.contains(old.stage) &&
        old.intent == null;
    final result = conflict ? ReviewStage.conflict : stage;
    final text = conflict
        ? '接口显示${old.stage.label}，人工记录为${stage.label}，请核实'
        : note;
    _record(
      j,
      Observation(result, text),
      source: Evidence.manual,
      event: '人工核实 · $identifier ${j.version} ($builds) · ${stage.label} $note',
    );
  }
}
