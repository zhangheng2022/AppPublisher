import 'accounts.dart';
import 'review.dart';
import 'publishing.dart';

enum TaskPhase {
  queued('排队中'),
  checking('核对副本'),
  uploading('上传中'),
  processing('构建处理中'),
  sending('等待回执'),
  unknown('待核实'),
  waiting('等待重试'),
  failed('等待手动重试'),
  taskFailed('商店任务失败'),
  blocked('待修复'),
  verifyReceipt('待核实暂存文件'),
  expired('待确认重传'),
  staged('文件已暂存，未提审'),
  submitted('提审已受理'),
  cancelled('已取消');

  const TaskPhase(this.label);
  final String label;
  bool get terminal => this == submitted || this == cancelled;
  bool get uncertain => this == sending || this == unknown;
  bool get running =>
      this == checking || this == uploading || this == processing;
  bool get needsAttention =>
      this == unknown ||
      this == failed ||
      this == taskFailed ||
      this == blocked ||
      this == verifyReceipt ||
      this == expired ||
      this == staged;
}

typedef QueueSettings = ({
  int parallel,
  int retries,
  int seconds,
  bool increasing,
});
const defaultSettings = (parallel: 3, retries: 3, seconds: 5, increasing: true);

class TransferFile {
  TransferFile(
    this.hash,
    this.name,
    this.role,
    this.version,
    this.build,
    this.size, {
    this.offset = 0,
    this.receipt,
    this.expires,
  });
  final String hash, name, role, version, build;
  final int size;
  int offset;
  String? receipt;
  int? expires;
  bool expired(int now) => expires != null && expires! <= now;
}

// One detached working copy per command. Only TaskStore commits transitions.
class ReleaseTask {
  ReleaseTask({
    required this.id,
    required this.batch,
    required this.app,
    required this.input,
    this.review,
    required this.files,
    required this.phase,
    required this.batchPaused,
    required this.paused,
    required this.stopped,
    required this.action,
    required this.notes,
    required this.message,
    required this.retries,
    required this.due,
    required this.attempt,
    required this.automatic,
    required this.revision,
    required this.receipt,
  });
  final Review? review;
  final int id, batch, app, revision;
  final Map<String, dynamic> input;
  final List<TransferFile> files;
  TaskPhase phase;
  final bool batchPaused;
  bool paused, stopped, automatic;
  PublishAction action;
  String notes, message;
  String? receipt;
  int retries, due, attempt;
  Market get market => Market.values.byName(input['market'] as String);
  late final extras = Map<String, String>.from(
    input['extras'] as Map<String, dynamic>,
  );
  int get account => input['account'] as int;
  String get alias => input['alias'] as String? ?? '未知账号';
  String get title => input['title'] as String? ?? identifier;
  int? get origin => input['origin'] as int?;
  bool get repeatsBuild => input['repeatRevision'] != null;
  String get identifier => input['identifier'] as String;
  String get remote => input['remoteId'] as String;
  String get version => files.first.version;
  bool get held => paused || batchPaused;
  TransferFile? get next => files.where((f) => f.receipt == null).firstOrNull;
  String get step => next?.role ?? 'review';
  String get builds => files.map((f) => f.build).join(' / ');
  bool containsBuild(String version, String build) => files.any(
    (f) => f.build == build && (market != Market.apple || f.version == version),
  );

  String get status => TaskSummary(
    market,
    phase,
    paused,
    batchPaused,
    review?.stage,
    review?.source,
    review?.error.isNotEmpty ?? false,
    review?.resolution,
  ).status;
}

class ReleaseBatch {
  ReleaseBatch(
    this.id,
    this.app,
    this.name,
    this.created,
    this.paused,
    this.jobs,
  );
  final int id, app, created;
  final String name;
  final bool paused;
  final List<ReleaseTask> jobs;
  String get summary => batchStatus(jobs.map((j) => j.status));
}

class TaskSummary {
  const TaskSummary(
    this.market,
    this.phase,
    this.paused,
    this.batchPaused,
    this.stage,
    this.source,
    this.reviewError,
    this.resolution,
  );
  final Market market;
  final TaskPhase phase;
  final bool paused, batchPaused, reviewError;
  final ReviewStage? stage;
  final Evidence? source;
  final RejectionResolution? resolution;
  bool get attention =>
      resolution == null &&
      (stage?.attention == true ||
          reviewError ||
          phase.needsAttention ||
          (paused || batchPaused) && !phase.terminal);
  String get status {
    if (resolution case final resolved?) return resolved.label;
    if (stage case final r?) return r.labelFor(source!);
    if (phase == TaskPhase.processing && market == Market.huawei) {
      return '华为正在解析软件包';
    }
    if (phase == TaskPhase.processing && market == Market.oppo) {
      return '商店任务处理中';
    }
    if (phase.terminal || phase.uncertain) return phase.label;
    if (paused) return '已单独暂停';
    if (batchPaused) return '批次暂停中';
    if (phase == TaskPhase.staged && market == Market.apple) {
      return '构建处理完成，未提审';
    }
    return phase.label;
  }
}

String batchStatus(Iterable<String> labels) {
  final counts = <String, int>{};
  for (final label in labels) {
    counts.update(label, (n) => n + 1, ifAbsent: () => 1);
  }
  return counts.entries.map((e) => '${e.key} ${e.value}').join(' · ');
}

enum BatchGroup {
  attention('待办'),
  running('执行中'),
  finished('已结束');

  const BatchGroup(this.label);
  final String label;
}

class BatchSummary {
  BatchSummary(this.id, this.app, this.name, this.created);
  final int id, app, created;
  final String name;
  final jobs = <TaskSummary>[];
  String get channels => jobs.map((j) => j.market.label).toSet().join('、');
  bool get canDelete =>
      jobs.isNotEmpty &&
      jobs.every(
        (j) =>
            j.phase.terminal &&
            (j.stage?.finished ?? j.phase == TaskPhase.cancelled),
      );
  bool get attention => jobs.any((j) => j.attention);
  BatchGroup get group => attention
      ? BatchGroup.attention
      : jobs.any((j) => !j.phase.terminal || j.stage?.finished == false)
      ? BatchGroup.running
      : BatchGroup.finished;
  String get summary => batchStatus(jobs.map((j) => j.status));
}
