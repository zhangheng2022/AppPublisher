part of 'store_client.dart';

extension ListingCheck on Listing {
  void requireUpgrade(Market market, LocalPackage file, bool repeat) {
    final code = file.info.build;
    final local = int.tryParse(code) ?? 0;
    final online = int.tryParse(onlineBuild);
    if (market == Market.honor) {
      final current = value(data['currentBuild']);
      if (data['auditResult'] == '1') {
        require(local > int.parse(current), '版本码须大于荣耀已审核通过的构建 $current');
      }
      if (data['auditResult'] == '4') {
        final name = value(data['currentVersion']);
        require(
          (current.isEmpty || current == code) &&
              (name.isEmpty || name == file.info.version) &&
              (data['draftHash'] == null || data['draftHash'] == file.hash),
          '荣耀草稿与所选安装包不一致，请选择对应安装包或先在荣耀后台处理草稿',
        );
      }
    }
    if (repeat && code == build) {
      if (market == Market.xiaomi) {
        require(online != null, '小米未返回在架构建号，无法确认同号重提，请先到后台核实');
        require(local > online!, '版本码须大于小米在架构建 $online');
        return;
      }
      // requireReady has matched the blocked listing to this rejection.
      if ((market == Market.oppo || market == Market.vivo) &&
          block.isNotEmpty) {
        return;
      }
    }
    require(
      local > int.parse(build) && local > (online ?? 0),
      '版本码须大于商店现有构建 $build${onlineBuild.isNotEmpty && onlineBuild != build ? " 和在架构建 $onlineBuild" : ""}',
    );
  }

  void requireReady(
    Market market,
    PublishAction action,
    ReleaseTask? origin,
    int account,
    int revision,
    Fields extra,
  ) {
    require(!unsafeTestNote(extra['test_desc']), unsafeTestNoteMessage);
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
    if (market == Market.vivo && action != PublishAction.upload) {
      require(data['appType'] != '2', 'vivo 游戏不能使用普通应用更新接口，请在游戏后台提交');
    }
    if (market == Market.oppo && action != PublishAction.upload) {
      require(data['type'] != '8', 'OPPO 合作游戏需要游戏资质、版号和封面等专属资料，请在商店后台提交');
    }
    if (market == Market.xiaomi) {
      final type = extra['suitableType'];
      require(xiaomiDevices.containsKey(type), '请先核实小米后台的设备范围，选择手机、平板或手机和平板');
      require(
        data['suitableType'] == null || type == data['suitableType'],
        '小米设备范围已变化，请刷新商店资料后重新确认',
      );
    }
    if (market == Market.honor) {
      require(
        data['language'] != null && extra['languageId'] == data['language'],
        '请刷新荣耀资料并选择本次更新的语言',
      );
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
