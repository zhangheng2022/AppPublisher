import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('应用宝识别图形、旗帜、组合键帽和肤色，放行普通数字', () {
    for (final text in ['😀', '🇨🇳', '1️⃣', '🏽']) {
      expect(containsEmoji(text), isTrue);
    }
    expect(containsEmoji('修复 1.2.3 版本问题 #42'), isFalse);
  });

  test('发布能力独立于网络，上传与提审按渠道分别判断', () {
    for (final market in Market.values) {
      expect(market.liveProblem(PublishAction.upload, ''), isNull);
      expect(market.liveProblem(PublishAction.review, '版本更新说明'), isNotNull);
      expect(
        market.liveProblem(PublishAction.manual, '版本更新说明') == null,
        market == Market.apple,
      );
      expect(
        market.liveProblem(PublishAction.automatic, '更新') == null,
        market != Market.oppo && market != Market.vivo,
      );
    }
    expect(
      Market.tencent.liveProblem(PublishAction.automatic, '更新😀'),
      isNotNull,
    );
    expect(
      Market.vivo.fieldsForUpdate.keys,
      containsAll(['compatibleDevice', 'simpleDesc', 'detailDesc']),
    );
    expect(
      Market.xiaomi.fieldsForUpdate.keys,
      containsAll(['privacyUrl', 'icon', ...screenshots.keys]),
    );
    expect(
      Market.oppo.fieldsForUpdate.keys,
      containsAll([
        'electronic_cert_url',
        'copyright_url',
        'business_email',
        'test_desc',
        'adaptive_type',
      ]),
    );
  });
}
