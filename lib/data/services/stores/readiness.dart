part of 'store_client.dart';

extension ListingCheck on Listing {
  void requireReady(
    Market market,
    PublishAction action,
    ReleaseTask? origin,
    int account,
    int revision,
    Fields extra,
  ) {
    if (origin != null) {
      require(
        origin.market == market &&
            origin.identifier == app.identifier &&
            origin.remote == app.remoteId &&
            origin.account == account &&
            origin.input['revision'] == revision &&
            origin.review?.stage == ReviewStage.rejected,
        '驳回记录或账号已变化，请重新预检',
      );
    }
    if (block.isNotEmpty) {
      final rejectedBuild = switch (market) {
        Market.huawei when {'1', '8', '13'}.contains(value(data['state'])) =>
          value(data['pending']),
        Market.honor
            when origin?.receipt != null &&
                value(data['release']) == origin?.receipt =>
          value(data['rejected']),
        Market.oppo
            when value(data['status']) == '444' && data['busy'] != true =>
          build,
        Market.vivo when value(data['status']) == '4' => build,
        Market.tencent when value(data['audit']) == '2' => value(
          data['pending'],
        ),
        _ => '',
      };
      require(
        origin != null &&
            origin.review?.source == Evidence.store &&
            rejectedBuild.isNotEmpty &&
            origin.files.every((f) => f.build == rejectedBuild),
        block,
      );
    }
    if (market == Market.oppo && action != PublishAction.upload) {
      require(data['type'] != '8', 'OPPO 合作游戏需要游戏资质、版号和封面等专属资料，请在商店后台提交');
    }
    if (market == Market.honor && action != PublishAction.upload) {
      final lang = object(data['locale']);
      require(
        [
          'languageId',
          'appName',
          'intro',
        ].every((key) => value(extra[key] ?? lang[key]).isNotEmpty),
        '请先在荣耀后台补齐应用名称、语言、应用简介',
      );
    }
  }
}
