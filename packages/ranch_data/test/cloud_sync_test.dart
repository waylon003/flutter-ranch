import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'board_import_test.dart' show boardImport, recordId, scope;

class MemorySecrets implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

void main() {
  late RanchDatabase db;
  setUp(() => db = RanchDatabase.memory());
  tearDown(() => db.close());
  test(
    'old import cannot commit after departure lease releases or a new login begins',
    () async {
      final oldEpoch = db.accountWriteEpoch(scope.userId);
      final release = await db.beginAccountDeparture(scope.userId);
      release();
      await expectLater(
        db.persistBoardImport(boardImport(), expectedWriteEpoch: oldEpoch),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'ACCOUNT_OPERATION_CANCELLED',
          ),
        ),
      );
      expect(await db.readRecord(scope, recordId), isNull);
      await db.persistBoardImport(
        boardImport(),
        expectedWriteEpoch: db.accountWriteEpoch(scope.userId),
      );
      expect(await db.readRecord(scope, recordId), isNotNull);
    },
  );
  test(
    'departure waits for in-flight transaction and blocks new imports until release',
    () async {
      final started = Completer<void>(), finish = Completer<void>();
      final previous = db.transaction(() async {
        await db.persistBoardImport(boardImport());
        started.complete();
        await finish.future;
      });
      await started.future;
      var acquired = false;
      final lease = db.beginAccountDeparture(scope.userId).then((release) {
        acquired = true;
        return release;
      });
      await Future<void>.delayed(Duration.zero);
      expect(acquired, isFalse);
      finish.complete();
      await previous;
      final release = await lease;
      expect((await db.pendingAccountBackup(scope.userId)).records, 1);
      await expectLater(
        db.persistBoardImport(boardImport()),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'ACCOUNT_DEPARTURE_IN_PROGRESS',
          ),
        ),
      );
      release();
      expect(
        await db.persistBoardImport(boardImport()),
        ImportOutcome.duplicate,
      );
    },
  );
  CloudHttpClient client(Future<http.Response> Function(http.Request) action) =>
      CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('cloud-token'),
        transport: MockClient(action),
      );
  http.Response json(Object body, [int code = 200]) => http.Response(
    jsonEncode(body),
    code,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  final device = {
    'id': 'device-id',
    'device_sn': 'WA-007',
    'product_type': 'wool_analyzer',
    'name': 'WA',
    'status': 'active',
    'zone_id': null,
  };
  test(
    'explicit retry resumes exhausted blocked work while conflicts stay stopped',
    () async {
      await db.persistBoardImport(boardImport());
      await db.updateCloudTask(
        scope,
        recordId,
        status: 'blocked',
        code: 'network',
        attempts: 5,
      );
      await db.resumeCloudTasks(scope);
      expect((await db.cloudTasks(scope)).single.status, 'blocked');
      await db.resumeCloudTasks(scope, includeFailures: true);
      expect((await db.cloudTasks(scope)).single.status, 'pending');
      expect((await db.cloudTasks(scope)).single.attempts, 0);
      await db.updateCloudTask(
        scope,
        recordId,
        status: 'conflict',
        code: 'RECORD_CONFLICT',
      );
      await db.resumeCloudTasks(scope, includeFailures: true);
      expect((await db.cloudTasks(scope)).single.status, 'conflict');
    },
  );
  test(
    'cloud batches may share a display name without violating local source identity',
    () async {
      final first = boardImport().record;
      final second = jsonDecode(jsonEncode(first)) as Map<String, dynamic>
        ..['record_id'] = '8e23c140-3cd1-4b6a-ab76-212f1af95329'
        ..['batch_id'] = 8;
      Map<String, dynamic> remote(Map<String, dynamic> record, String batch) =>
          {
            'record_id': record['record_id'],
            'ranch_id': 'ranch',
            'device_id': 'device-id',
            'batch_id': batch,
            'record': record,
            'availability': {'details_available': false, 'original_count': 0},
            'photos': [],
            'received_at': '2026-12-14T01:00:00Z',
          };
      final repo = CloudReportRepository(
        db,
        client((r) async {
          if (r.url.path.endsWith('/devices')) return json([device]);
          if (r.url.path.endsWith('/flocks')) return json([]);
          if (r.url.path.endsWith('/wool-batches')) {
            return json({
              'items': [
                {'id': 'cloud-1', 'name': 'Shared display name'},
                {'id': 'cloud-2', 'name': 'Shared display name'},
              ],
              'next_cursor': null,
            });
          }
          return json({
            'items': [remote(first, 'cloud-1'), remote(second, 'cloud-2')],
            'next_cursor': null,
          });
        }),
      );
      await repo.refresh(scope);
      final records = await repo.merged(scope);
      expect(records, hasLength(2));
      expect(
        records.every((r) => r.batchName == 'Shared display name'),
        isTrue,
      );
      expect(
        (await db.select(db.localBatches).get())
            .map((b) => b.batchName)
            .toSet(),
        hasLength(2),
      );
      expect(await db.pendingAcks(scope, 'WA-007'), isEmpty);
    },
  );
  test(
    'same UUID and payload from another device keeps cloud batch and photos out of local report',
    () async {
      await db.persistBoardImport(boardImport());
      final other = {...device, 'id': 'device-B', 'device_sn': 'WA-008'};
      final remote = {
        'record_id': recordId,
        'ranch_id': 'ranch',
        'device_id': 'device-B',
        'batch_id': 'batch-B',
        'record': boardImport().record,
        'availability': {'details_available': true, 'original_count': 1},
        'photos': [
          {
            'photo_index': 0,
            'variant': 'original',
            'byte_size': 3,
            'sha256': 'a' * 64,
          },
        ],
        'received_at': '2026-12-14T01:00:00Z',
      };
      final repo = CloudReportRepository(
        db,
        client((r) async {
          if (r.url.path.endsWith('/devices')) return json([other]);
          if (r.url.path.endsWith('/flocks')) return json([]);
          if (r.url.path.endsWith('/wool-batches')) {
            return json({
              'items': [
                {'id': 'batch-B', 'name': 'Wrong batch', 'flock_id': 'flock-B'},
              ],
              'next_cursor': null,
            });
          }
          return json({
            'items': [remote],
            'next_cursor': null,
          });
        }),
      );
      await repo.refresh(scope);
      final record = (await repo.merged(scope)).single;
      expect(record.deviceSn, 'WA-007');
      expect(record.batchName, '批次一');
      expect(record.flockId, isNull);
      expect(record.cloudPhotos, isEmpty);
      expect(record.cloudStatus, 'conflict');
      expect(await db.listPhotos(scope, recordId), isEmpty);
      final evidence =
          await db.readCloudCache(scope, 'conflict:$recordId') as Map;
      expect(evidence['local_device_sn'], 'WA-007');
      expect(evidence['cloud_device_sn'], 'WA-008');
    },
  );

  for (final success in ['successful', 'duplicate']) {
    test(
      '$success alone confirms cloud queue and uses canonical batch id',
      () async {
        await db.persistBoardImport(boardImport());
        final order = <String>[];
        final cloud = client((r) async {
          order.add(r.url.path.split('/').last);
          if (r.method == 'GET') return json([device]);
          if (r.url.path.endsWith('/wool-batches')) {
            expect(jsonDecode(r.body)['source_batch_id'], 7);
            return json({'id': 'canonical-batch'});
          }
          final item = jsonDecode(r.body)['items'][0];
          expect(item['cloud_batch_id'], 'canonical-batch');
          expect(item['record']['animal_id'], '000017');
          return json({
            'items': [
              {
                'record_id': recordId,
                'status': success,
                'received_at': '2026-12-14T01:00:00Z',
              },
            ],
          });
        });
        final engine = CloudWoolSyncEngine(
          database: db,
          client: cloud,
          isAuthorized: (_) => true,
        );
        expect((await engine.run(scope)).synced, 1);
        expect((await db.cloudTasks(scope)).single.status, 'synced');
        expect(order, ['devices', 'wool-batches', 'wool-records:ingest']);
      },
    );
  }

  for (final code in ['RECORD_CONFLICT', 'BATCH_CONTEXT_CONFLICT']) {
    test(
      '$code retains local evidence and never automatically retries',
      () async {
        await db.persistBoardImport(boardImport());
        var calls = 0;
        final engine = CloudWoolSyncEngine(
          database: db,
          isAuthorized: (_) => true,
          client: client((r) async {
            if (r.method == 'GET') return json([device]);
            calls++;
            if (code == 'BATCH_CONTEXT_CONFLICT') {
              return json({'code': code}, 409);
            }
            if (r.url.path.endsWith('/wool-batches')) {
              return json({'id': 'canonical'});
            }
            return json({
              'items': [
                {
                  'record_id': recordId,
                  'status': 'rejected',
                  'error': {'code': code},
                },
              ],
            });
          }),
        );
        expect((await engine.run(scope)).conflicts, 1);
        final previous = calls;
        await engine.run(scope);
        expect(calls, previous);
        expect((await db.cloudTasks(scope)).single.status, 'conflict');
        expect(await db.readRecord(scope, recordId), isNotNull);
        final evidence =
            await db.readCloudCache(scope, 'conflict:$recordId') as Map;
        expect(evidence['local_record']['animal_id'], '000017');
      },
    );
  }

  test(
    '401 preserves records, ACK and photos; other account cannot read tasks',
    () async {
      await db.persistBoardImport(boardImport());
      final engine = CloudWoolSyncEngine(
        database: db,
        isAuthorized: (_) => true,
        client: client((r) async {
          if (r.method == 'GET') return json([device]);
          return json({'code': 'UNAUTHORIZED'}, 401);
        }),
      );
      await engine.run(scope);
      expect((await db.cloudTasks(scope)).single.status, 'blocked');
      expect(await db.readRecord(scope, recordId), isNotNull);
      expect(await db.pendingAcks(scope, 'WA-007'), hasLength(1));
      expect(
        await db.cloudTasks(
          const RanchScope(userId: 'other', ranchId: 'ranch'),
        ),
        isEmpty,
      );
      expect((await db.pendingAccountBackup('other')).records, 0);
    },
  );

  test(
    'offline import waits for a distinct secure claim; SN is rejected',
    () async {
      await db.persistBoardImport(boardImport());
      final secrets = MemorySecrets();
      var registrations = 0;
      final engine = CloudWoolSyncEngine(
        database: db,
        isAuthorized: (_) => true,
        claims: DeviceClaimProofStore(storage: secrets),
        client: client((r) async {
          if (r.method == 'GET') return json([]);
          registrations++;
          return json(device, 201);
        }),
      );
      expect((await engine.run(scope)).blocked, 1);
      expect(registrations, 0);
      expect(
        (await db.cloudTasks(scope)).single.errorCode,
        'DEVICE_CLAIM_REQUIRED',
      );
      await expectLater(
        engine.submitClaim(scope, sn: 'WA-007', name: 'WA', proof: 'WA-007'),
        throwsA(isA<RanchFailure>()),
      );
      expect(await db.readCloudCache(scope, 'claim-context:WA-007'), isNull);
      final store = DeviceClaimProofStore(storage: secrets);
      await store.write(scope, 'WA-007', 'private.proof');
      expect(
        await store.read(
          const RanchScope(userId: 'other', ranchId: 'ranch'),
          'WA-007',
        ),
        isNull,
      );
      expect(
        await store.read(
          const RanchScope(userId: 'account', ranchId: 'other'),
          'WA-007',
        ),
        isNull,
      );
    },
  );

  test(
    'cloud-only cursor pages cache without ACK or pending upload and merge UUID once',
    () async {
      final record = boardImport().record;
      final remote = {
        'record_id': recordId,
        'ranch_id': 'ranch',
        'device_id': 'device-id',
        'batch_id': 'cloud-batch',
        'record': record,
        'availability': {'details_available': false, 'original_count': 0},
        'photos': [],
        'received_at': '2026-12-14T01:00:00Z',
      };
      final repo = CloudReportRepository(
        db,
        client((r) async {
          if (r.url.path.endsWith('/devices')) return json([device]);
          if (r.url.path.endsWith('/flocks')) return json([]);
          if (r.url.path.endsWith('/wool-batches')) {
            return json({
              'items': [
                {'id': 'cloud-batch', 'name': 'Cloud Name'},
              ],
              'next_cursor': null,
            });
          }
          return json({
            'items': [remote],
            'next_cursor': null,
          });
        }),
      );
      await repo.refresh(scope);
      await repo.refresh(scope);
      final merged = await repo.merged(scope);
      expect(merged, hasLength(1));
      expect(merged.single.receivedAt, DateTime.utc(2026, 12, 14, 1));
      expect(merged.single.batchName, 'Cloud Name');
      expect(await db.pendingAcks(scope, 'WA-007'), isEmpty);
      expect((await db.pendingAccountBackup(scope.userId)).records, 0);
      expect(
        await db.persistBoardImport(boardImport()),
        ImportOutcome.duplicate,
      );
      expect(await db.pendingAcks(scope, 'WA-007'), hasLength(1));
      expect(
        await repo.merged(const RanchScope(userId: 'other', ranchId: 'ranch')),
        isEmpty,
      );
    },
  );
}
