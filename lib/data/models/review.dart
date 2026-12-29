enum ReviewStage {
  submitted('提审已受理'),
  reviewing('审核中'),
  withdrawn('已撤回'),
  offline('已下架'),
  compliance('等待出口合规处理'),
  scheduled('等待预约上架'),
  ready('待手动上架'),
  releasing('放行待核实'),
  processing('等待上架'),
  listed('已上架'),
  rejected('已驳回'),
  unknown('待核实'),
  conflict('结果冲突');

  const ReviewStage(this.label);
  final String label;
  String labelFor(Evidence source) =>
      this == listed ? '${source.label}在架' : label;
  bool get finished =>
      this == listed ||
      this == rejected ||
      this == withdrawn ||
      this == offline;
  bool get attention =>
      this == compliance ||
      this == offline ||
      this == ready ||
      this == rejected ||
      this == unknown ||
      this == conflict ||
      this == releasing;
}

enum Evidence {
  local('受理记录'),
  store('接口确认'),
  manual('人工核实');

  const Evidence(this.label);
  final String label;
}

class Review {
  const Review({
    required this.stage,
    required this.source,
    required this.revision,
    required this.checked,
    required this.due,
    required this.limited,
    required this.failures,
    required this.detail,
    required this.error,
    required this.intent,
    required this.receipt,
  });
  final ReviewStage stage;
  final Evidence source;
  final int revision, checked, due, limited, failures;
  final String detail, error;
  final int? intent;
  final String? receipt;
  String get label => stage.labelFor(source);
  bool get canRelease =>
      stage == ReviewStage.ready &&
      intent == null &&
      error.isEmpty &&
      source == Evidence.store;
}

class Observation {
  const Observation(this.stage, [this.detail = '']);
  final ReviewStage stage;
  final String detail;
}

bool safeReviewText(String text) =>
    text.isNotEmpty &&
    text.length <= 300 &&
    !RegExp(
      r'https?://|token|bearer|secret|password|签名地址|密码|密钥|[\x00-\x1f]|[A-Za-z0-9+/=_-]{36,}',
      caseSensitive: false,
    ).hasMatch(text);
