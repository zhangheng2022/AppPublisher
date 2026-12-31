part of 'release_queue.dart';

extension LiveQueue on ReleaseQueue {
  Future<void> _workLive(ReleaseTask job, bool poll) async {
    try {
      if (poll &&
          !(job.market == Market.huawei && job.phase == TaskPhase.processing)) {
        await _poll(job);
      } else {
        await _verify(job);
      }
    } catch (_) {
      if (!_closed) {
        error = '队列已暂停，请检查本地存储后重试。';
        _notify();
      }
    } finally {
      _working.remove(job.id);
      _active.remove(job.id)?.close();
      _notify();
    }
  }

  Future<StoreClient> _session(ReleaseTask j) async {
    require(_identityIssue(j) == null, '账号或绑定已变化，请重新核对');
    final account = _store.accounts.snapshot({}).find(j.account)!;
    final access = _live;
    if (access == null) throw const StoreFailure('当前不可连接商店');
    final api = await access.open(account);
    if (_closed) {
      api.close();
      throw const StoreFailure('队列关闭');
    }
    _active[j.id] = api;
    api.checkpoints.addAll(tasks.steps(j.id));
    api.save = (k, v) {
      if (!_closed) tasks.checkpoint(j.id, k, v);
    };
    return api;
  }

  void _uncertain(ReleaseTask j, String reason) {
    j.due = now + 30000;
    _move(j, TaskPhase.unknown, '$reason。请核实商店记录，禁止重发');
  }

  Future<void> _poll(ReleaseTask j) async {
    final steps = tasks.steps(j.id);
    if ((int.tryParse(steps['pollLimitedUntil'] ?? '') ?? 0) > now) return;
    if (steps['intent'] == 'prepare' || steps['intent'] == 'bind') {
      j.due = 0x1fffffffffffff;
      _move(j, TaskPhase.unknown, '商店草稿可能已修改，本次未发起提审，请在后台核实');
      return;
    }
    try {
      final api = await _session(j);
      if (j.market == Market.apple &&
          steps['intent'] == 'single' &&
          steps['review'] == null &&
          steps['upload'] != null) {
        final build = await api.appleBuild(
          steps['upload']!,
          j.remote,
          j.files.first,
        );
        if (_closed) return;
        final latest = tasks.job(j.id);
        if (latest.phase.terminal) return;
        if (build != null) {
          api.remember('build', build);
          final file = latest.files.single;
          file.receipt = steps['upload'];
          file.offset = file.size;
          latest.due = 0;
          if (latest.stopped) {
            _move(latest, TaskPhase.cancelled, '构建已收到，停止后续操作');
          } else if (latest.action == PublishAction.upload) {
            _move(latest, TaskPhase.staged, 'Apple 构建可用，未提审');
          } else {
            _move(latest, TaskPhase.queued, 'Apple 构建可用，等待核对提审范围');
          }
          return;
        }
        if (latest.phase == TaskPhase.processing) {
          final delivered = int.tryParse(steps['deliveredAt'] ?? '');
          if (delivered == null) api.remember('deliveredAt', '$now');
          final delayed =
              delivered != null &&
              now - delivered >= const Duration(days: 1).inMilliseconds;
          latest.due =
              now + (delayed ? const Duration(hours: 1).inMilliseconds : 30000);
          if (delayed) {
            latest.message =
                'Apple 构建处理已满 24 小时，请在 App Store Connect 核实。后续每小时查询，不会重新上传';
          }
          _save(latest);
          return;
        }
      } else if (steps['intent'] == 'review') {
        final since = int.tryParse(steps['pollStart'] ?? '') ?? now;
        final timedOut =
            now - since >= const Duration(minutes: 15).inMilliseconds;
        final accepted = j.market == Market.apple
            ? steps['review'] != null &&
                  await api.appleAccepted(j, steps['review']!)
            : await api.checkAndroid(j, timedOut: timedOut);
        if (_closed) return;
        final latest = tasks.job(j.id);
        if (accepted) {
          latest.receipt = steps['review'];
          _move(latest, TaskPhase.submitted, '已核对商店受理结果，未确认上架');
          return;
        }
        if (latest.phase == TaskPhase.processing) {
          if (steps['pollStart'] == null) api.remember('pollStart', '$now');
          if (timedOut) {
            _uncertain(latest, '处理超时，请核对应用详情');
            return;
          }
          latest.due = now + 30000;
          _save(latest);
          return;
        }
      }
    } catch (e) {
      if (_closed) return;
      final latest = tasks.job(j.id);
      if (latest.phase.terminal) return;
      if (e is StoreFailure && e.retryAfter != null) {
        latest.due = now + 1000 * e.retryAfter!;
        latest.message = '商店查询限流，将按要求稍后只读核对';
        _store.transaction(() {
          tasks.checkpoint(latest.id, 'pollLimitedUntil', '${latest.due}');
          tasks.save(latest, now, latest.message);
        });
        _notify(latest.batch);
        return;
      }
      if (e is StoreTaskFailed) {
        _taskFailed(latest, e.message);
        return;
      }
      if (e is StoreFailure && latest.phase == TaskPhase.processing) {
        _uncertain(latest, e.message);
        return;
      }
    }
    if (_closed) return;
    final latest = tasks.job(j.id);
    if (!latest.phase.terminal) {
      latest.due = 0x1fffffffffffff;
      _move(latest, TaskPhase.unknown, '无法自动确认，请在商店后台核对版本和受理记录');
    }
  }

