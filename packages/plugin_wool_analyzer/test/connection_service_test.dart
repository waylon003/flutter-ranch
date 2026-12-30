import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';

class MemoryCredentials implements RanchKeyValueStorage {
  final values = <String, String>{};

  @override
  Future<void> delete({required String key}) async => values.remove(key);

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }
}

void main() {
  test(
    'QR token exchanges only with the target board and stores the session securely',
    () async {
      final credentials = MemoryCredentials();
      final httpClient = MockClient((request) async {
        expect(
          request.url,
          Uri.parse('http://192.168.1.40:8080/api/sync/session'),
        );
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.headers.containsKey('x-device-session'), isFalse);
        expect(request.headers.containsKey('cookie'), isFalse);
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload.keys.toSet(), {
          'device_sn',
          'token',
          'client_id',
          'protocol_version',
        });
        expect(payload['token'], 'q' * 48);
        return http.Response(
          jsonEncode({
            'session_token': 's' * 48,
            'expires_at': DateTime.utc(2100).toIso8601String(),
            'device_sn': 'WA-007',
            'protocol_version': '1.0',
            'retention': {
              'delivered_retention_seconds': 3600,
              'cleanup_policy':
                  'delivered_oldest_first_under_capacity_pressure',
              'capacity_warning': false,
            },
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      });
      final target = parseWoolConnectionCode(
        'http://192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'q' * 48}',
      )!;
      final service = WoolAnalyzerConnectionService(
        tokenStore: RanchSecureTokenStore(storage: credentials),
        clientFactory: () => httpClient,
      );
      final session = await service.connect(
        target,
        const DeviceConnectContext(
          scope: RanchScope(userId: 'account', ranchId: 'ranch'),
          role: 'operator',
        ),
      );

      expect(session.identity.deviceSn, 'WA-007');
      expect(
        (await RanchSecureTokenStore(
          storage: credentials,
        ).readDeviceToken(accountId: 'account', deviceSn: 'WA-007'))?.token,
        's' * 48,
      );
      await session.close();
    },
  );

  test(
    'refuses a different board identity before storing a session token',
    () async {
      final credentials = MemoryCredentials();
      final service = WoolAnalyzerConnectionService(
        tokenStore: RanchSecureTokenStore(storage: credentials),
        clientFactory: () => MockClient(
          (request) async => http.Response(
            jsonEncode({
              'session_token': 's' * 48,
              'expires_at': DateTime.utc(2100).toIso8601String(),
              'device_sn': 'WA-OTHER',
              'protocol_version': '1.0',
              'retention': {},
            }),
            200,
            headers: const {'content-type': 'application/json'},
          ),
        ),
      );
      final target = parseWoolConnectionCode(
        'http://192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'q' * 48}',
      )!;

      await expectLater(
        service.connect(
          target,
          const DeviceConnectContext(
            scope: RanchScope(userId: 'account', ranchId: 'ranch'),
            role: 'operator',
          ),
        ),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'INVALID_DEVICE_SESSION',
          ),
        ),
      );
      expect(
        await RanchSecureTokenStore(
          storage: credentials,
        ).readDeviceToken(accountId: 'account', deviceSn: 'WA-007'),
        isNull,
      );
    },
  );

  test(
    'connection rejects a manually constructed public target before network access',
    () async {
      var requests = 0;
      final service = WoolAnalyzerConnectionService(
        tokenStore: RanchSecureTokenStore(storage: MemoryCredentials()),
        clientFactory: () => MockClient((request) async {
          requests++;
          return http.Response('unexpected', 500);
        }),
      );
      final target = DeviceConnectionTarget(
        productType: DeviceProductType.woolAnalyzer,
        expectedDeviceSn: 'WA-007',
        localBaseUri: Uri.parse('http://8.8.8.8:8080'),
        mode: DeviceConnectionMode.lan,
        shortLivedToken: 'q' * 48,
      );

      await expectLater(
        service.connect(
          target,
          const DeviceConnectContext(
            scope: RanchScope(userId: 'account', ranchId: 'ranch'),
            role: 'operator',
          ),
        ),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'INVALID_DEVICE_ORIGIN',
          ),
        ),
      );
      expect(requests, 0);
    },
  );

  test(
    'tolerates offline board clock skew when expires_at is in the past',
    () async {
      final credentials = MemoryCredentials();
      final service = WoolAnalyzerConnectionService(
        tokenStore: RanchSecureTokenStore(storage: credentials),
        clientFactory: () => MockClient(
          (request) async => http.Response(
            jsonEncode({
              'session_token': 's' * 48,
              'expires_at': '2020-01-01T00:00:00Z',
              'device_sn': 'WA-007',
              'protocol_version': '1.0',
              'firmware_version': '2.1.0',
            }),
            200,
            headers: const {'content-type': 'application/json'},
          ),
        ),
      );
      final target = parseWoolConnectionCode(
        'http://192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'q' * 48}',
      )!;
      final session = await service.connect(
        target,
        const DeviceConnectContext(
          scope: RanchScope(userId: 'account', ranchId: 'ranch'),
          role: 'operator',
        ),
      );
      final stored = await RanchSecureTokenStore(
        storage: credentials,
      ).readDeviceToken(accountId: 'account', deviceSn: 'WA-007');
      expect(stored?.token, 's' * 48);
      expect(stored!.expiresAt.isAfter(DateTime.now()), isTrue);
      await session.close();
    },
  );
}
