import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

const scope = RanchScope(userId: 'test-account', ranchId: 'test-ranch');

http.Response jsonResponse(Object payload, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(payload)),
      status,
      headers: const {'content-type': 'application/json'},
    );

Map<String, dynamic> item(String recordId, String animalId) => {
  'batch_name': 'Morning shearing',
  'delivery_state': 'MC_SYNC_PENDING',
  'availability': {'details_available': false, 'original_count': 0},
  'record': {
    'record_id': recordId,
    'batch_id': 7,
    'animal_id': animalId,
    'time': '2026-12-10 10:12:15',
    'measured_at': null,
    'mode': 0,
    'source': 0,
    'unit': 'μm',
    'stats': {
      'mean': 19.8,
      'stddev': 3.2,
      'cv': 16.16,
      'minimum': 18,
      'maximum': 22,
      'median': 20,
      'points': 1,
      'bins': List<int>.generate(31, (index) => index == 19 ? 1 : 0),
    },
    'distribution': {
      'bin_width_um': 2,
      'bins': List<int>.generate(256, (index) => index == 9 ? 1 : 0),
    },
    'complete': true,
    'requested': 1,
    'captured': 1,
    'analyzed': 1,
    'light': null,
    'comparison_id': '',
    'comparison_round': 0,
    'retest_group': null,
    'retest_number': 0,
  },
};

