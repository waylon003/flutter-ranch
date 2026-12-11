import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';

void main() {
  const scope = RanchScope(userId: 'account', ranchId: 'ranch');

  test(
    'cloud and device credentials stay isolated and redirects fail closed',
    () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://elsewhere.invalid'},
          isRedirect: true,
        );
      });
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: CloudCredential('cloud-token'),
        transport: transport,
      );
      final device = DeviceLocalHttpClient(
        Uri.parse('http://192.168.1.5:8080'),
        credentials: DeviceCredential(
          'device-token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: transport,
      );
      await expectLater(
        cloud.request(
          'GET',
          '/ranches/ranch/wool-records?limit=20',
          scope: scope,
          headers: {
            'x-device-session': 'device-token',
            'cookie': 'session=bad',
          },
        ),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.redirect,
          ),
        ),
      );
      await expectLater(
        device.request(
          'GET',
          '/api/sync/unsynced?cursor=next',
          headers: {
            'authorization': 'Bearer cloud-token',
            'cookie': 'session=bad',
          },
        ),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.redirect,
          ),
        ),
      );
      expect(requests, hasLength(2));
      expect(requests.first.url.path, '/api/v1/ranches/ranch/wool-records');
      expect(requests.first.url.queryParameters['limit'], '20');
      expect(requests.first.headers['authorization'], 'Bearer cloud-token');
      expect(requests.first.headers['x-device-session'], isNull);
      expect(requests.first.headers['cookie'], isNull);
      expect(requests.last.headers['x-device-session'], 'device-token');
      expect(requests.last.headers['authorization'], isNull);
      expect(requests.last.headers['cookie'], isNull);
      expect(requests.last.url.queryParameters['cursor'], 'next');
      expect(requests.every((request) => !request.followRedirects), isTrue);
    },
  );

  test(
    'rejects public, loopback, userinfo, wrong-port and cross-ranch destinations',
    () async {
      final transport = MockClient(
        (_) async => throw StateError('unexpected request'),
      );
      for (final origin in [
        'http://localhost:8080',
        'http://8.8.8.8:8080',
        'http://127.0.0.1:8080',
        'http://user@10.42.0.1:8080',
        'http://10.42.0.1:8081',
      ]) {
        expect(
          () => DeviceLocalHttpClient(Uri.parse(origin), transport: transport),
          throwsArgumentError,
        );
      }
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: CloudCredential('cloud-token'),
        transport: transport,
      );
      for (final path in [
        '//other.invalid/ranches/ranch',
        '/ranches/other',
        '/ranches/ranch/%2e%2e',
      ]) {
        await expectLater(
          cloud.request('GET', path, scope: scope),
          throwsArgumentError,
        );
      }
    },
  );

  test('schedules independent lanes and blocks permission failures', () async {
    final scheduler = SyncScheduler();
    final now = DateTime.utc(2026);
    final retry = await scheduler.run(SyncLane.ack, scope, () async {
      expect(await scheduler.run(SyncLane.ack, scope, () async {}), isNull);
      expect(
        (await scheduler.run(SyncLane.cloud, scope, () async {}))?.state,
        SyncState.complete,
      );
      throw const RanchFailure(
        FailureKind.rateLimited,
        retryAfter: Duration(seconds: 20),
      );
    }, now: now);
    expect(retry?.state, SyncState.pending);
    expect(retry?.retryAt, now.add(const Duration(seconds: 20)));
    final blocked = await scheduler.run(SyncLane.cloud, scope, () async {
      throw const RanchFailure(FailureKind.forbidden);
    });
    expect(blocked?.state, SyncState.blocked);
    expect(blocked?.retryAt, isNull);
  });
}
