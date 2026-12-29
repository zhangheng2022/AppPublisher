import 'package:app_publisher/data/models/accounts.dart';
import 'package:app_publisher/data/models/publishing.dart';
import 'package:app_publisher/data/models/release_tasks.dart';
import 'package:http/http.dart' as http;

import 'package_fixtures.dart';
import 'live_fixture.dart';

class ReviewFixture extends LiveFixture {
  String state = 'PENDING_DEVELOPER_RELEASE',
      build = 'build',
      item = 'APPROVED';
  bool available = true;
  DateTime? scheduled;
  Future<void> submit(Market m, {bool manual = false}) async {
    final file = m == Market.apple
        ? await add('pine.ipa', ipa())
        : await add('pine.apk', apk());
    await bindOnline(
      m,
      file,
      action: manual ? PublishAction.manual : PublishAction.automatic,
    );
    await repo.confirm(
      await repo.check(1),
      acceptSignature: true,
      acceptVersion: true,
    );
    final q = local.queue;
    for (int i = 0; i < 5 && !q.tasks.job(1).phase.terminal; i++) {
      q.tasks.db.execute('UPDATE release_jobs SET due=0');
      await q.tick();
    }
    if (q.tasks.job(1).phase != TaskPhase.submitted) {
      throw StateError(q.tasks.job(1).message);
    }
    requests.clear();
    intercept = status;
  }

  Future<http.Response?> status(http.Request r) async {
    switch (r.url.pathSegments.last) {
      case 'appStoreVersions':
        if (r.url.queryParameters['include'] == 'build') {
          return reply({
            'data': [
              {
                'id': 'version',
                'attributes': {
                  'appVersionState': state,
                  'versionString': '2.5',
                  'platform': 'IOS',
                  'releaseType': scheduled == null ? 'MANUAL' : 'SCHEDULED',
                  if (scheduled != null)
                    'earliestReleaseDate': scheduled!.toIso8601String(),
                  'downloadable': true,
                },
                'relationships': {
                  'build': {
                    'data': {'id': build},
                  },
                },
              },
            ],
          });
        }
      case 'items':
        return reply({
          'data': [
            {
              'id': 'line',
              'attributes': {'state': item},
              'relationships': {
                'appStoreVersion': {
                  'data': {'id': 'version'},
                },
              },
            },
          ],
        });
      case 'appAvailabilityV2':
        return reply({
          'data': {'type': 'appAvailabilities', 'id': 'availability'},
        });
      case 'territoryAvailabilities':
        return reply({
          'data': [
            {
              'type': 'territoryAvailabilities',
              'attributes': {
                'available': available,
                'contentStatuses': ['AVAILABLE'],
              },
            },
          ],
        });
      case 'app-info':
        return reply({
          ...hw,
          'appInfo': {
            'versionCode': 25,
            'releaseState': 0,
            'onShelfVersionCode': 25,
          },
        });
      case 'get-app-detail':
        return reply({
          'code': 0,
          'data': {
            'basicInfo': {'appId': '123', 'packageName': pkg},
            'releaseInfo': {'versionCode': 25},
          },
        });
      case 'get-audit-result':
        return reply({
          'code': 0,
          'data': [
            {'releaseId': 'review', 'auditResult': 1},
          ],
        });
      case 'get-app-current-release':
        return reply({
          'code': 0,
          'data': {'versionCode': 25, 'releaseId': 'review', 'auditResult': 1},
        });
      case 'multi-info':
        return reply({
          'errno': 0,
          'data': {
            'pkg_name': pkg,
            'pkg_symbol': 1,
            'apk_info': {
              'a': {
                'version_code': '25',
                'cpu_code': '32',
                'audit_status': '111',
              },
            },
          },
        });
      case 'info':
        return reply({
          'errno': 0,
          'data': {'pkg_name': pkg, 'version_code': 25, 'audit_status': '111'},
        });
      case 'rest':
        return reply({
          'code': 0,
          'data': {
            'packageName': pkg,
            'versionCode': 25,
            'status': 3,
            'saleStatus': 1,
          },
        });
      case 'query_app_detail':
        return reply({'ret': 0, 'pkg_name': pkg, 'VersionCode': 25});
    }
    return null;
  }
}
