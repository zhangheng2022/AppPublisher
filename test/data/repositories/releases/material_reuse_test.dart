import 'dart:convert';

import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:app_publisher/data/services/packages/package_reader.dart';
import 'package:app_publisher/data/services/stores/store_client.dart';
import 'package:app_publisher/ui/features/publish/publish_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../../fixtures/live_fixture.dart';
import '../../fixtures/package_fixtures.dart';

void main() {
  late LiveFixture f;
  setUp(() => f = LiveFixture()..open());
  tearDown(() async {
    await f.dispose();
    expect(f.unexpected, isEmpty);
  });

  Future<int> confirm() async {
    final report = await f.repo.check(1);
    expect(report.results.single.errors, isEmpty);
    return f.repo.confirm(report, acceptSignature: true, acceptVersion: true);
  }

  Future<void> send(int job) async {
    final q = f.local.queue;
    for (var i = 0; i < 6 && !q.tasks.job(job).phase.terminal; i++) {
      q.tasks.db.execute('UPDATE release_jobs SET due=0');
      await q.tick();
    }
    expect(
      q.tasks.job(job).phase,
      TaskPhase.submitted,
      reason: q.tasks.job(job).message,
    );
  }

  for (final market in Market.values) {
    test('${market.label} 重启后按字段优先使用商店资料，缺失复用历史，手动值优先', () async {
      final file = market == Market.apple
          ? await f.add('app.ipa', ipa())
          : await f.add('app.apk', apk());
      final old = market == Market.apple
          ? await f.add('old.ipa', ipa(version: '2.4'))
          : await f.add('old.apk', apk(code: 24));
      final row = await f.bindOnline(
        market,
        file,
        action: PublishAction.scheduled,
      );
      final (endpoint, key) = switch (market) {
        Market.apple => ('appStoreVersionLocalizations', 'description'),
        Market.huawei => ('app-info', 'appDesc'),
        Market.honor => ('get-app-detail', 'intro'),
        Market.xiaomi => ('query', 'brief'),
        Market.tencent => ('query_app_detail', 'introduce'),
        Market.oppo => ('info', 'summary'),
        Market.vivo => ('rest', 'simpleDesc'),
      };
      final saved = market == Market.tencent ? 'local' * 12 : 'local';
      final manual = market == Market.tencent ? 'manual' * 10 : 'manual';
      final first = f.repo.read(1);
      first.rows.single.first = old.hash;
      first.rows.single.extras.addAll({
        key: saved,
        releaseTimeKey: '2099-01-01 10:30',
        scheduleVerifiedKey: '2099-01-01 10:30',
      });
      f.repo.save(first);
      f.local.queue.pause(await confirm(), true);
      await f.local.close();
      f.open();
      f.store.tasks.db.execute(
        "UPDATE release_jobs SET phase='submitted' WHERE id=1",
      );
      row.first = file.hash;
      row.action = PublishAction.automatic;
      row.extras.clear();
      final next = f.repo.read(1)..notes = '本次更新说明';
      next.rows.add(row);
      f.repo.save(next);
      String? remote;
      f.intercept = (r) async {
        if (!r.url.path.endsWith('/$endpoint') ||
            market == Market.vivo && !body(r).contains('app.query.details')) {
          return null;
        }
        final data = jsonDecode(jsonEncode(f.respond(r))) as Json;
        final record = switch (market) {
          Market.apple => object(rows(data['data']).single['attributes']),
          Market.huawei => rows(data['languages']).single,
          Market.honor => rows(object(data['data'])['languageInfo']).single,
          Market.xiaomi => object(data['packageInfo']),
          Market.tencent => data,
          Market.oppo || Market.vivo => object(data['data']),
        };
        record[key] = remote;
        if (market == Market.xiaomi) {
          record['privacyUrl'] = 'https://example.org/remote';
        }
        return reply(data);
      };
      final report = await f.repo.check(1);
      expect(report.results.single.errors, isEmpty);
      final local = report.included.single;
      expect(local.extras[key], saved);
      expect(local.notes, '本次更新说明');
      expect(local.extras.keys, isNot(contains(releaseTimeKey)));
      expect(local.extras.keys, isNot(contains(scheduleVerifiedKey)));
      remote = 'store';
      final checked = await f.repo.check(1);
      expect(checked.included.single.extras[key], remote);
      expect(row.extras, isEmpty);
      remote = 'changed';
      await expectLater(
        f.repo.confirm(checked, acceptSignature: true, acceptVersion: true),
        throwsA(isA<DraftError>()),
      );
      row.extras[key] = manual;
      f.repo.save(next);
      expect((await f.repo.check(1)).included.single.extras[key], manual);
      row.extras.clear();
      remote = null;
      f.repo.save(next);
      await confirm();
      await send(2);
      final request = switch (market) {
        Market.apple => 'locale',
        Market.huawei => 'app-language-info',
        Market.honor => 'update-language-info',
        Market.xiaomi => 'push',
        Market.tencent => 'update_app',
        Market.oppo => 'upd',
        Market.vivo => 'rest',
      };
      expect(body(f.calls(request).last), contains('local'));
      if (market == Market.xiaomi) {
        expect(body(f.calls(request).single), isNot(contains('privacyUrl')));
      }
    });
  }

  test('小米优先高密度位图，预览后单独确认，之后沿用已确认图标', () async {
    const paths = ['res/a.png', 'res/b.png', 'res/c.xml'];
    final file = await f.add('app.apk', {
      ...apk(icons: paths),
      paths[0]: [0],
      paths[1]: base64Decode(samplePng(192, 192)),
      paths[2]: [1],
    });
    final row = await f.bindOnline(Market.xiaomi, file);
    final vm = PublishViewModel(f.repo, 1, () {});
    addTearDown(vm.dispose);
    vm.edit(() => vm.draft.rows.single.extras.remove('icon'));
    await vm.check();
    final check = vm.report!.included.single;
    expect(check.apkIcon, isTrue);
    final icon = check.extras['icon']!;
    final image = img.decodePng(base64Decode(icon))!;
    expect([image.width, image.height], [512, 512]);
    vm.acknowledge(signatureRisk: true);
    expect(vm.canConfirm, isFalse);
    await expectLater(
      f.repo.confirm(vm.report!, acceptSignature: true, acceptVersion: true),
      throwsA(isA<DraftError>()),
    );
    vm.acknowledge(iconRisk: true);
    expect(vm.canConfirm, isTrue);
    await vm.confirm();
    await send(1);
    f.store.tasks.db.execute("UPDATE reviews SET stage='listed' WHERE job=1");
    row.extras.clear();
    f.repo.save(f.repo.read(1)..rows.add(row));
    expect((await f.repo.check(1)).included, isEmpty);
    final next = await f.add('next.apk', apk(code: 26));
    f.repo.save(f.repo.read(1)..rows.single.first = next.hash);
    final reused = (await f.repo.check(1)).included.single;
    expect(reused.apkIcon, isFalse);
    expect(reused.extras['icon'], icon);
    expect(reused.extras, isNot(contains('privacyUrl')));
    expect(body(f.calls('push').single), contains('"privacyUrl":"$art"'));
  });

  test('小米首次更新留空省略网址，显式输入仍需 HTTPS', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    final draft = f.repo.read(1);
    final fields = draft.rows.single.extras;
    fields['privacyUrl'] = 'http://example.org/policy';
    f.repo.save(draft);
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('HTTPS'),
    );
    fields.remove('privacyUrl');
    f.repo.save(draft);
    await confirm();
    await send(1);
    final request = body(f.calls('push').single);
    expect(request, contains('"synchroType":1'));
    expect(request, isNot(contains('privacyUrl')));
  });

  test('小米明确拒绝缺少隐私网址时提示修复，不回显原文或重发', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    final draft = f.repo.read(1);
    draft.rows.single.extras.remove('privacyUrl');
    f.repo.save(draft);
    await confirm();
    f.intercept = (r) async => r.url.path.endsWith('/push')
        ? reply({'result': -20029, 'message': 'privacyUrl 不能为空 $key'})
        : null;
    await f.local.queue.tick();
    await f.local.queue.tick();
    final job = f.store.tasks.job(1);
    expect(job.phase, TaskPhase.blocked);
    expect(job.message, allOf(contains('隐私政策'), isNot(contains(key))));
    expect(f.calls('push'), hasLength(1));
  });

  test('WebP 图标按同一规则转为 PNG', () async {
    final file = await f.add('app.apk', {
      ...apk(icons: ['res/a.webp']),
      'res/a.webp': img.encodeWebP(img.Image(width: 72, height: 72)),
    });
    final icon = await xiaomiIcon(file.info.icon);
    expect(img.decodePng(base64Decode(icon!))!.width, 512);
  });

  test('小米沿用的旧简介不重新提交，主动修改仍校验', () async {
    await f.bindOnline(Market.xiaomi, await f.add('app.apk', apk()));
    f.intercept = (r) async {
      if (!r.url.path.endsWith('/query')) return null;
      final data = jsonDecode(jsonEncode(f.respond(r))) as Json;
      object(data['packageInfo'])['brief'] = '旧版简介。';
      return reply(data);
    };
    final draft = f.repo.read(1);
    draft.rows.single.extras['brief'] = '新简介。';
    f.repo.save(draft);
    expect((await f.repo.check(1)).included, isEmpty);
    draft.rows.single.extras.remove('brief');
    f.repo.save(draft);
    await confirm();
    await send(1);
    expect(body(f.calls('push').single), isNot(contains('"brief"')));
  });

  test('损坏、非方形和纯 XML 图标保留手动选择', () async {
    expect(await xiaomiIcon(base64Decode(samplePng(90, 100))), isNull);
    expect(await xiaomiIcon(base64Decode('AAAA')), isNull);
    final file = await f.add('app.apk', {
      ...apk(icons: ['res/a.xml']),
      'res/a.xml': [1],
    });
    await f.bindOnline(Market.xiaomi, file);
    final draft = f.repo.read(1);
    draft.rows.single.extras.remove('icon');
    f.repo.save(draft);
    expect(
      (await f.repo.check(1)).results.single.errors.join(),
      contains('512×512'),
    );
  });

  test('本地记录不能跳过线上核验或跨绑定复用', () async {
    final row = await f.bindOnline(
      Market.xiaomi,
      await f.add('app.apk', apk()),
    );
    final batch = await confirm();
    row.extras.clear();
    f.repo.save(f.repo.read(1)..rows.add(row));
    f.intercept = (r) async => reply({'result': -1});
    expect((await f.repo.check(1)).included, isEmpty);
    f.intercept = null;
    final tasks = f.store.tasks;
    expect(tasks.lastMaterials(1, row, ''), contains('icon'));
    expect(tasks.lastMaterials(1, row, ''), isNot(contains('privacyUrl')));
    for (final change in ['link', 'account', 'revision', 'remote']) {
      final different = DraftTarget(
        linkId: row.linkId + (change == 'link' ? 1 : 0),
        market: row.market,
        identifier: row.identifier,
        accountId: row.accountId + (change == 'account' ? 1 : 0),
        accountRevision: row.accountRevision + (change == 'revision' ? 1 : 0),
        remoteId: change == 'remote' ? 'other' : row.remoteId,
      );
      expect(tasks.lastMaterials(1, different, ''), isEmpty);
    }
    expect(tasks.lastMaterials(2, row, ''), isEmpty);
    expect(tasks.lastMaterials(1, row, 'en'), isEmpty);
    f.local.queue.cancel(batch);
    expect(tasks.lastMaterials(1, row, ''), isEmpty);
  });
}