void main() {
  late RanchDatabase database;
  setUp(() => database = RanchDatabase.memory());
  tearDown(() => database.close());

  test(
    'commits each record before ACK and resumes from the saved cursor',
    () async {
      const firstId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';
      const secondId = 'b745aa85-3131-48be-9111-5ddcc00b4275';
      var interruptSecondPage = true;
      var ackCount = 0;
      final observedCursors = <String?>[];
      final observedPaths = <String>[];
      final client = MockClient((request) async {
        observedPaths.add(request.url.toString());
        if (request.url.path == '/api/sync/unsynced') {
          final cursor = request.url.queryParameters['cursor'];
          observedCursors.add(cursor);
          if (cursor == null) {
            return jsonResponse({
              'protocol_version': '1.0',
              'device_sn': 'WA-007',
              'items': [item(firstId, '000017')],
              'next_cursor': 'snapshot:record-1',
            });
          }
          if (interruptSecondPage) {
            interruptSecondPage = false;
            return http.Response('device temporarily unavailable', 503);
          }
          expect(cursor, 'snapshot:record-1');
          return jsonResponse({
            'protocol_version': '1.0',
            'device_sn': 'WA-007',
            'items': [item(secondId, '000018')],
            'next_cursor': null,
          });
        }
        if (request.url.path == '/api/sync/ack') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final ackItems = body['items'] as List<dynamic>;
          for (final ack in ackItems.cast<Map<String, dynamic>>()) {
            expect(ack.keys.toSet(), {
              'record_id',
              'batch_id',
              if (ack.containsKey('payload_sha256')) 'payload_sha256',
            });
            expect(
              await database.readRecord(scope, ack['record_id'] as String),
              isNotNull,
              reason: 'ACK arrived before its record was committed',
            );
          }
          ackCount += ackItems.length;
          return jsonResponse({
            'items': [
              for (final ack in ackItems.cast<Map<String, dynamic>>())
                {
                  'record_id': ack['record_id'],
                  'status': 'delivered',
                  'delivery_state': 'MC_SYNC_DELIVERED',
                },
            ],
          });
        }
        return http.Response('not found', 404);
      });
      final target = parseWoolConnectionCode(
        'http://192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'x' * 32}',
      )!;
      final session = DeviceSession(
        id: 'session',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-007',
        ),
        transport: DeviceLocalHttpClient(
          target.localBaseUri,
          credentials: DeviceCredential(
            'device-session',
            expiresAt: DateTime.utc(2100),
          ),
          transport: client,
        ),
      );
      final plugin = WoolAnalyzerPlugin(database: database);

      RanchFailure? interruption;
      try {
        await plugin.synchronize(session);
      } on RanchFailure catch (failure) {
        interruption = failure;
      }
      expect(interruption?.kind, FailureKind.server);
      expect(
        await database.loadBoardSyncCursor(scope, 'WA-007'),
        'snapshot:record-1',
        reason: 'requests: $observedPaths cursors: $observedCursors',
      );
      expect(ackCount, 1);

      final result = await plugin.synchronize(session, includeDelivered: true);
      expect(result.imported, 1);
      expect(result.duplicates, 1);
      expect(ackCount, 2);
      expect(observedCursors, [
        null,
        'snapshot:record-1',
        null,
        'snapshot:record-1',
      ]);
      expect(
        await database.loadBoardSyncCursor(scope, 'WA-007'),
        'snapshot:record-1',
      );
      expect(
        await database.loadBoardSyncCursor(
          scope,
          'WA-007',
          includeDelivered: true,
        ),
        isNull,
      );
      expect((await database.readRecord(scope, firstId))!.animalId, '000017');
      expect((await database.readRecord(scope, secondId))!.animalId, '000018');
      await session.close();
    },
  );

  test(
    'retries an ACK with the same idempotency key after its response is lost',
    () async {
      const firstId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';
      var failFirstAck = true;
      final ackClientIds = <String>[];
      final client = MockClient((request) async {
        if (request.url.path == '/api/sync/unsynced') {
          final cursor = request.url.queryParameters['cursor'];
          if (cursor == null) {
            return jsonResponse({
              'protocol_version': '1.0',
              'device_sn': 'WA-007',
              'items': [item(firstId, '000017')],
              'next_cursor': 'snapshot:ack-recovery',
            });
          }
          expect(cursor, 'snapshot:ack-recovery');
          return jsonResponse({
            'protocol_version': '1.0',
            'device_sn': 'WA-007',
            'items': [],
            'next_cursor': null,
          });
        }
        if (request.url.path == '/api/sync/ack') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          ackClientIds.add(body['client_id'] as String);
          if (failFirstAck) {
            failFirstAck = false;
            return jsonResponse({
              'code': 'DEVICE_BUSY',
              'message': 'Retry later.',
              'request_id': 'c8d2b202-ea09-40d7-ae62-8cc2ecfbc9c1',
            }, 503);
          }
          return jsonResponse({
            'items': [
              {
                'record_id': firstId,
                'status': 'already_delivered',
                'delivery_state': 'MC_SYNC_DELIVERED',
              },
            ],
          });
        }
        return http.Response('not found', 404);
      });
      final session = DeviceSession(
        id: 'ack-recovery',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-007',
        ),
        transport: DeviceLocalHttpClient(
          Uri.parse('http://192.168.1.40:8080'),
          credentials: DeviceCredential(
            'device-session',
            expiresAt: DateTime.utc(2100),
          ),
          transport: client,
        ),
      );
      final service = WoolAnalyzerSyncService(database);

      await expectLater(
        service.synchronize(session),
        throwsA(isA<RanchFailure>()),
      );
      expect(await database.readRecord(scope, firstId), isNotNull);
      expect(await database.pendingAcks(scope, 'WA-007'), hasLength(1));
      expect(
        await database.loadBoardSyncCursor(scope, 'WA-007'),
        'snapshot:ack-recovery',
      );

      await service.synchronize(session);
      expect(ackClientIds, hasLength(2));
      expect(ackClientIds[0], ackClientIds[1]);
      expect(await database.pendingAcks(scope, 'WA-007'), isEmpty);
      expect(await database.loadBoardSyncCursor(scope, 'WA-007'), isNull);
      await session.close();
    },
  );

  test(
    'ignores unknown fields in sync pages/ACKs and accepts null error on delivered ACK',
    () async {
      const firstId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';
      final extendedItem = item(firstId, '000017')
        ..['firmware_note'] = 'extra-item-field'
        ..['payload_sha256'] = 'A' * 64;
      (extendedItem['record'] as Map<String, dynamic>)['unit'] = 'um';
      (extendedItem['record'] as Map<String, dynamic>)['extra_record_field'] =
          123;
      final client = MockClient((request) async {
        if (request.url.path == '/api/sync/unsynced') {
          return jsonResponse({
            'protocol_version': '1.0',
            'device_sn': 'WA-007',
            'firmware_version': '2.1.0',
            'items': [extendedItem],
            'next_cursor': null,
          });
        }
        if (request.url.path == '/api/sync/ack') {
          return jsonResponse({
            'server_time': '2026-12-24T00:00:00Z',
            'items': [
              {
                'record_id': firstId,
                'status': 'delivered',
                'delivery_state': 'MC_SYNC_DELIVERED',
                'error': null,
                'extra_ack_field': true,
              },
            ],
          });
        }
        return http.Response('not found', 404);
      });
      final session = DeviceSession(
        id: 'tolerant-sync',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-007',
        ),
        transport: DeviceLocalHttpClient(
          Uri.parse('http://192.168.1.40:8080'),
          credentials: DeviceCredential(
            'device-session',
            expiresAt: DateTime.utc(2100),
          ),
          transport: client,
        ),
      );
      final result = await WoolAnalyzerSyncService(
        database,
      ).synchronize(session);
      expect(result.imported, 1);
      expect(await database.pendingAcks(scope, 'WA-007'), isEmpty);
      expect((await database.readRecord(scope, firstId))!.record['unit'], 'μm');
      await session.close();
    },
  );
}