  TransferFile? unverified(ReleaseTask j) {
    if (j.market == Market.apple ||
        (j.market == Market.huawei && tasks.steps(j.id).containsKey('bound'))) {
      return null;
    }
    return j.files
        .where((f) => f.receipt != null && !_verified.contains((j.id, f.hash)))
        .firstOrNull;
  }

  void verifyFile(int id, String hash, {required bool valid}) {
    final j = tasks.job(id);
    final file = unverified(j);
    if (j.phase != TaskPhase.verifyReceipt ||
        j.held ||
        j.stopped ||
        file == null ||
        file.hash != hash) {
      throw const DraftError('文件已发生变化，请重新核对');
    }
    if (valid) {
      _verified.add((id, hash));
      _move(j, TaskPhase.queued, '人工核对 ${file.name} 暂存有效');
    } else {
      file.expires = now;
      _move(j, TaskPhase.expired, '人工核对 ${file.name} 暂存无效，需要重新上传');
    }
  }

  void resolveManually(
    int id,
    String identifier,
    String version, {
    required bool submitted,
  }) {
    final j = tasks.job(id);
    if (j.phase != TaskPhase.unknown ||
        _working.containsKey(id) ||
        identifier != j.identifier ||
        version != j.builds) {
      throw const DraftError('请核对完整包标识及构建号，并等待查询结束');
    }
    if (submitted && tasks.steps(id)['intent'] != 'review') {
      throw const DraftError('此步骤未发起提审');
    }
    j.stopped = true;
    _move(
      j,
      submitted ? TaskPhase.submitted : TaskPhase.cancelled,
      '人工核对 $identifier ($version) · ${submitted ? "确认已送审" : "确认未送审，结束本地操作"}',
    );
  }

  Future<void> _deliver(ReleaseTask j) async {
    StoreClient? client;
    final combined = j.market == Market.xiaomi;
    final reuse = j.input['reuseBuild'] as String?;
    final review =
        reuse != null ||
        combined ||
        j.next == null && j.action != PublishAction.upload;
    try {
      checkSchedule(j.action, j.extras, now);
      final api = client = await _session(j);
      final info = await api.inspect(
        j.identifier,
        remote: j.remote,
        honorLanguage: j.extras['languageId'],
      );
      if (_closed) return;
      final initial = tasks.job(j.id);
      if (initial.revision != j.revision || initial.held || initial.stopped) {
        return;
      }
      if (reuse != null) {
        require(
          j.market == Market.apple &&
              j.action != PublishAction.upload &&
              j.input['resumeDraft'] != null &&
              info.data['draftBuild'] == reuse &&
              info.data['draftNumber'] == j.files.single.build &&
              info.data['draftUsable'] == true,
          'Apple 原构建已变化或失效，需重新核对',
        );
      }
      final bound = api.checkpoints['bound'];
      if (j.market == Market.huawei && bound != null) {
        require(
          review &&
              info.huaweiMetadata.matchesStamp(bound) &&
              {'0', '7'}.contains(value(info.data['state'])),
          '华为版本或资料变化，请到后台核实',
        );
        final pending = value(info.data['pending']);
        if (pending.isEmpty || pending == info.build) {
          final since = int.tryParse(api.checkpoints['pollStart'] ?? '') ?? now;
          if (api.checkpoints['pollStart'] == null) {
            api.remember('pollStart', '$now');
          }
          require(
            now - since < const Duration(minutes: 15).inMilliseconds,
            '华为已绑定文件，解析超时，请在后台核实后重查',
          );
          initial.due = now + 30000;
          _move(initial, TaskPhase.processing, '华为已关联文件，等待解析版本');
          return;
        }
        require(pending == j.files.single.build, '华为待发布版本与确认记录不一致');
      } else {
        info.requireReady(
          j.market,
          j.action,
          j.origin == null ? null : tasks.job(j.origin!),
          j.account,
          j.input['revision'] as int,
          j.extras,
        );
        require(info.matchesStamp(j.input['stamp']), '商店版本或资料变化，请重新预检');
      }
      if (!combined && j.files.length == 2 && j.next == null) {
        require(
          j.files.map((f) => f.receipt).toSet().length == 2,
          '双包回执重复，请逐一核对架构和文件',
        );
      }
      final binding = j.market == Market.huawei && review && bound == null;
      if (j.next == null && !review) {
        _move(initial, TaskPhase.staged, '已有文件记录，继续提审需另行确认');
        return;
      }
      require(j.market.liveProblem(j.action, j.notes) == null, '上线方式或说明需要重新确认');
      final extra = j.extras;
      if (review) {
        checkExtra(j.market, extra, store: info.defaults);
        if (j.market.fieldsForUpdate.containsKey(localizedNotes)) {
          info.notesByLocale(j.notes, extra, j.market.noteLimit);
        }
      }
      int last = 0;
      int? sendingRevision;
      void progress(TransferFile f, int bytes) {
        final revision = sendingRevision;
        require(!_closed, '队列已关闭');
        if (revision == null || now - last < 250 && !api.closed) {
          return;
        }
        last = now;
        final attempt = j.attempt + 1;
        final saved = _store.transaction(() {
          api.guard();
          require(_identityIssue(j) == null, '账号或绑定已变化，请重新核对');
          return tasks.saveProgress(
            j,
            f,
            bytes,
            attempt: attempt,
            revision: revision,
          );
        });
        if (!saved) return;
        sendingRevision = revision + 1;
        _progress.add((id: j.id, attempt: attempt, hash: f.hash, bytes: bytes));
      }

      final bodies = [
        for (final file in j.files)
          PackageBody(file, _store.copy(file.hash), progress),
      ];
      // A metadata write cannot serve as evidence of review submission.
      final preparesReview =
          review &&
          !binding &&
          {Market.honor, Market.huawei, Market.apple}.contains(j.market);
      api.beforeWrite = () {
        checkSchedule(j.action, extra, now);
        require(!_closed);
        if (j.repeatsBuild) {
          final prior = tasks.job(j.origin!);
          require(
            prior.review?.stage == ReviewStage.rejected &&
                prior.review?.revision == j.input['repeatRevision'] &&
                !tasks.reviewing(j.market.name, j.identifier, j.remote),
            '原审核记录已变化，请重新核实',
          );
        }
        final current = tasks.job(j.id);
        require(
          !current.held && !current.stopped && _identityIssue(current) == null,
          '已暂停或授权已变化',
        );
        if (api.writes == 0) {
          require(
            current.phase == TaskPhase.checking &&
                current.revision == j.revision,
          );
          if (current.automatic) current.retries++;
          current.automatic = false;
          current.attempt++;
          current.due = 0;
          tasks.checkpoint(
            j.id,
            'intent',
            binding
                ? 'bind'
                : preparesReview
                ? 'prepare'
                : review
                ? 'review'
                : j.step,
          );
          _move(
            current,
            TaskPhase.sending,
            review ? '真实更新及提审已启动' : '正在发送文件，请等待商店回执',
          );
          sendingRevision = current.revision + 1;
        } else {
          require(current.phase == TaskPhase.sending);
          if (preparesReview && api.submitting) {
            tasks.checkpoint(j.id, 'intent', 'review');
          }
        }
      };
      if (binding) {
        await api.bindHuawei(j);
        if (_closed) return;
        api.remember('bound', info.huaweiMetadata.stamp);
        api.remember('pollStart', '$now');
        final latest = tasks.job(j.id);
        latest.due = now + 120000;
        _move(
          latest,
          latest.stopped ? TaskPhase.cancelled : TaskPhase.processing,
          latest.stopped ? '已修改华为草稿，停止后续操作' : '华为已关联文件，等待两分钟后核对解析结果',
        );
        return;
      }
      if (review) {
        final String? receipt;
        if (j.market == Market.apple) {
          if (reuse != null) api.remember('build', reuse);
          final build =
              reuse ??
              await api.appleBuild(
                j.files.single.receipt!,
                j.remote,
                j.files.single,
              );
          require(
            build != null && build == api.checkpoints['build'],
            'Apple 构建未就绪或已变化',
          );
          receipt = await api.submitApple(j, info, build!);
        } else {
          receipt = await api.submitAndroid(j, info, bodies, extra);
        }
        if (_closed) return;
        final latest = tasks.job(j.id);
        latest.receipt = receipt;
        if (combined) {
          for (final f in latest.files) {
            f.offset = f.size;
          }
        }
        if (j.market == Market.oppo) {
          api.remember('pollStart', '$now');
          latest.due = now + 10000;
          _move(
            latest,
            latest.stopped ? TaskPhase.unknown : TaskPhase.processing,
            'OPPO 已创建任务，等待处理结果',
          );
        } else {
          _move(latest, TaskPhase.submitted, '商店已受理提审，尚未确认审核或上架结果');
        }
      } else {
        final body = bodies.firstWhere((b) => b.file.receipt == null);
        final receipt = j.market == Market.apple
            ? await api.uploadApple(j.remote, body)
            : await api.uploadAndroid(j, body);
        if (_closed) return;
        require(
          receipt.length <= 1024 &&
              !receipt.contains('?') &&
              !receipt.contains(RegExp(r'[\r\n]')),
        );
        final latest = tasks.job(j.id);
        require(
          !latest.files.any((f) => f.receipt == receipt),
          '不同架构返回相同的上传回执，请在商店核实',
        );
        _verified.add((j.id, body.file.hash));
        latest.next!
          ..receipt = receipt
          ..offset = body.file.size;
        latest.retries = 0;
        if (latest.stopped) {
          _move(latest, TaskPhase.cancelled, '已收到文件，停止后续操作');
        } else if (j.market == Market.apple) {
          api.remember('deliveredAt', '$now');
          latest.due = now + 15000;
          _move(latest, TaskPhase.processing, 'Apple 文件已送达，等待构建处理');
        } else if (latest.next != null ||
            latest.action != PublishAction.upload) {
          _move(latest, TaskPhase.queued, '商店已收到文件，等待下一步');
        } else {
          _move(latest, TaskPhase.staged, '文件已暂存，未提审。临时回执有效期以商店为准');
        }
      }
    } catch (e) {
      if (_closed) return;
      final latest = tasks.job(j.id);
      if (latest.phase.terminal) return;
      final failure = e is StoreFailure ? e : const StoreFailure('无法验证请求或商店响应');
      final writes = client?.writes ?? 0;
      if (e is StoreTaskFailed && writes == 0) {
        _taskFailed(latest, e.message);
      } else if (writes > 1 || writes == 1 && !failure.refused) {
        _uncertain(latest, failure.message);
      } else if (latest.stopped) {
        _move(latest, TaskPhase.cancelled, '请求未受理，操作已取消');
      } else if (latest.phase == TaskPhase.checking ||
          latest.phase == TaskPhase.sending) {
        if (failure.retryAfter case final int seconds) {
          final policy = tasks.settings;
          if (writes == 0 && latest.automatic) latest.retries++;
          latest.automatic = latest.retries < policy.retries;
          final delay =
              policy.seconds *
              (policy.increasing ? pow(3, latest.retries).toInt() : 1);
          latest.due = now + 1000 * max(seconds, delay);
          _move(
            latest,
            latest.automatic ? TaskPhase.waiting : TaskPhase.failed,
            '商店限流，尚未受理',
          );
        } else {
          _move(latest, TaskPhase.blocked, failure.message);
        }
      }
    }
  }
}
