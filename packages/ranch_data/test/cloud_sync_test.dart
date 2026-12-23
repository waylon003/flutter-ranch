import 'dart:convert';
import 'dart:async';
import 'dart:io';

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
  test('account backup summaries stay grouped by ranch and status', () async {
    const other = RanchScope(userId: 'account', ranchId: 'other-ranch');
    const otherRecord = '8e23c140-3cd1-4b6a-ab76-212f1af95329';
    await db.persistBoardImport(boardImport());
    await db.persistBoardImport(
      boardImport(targetScope: other, id: otherRecord),
    );
    await db.updateCloudTask(
      scope,
      recordId,
      status: 'conflict',
      code: 'RECORD_CONFLICT',
    );
    await db.updateCloudTask(
      other,
      otherRecord,
      status: 'blocked',
      code: 'FORBIDDEN',
    );

    final summaries = await db.pendingAccountBackupByRanch('account');
    expect(summaries.map((item) => item.scope.ranchId), [
      'other-ranch',
      'ranch',
    ]);
    expect(summaries.first, isA<CloudBackupSummary>());
    expect(summaries.first.records, 1);
    expect(summaries.first.blocked, 1);
    expect(summaries.last.conflicts, 1);
    expect((await db.pendingAccountBackup('account')).records, 2);
  });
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
  group('report recovery after unbinding', () {
    const secondId = '8e23c140-3cd1-4b6a-ab76-212f1af95329';
    const other = RanchScope(userId: 'account', ranchId: 'other');
    late List<Map<String, dynamic>> devices, batches, records;
    Map<String, dynamic> batch(String id, String sn, bool unbound) => {
      'ranch_id': scope.ranchId,
      'id': 'batch-$id',
      'device_id': id,
      'device_sn': sn,
      'device_unbound': unbound,
      'source_batch_id': 7,
      'name': 'Spring',
      'flock_id': 'flock-$id',
    };
    Map<String, dynamic> remote(String id, String binding) => {
      'record_id': id,
      'ranch_id': scope.ranchId,
      'device_id': binding,
      'batch_id': 'batch-$binding',
      'record': {...boardImport().record, 'record_id': id},
      'availability': {'details_available': false, 'original_count': 0},
      'photos': [],
      'received_at': '2026-12-14T01:00:00Z',
      'updated_at': '2026-12-14T01:00:00Z',
    };
    setUp(() {
      devices = [
        {...device, 'ranch_id': scope.ranchId},
      ];
      batches = [
        batch('old', 'WA-001', true),
        batch('device-id', 'WA-007', false),
      ];
      records = [remote(recordId, 'old'), remote(secondId, 'device-id')];
    });
    CloudReportRepository repository({
      bool paged = false,
    }) => CloudReportRepository(
      db,
      client((r) async {
        expect(r.method, 'GET');
        if (r.url.path.endsWith('/devices')) return json(devices);
        if (r.url.path.endsWith('/flocks') || r.url.path.endsWith('/zones')) {
          return json([]);
        }
        final rows = r.url.path.endsWith('/wool-batches') ? batches : records;
        if (!paged) return json({'items': rows, 'next_cursor': null});
        final page = int.parse(r.url.queryParameters['cursor'] ?? '0');
        return json({
          'items': [rows[page]],
          'next_cursor': page + 1 < rows.length ? '${page + 1}' : null,
        });
      }),
    );

    test(
      'mixed records restore twice and isolate archived sample rounds',
      () async {
        records = [
          for (int i = 0; i < 6; i++)
            remote(
              i == 0 ? recordId : '8e23c140-3cd1-4b6a-ab76-212f1af9532$i',
              i == 2 ? 'device-id' : 'old',
            ),
        ];
        for (var i = 0; i < 6; i++) {
          final r = records[i]['record'] as Map;
          if (i == 5) {
            r.remove('source');
            continue;
          }
          r['source'] = i < 3 ? 2 : i - 3;
          if (i == 1 || i == 2) r['retest_group'] = recordId;
        }
        final repo = repository(paged: true);
        for (var pass = 0; pass < 2; pass++) {
          await repo.refresh(scope);
          final rows = await repo.merged(scope);
          expect(rows, hasLength(6));
          expect(rows.earTags, {'000017'});
          expect(rows.temporaryCount, 3);
          expect(
            rows.where((r) => r.identity == WoolIdentity.review),
            hasLength(1),
          );
          final first = rows.firstWhere((r) => r.recordId == recordId);
          expect(
            rows.where(first.relatedTo).single.recordId,
            records[1]['record_id'],
          );
          expect((await db.readSyncSummary(scope)).pendingAckCount, 0);
          expect((await db.pendingAccountBackup(scope.userId)).records, 0);
        }
      },
    );

    for (final order in ['first', 'last', 'separate pages']) {
      test(
        'unbound record $order restores 2/2 twice without ACK or upload',
        () async {
          if (order == 'last') records = records.reversed.toList();
          final repo = repository(paged: order == 'separate pages');
          for (var pass = 0; pass < 2; pass++) {
            await repo.refresh(scope);
            final restored = await repo.merged(scope);
            expect(
              restored.map((r) => r.recordId),
              unorderedEquals([recordId, secondId]),
            );
            expect(
              restored.singleWhere((r) => r.recordId == recordId).deviceSn,
              'WA-001',
            );
            expect(
              (await db.select(db.localDevices).get()).single.deviceSn,
              'WA-007',
            );
            expect(await db.select(db.ackQueue).get(), isEmpty);
            expect((await db.pendingAccountBackup(scope.userId)).records, 0);
            expect(await repo.merged(other), isEmpty);
          }
        },
      );
    }

    test(
      'old phone preserves photos and separates a second binding with same SN and source batch',
      () async {
        devices = [
          {...device, 'id': 'old'},
        ];
        batches.first = batch('old', 'WA-007', false);
        final second = records.removeLast();
        records.first['photos'] = [
          {
            'photo_index': 0,
            'variant': 'preview',
            'byte_size': 3,
            'sha256': 'a' * 64,
          },
        ];
        final repo = repository();
        await repo.refresh(scope);
        await db.markPhotoCached(
          scope: scope,
          recordId: recordId,
          photoIndex: 0,
          variant: 'preview',
          path: 'cached.jpg',
          byteSize: 3,
          sha256: 'a' * 64,
        );
        devices.clear();
        batches.first['device_unbound'] = true;
        await repo.refresh(scope);
        expect(await db.select(db.localDevices).get(), isEmpty);
        expect(
          (await db.listPhotos(scope, recordId)).single.localPath,
          'cached.jpg',
        );
        expect(await db.listPhotos(other, recordId), isEmpty);
        devices.add(device);
        records.add(second);
        await repo.refresh(scope);
        final all = await repo.merged(scope);
        expect(
          all.map((r) => r.cloudBatchId),
          unorderedEquals(['batch-old', 'batch-device-id']),
        );
        expect(
          all.map((r) => r.flockId),
          unorderedEquals(['flock-old', 'flock-device-id']),
        );
        expect(
          (await db.select(db.localDevices).get()).single.deviceSn,
          'WA-007',
        );
        expect(await db.select(db.ackQueue).get(), isEmpty);
      },
    );

    test(
      'missing batch is retryable and does not hide the next valid record',
      () async {
        final old = batches.removeAt(0);
        final repo = repository();
        await repo.refresh(scope);
        expect((await repo.merged(scope)).single.recordId, secondId);
        expect(await db.readCloudCache(scope, 'cloud:incomplete'), [recordId]);
        batches.add(old);
        await repo.refresh(scope);
        expect(await repo.merged(scope), hasLength(2));
        expect(await db.readCloudCache(scope, 'cloud:incomplete'), isEmpty);
      },
    );

    test(
      'unbinding during refresh cannot restore control or replay an old ACK',
      () async {
        devices = [
          {...device, 'id': 'old'},
        ];
        batches.first = batch('old', 'WA-007', true);
        records.removeLast();
        await db.persistBoardImport(boardImport());
        await db.markCloudSynced(scope, recordId);
        final repo = repository();
        await repo.refresh(scope);
        expect((await repo.merged(scope)).single.archivedDeviceId, 'old');
        expect(await db.readCloudCache(scope, 'cloud:devices'), isEmpty);
        expect((await db.readSyncSummary(scope)).deviceCount, 0);
        expect((await db.watchSyncSummary(scope).first).pendingAckCount, 0);
        expect(await db.pendingAcks(scope, 'WA-007'), isEmpty);
        expect((await db.select(db.ackQueue).get()).single.status, 'pending');
        await db.cacheDevices(scope, [device]);
        expect(await db.pendingAcks(scope, 'WA-007'), isEmpty);
        await expectLater(
          db.persistBoardImport(boardImport()),
          throwsA(isA<RanchFailure>()),
        );
      },
    );

    test('foreign device response cannot enter the sync cache', () async {
      devices.first['ranch_id'] = other.ranchId;
      final engine = CloudWoolSyncEngine(
        database: db,
        client: client((_) async => json(devices)),
        isAuthorized: (_) => true,
      );
      await expectLater(
        engine.refreshDevices(scope),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'CLOUD_SCOPE_MISMATCH',
          ),
        ),
      );
      expect(await db.select(db.localDevices).get(), isEmpty);
      expect(await db.readCloudCache(scope, 'cloud:devices'), isNull);
    });

    test(
      'an unverified binding, missing serial or bad photo cannot poison other records',
      () async {
        final repo = repository();
        batches.first.remove('device_sn');
        await repo.refresh(scope);
        expect((await repo.merged(scope)).single.recordId, secondId);
        batches.first = batch('old', 'WA-001', true)..['device_id'] = 'wrong';
        await repo.refresh(scope);
        expect((await repo.merged(scope)).single.recordId, secondId);
        batches.first = batch('old', 'WA-001', true);
        records.first['photos'] = [
          {'photo_index': -1},
        ];
        await repo.refresh(scope);
        expect(await db.readCloudCache(scope, 'cloud:incomplete'), [recordId]);
        expect(await db.listPhotos(scope, recordId), isEmpty);
        expect((await repo.merged(scope)).single.recordId, secondId);
      },
    );

    for (final part in ['record', 'device', 'batch']) {
      test(
        'foreign $part rejected before writing any part of a refresh',
        () async {
          final row = switch (part) {
            'record' => records.last,
            'device' => devices.first,
            _ => batches.last,
          };
          row['ranch_id'] = other.ranchId;
          final repo = repository();
          await expectLater(
            repo.refresh(scope),
            throwsA(
              isA<RanchFailure>().having(
                (e) => e.code,
                'code',
                'CLOUD_SCOPE_MISMATCH',
              ),
            ),
          );
          expect(await repo.merged(scope), isEmpty);
          expect(await db.select(db.contractCache).get(), isEmpty);
        },
      );
    }
  });
  test(
    'report refresh keeps the last cache when timeout or malformed JSON occurs',
    () async {
      await db.persistBoardImport(boardImport());
      var mode = 'timeout';
      final cloud = client((request) async {
        if (request.url.path.endsWith('/devices')) return json([device]);
        if (mode == 'timeout') throw TimeoutException('local timeout');
        return http.Response(
          '{malformed',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final repository = CloudReportRepository(db, cloud);
      await expectLater(
        repository.refresh(scope),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.kind,
            'kind',
            FailureKind.network,
          ),
        ),
      );
      expect(await db.readRecord(scope, recordId), isNotNull);
      mode = 'malformed';
      await expectLater(
        repository.refresh(scope),
        throwsA(isA<FormatException>()),
      );
      expect(await db.readRecord(scope, recordId), isNotNull);
    },
  );

  test(
    'repeated or non-string pagination cursors stop before cache writes',
    () async {
      var anomaly = 'repeat';
      final cloud = client((request) async {
        if (request.url.path.endsWith('/devices')) return json([device]);
        if (request.url.path.endsWith('/wool-batches')) {
          return json({
            'items': const <Map<String, dynamic>>[],
            'next_cursor': anomaly == 'repeat' ? 'repeat' : 123,
          });
        }
        return json({'items': const [], 'next_cursor': 123});
      });
      final repository = CloudReportRepository(db, cloud);
      await expectLater(
        repository.refresh(scope),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'INVALID_CLOUD_CURSOR',
          ),
        ),
      );
      expect(await db.readCloudCache(scope, 'cloud:devices'), isNull);
      expect(await db.select(db.contractCache).get(), isEmpty);
      anomaly = 'non-string';
      await expectLater(
        repository.refresh(scope),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'INVALID_CLOUD_CURSOR',
          ),
        ),
      );
      expect(await db.select(db.contractCache).get(), isEmpty);
    },
  );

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
        status: 'blocked',
        code: 'FORBIDDEN',
      );
      await db.resumeCloudTasks(scope);
      expect((await db.cloudTasks(scope)).single.status, 'blocked');
      await db.resumeCloudTasks(scope, includeFailures: true);
      expect((await db.cloudTasks(scope)).single.errorCode, 'FORBIDDEN');
      await db.resumePermissionBlockedCloudTasks(scope);
      expect((await db.cloudTasks(scope)).single.status, 'pending');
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
          if (r.url.path.endsWith('/flocks') || r.url.path.endsWith('/zones')) {
            return json([]);
          }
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
          if (r.url.path.endsWith('/flocks') || r.url.path.endsWith('/zones')) {
            return json([]);
          }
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

  test(
    'incremental report refresh skips unchanged history and keeps late photos and batch renames',
    () async {
      final receivedAt = DateTime.utc(2026, 12, 14, 1);
      final updatedAt = DateTime.utc(2026, 12, 14, 1, 1);
      final changedAt = DateTime.utc(2026, 12, 14, 1, 2);
      final all = <Map<String, dynamic>>[
        for (var i = 0; i < 101; i++)
          {
            'record_id': i == 0
                ? recordId
                : '${recordId.substring(0, 34)}${(i + 128).toRadixString(16)}',
            'ranch_id': scope.ranchId,
            'device_id': device['id'],
            'batch_id': 'cloud-batch',
            'record': {
              ...boardImport().record,
              'record_id': i == 0
                  ? recordId
                  : '${recordId.substring(0, 34)}${(i + 128).toRadixString(16)}',
            },
            'availability': {'details_available': false, 'original_count': 0},
            'photos': <Map<String, dynamic>>[],
            'received_at': receivedAt
                .add(Duration(seconds: i))
                .toIso8601String(),
            'updated_at': updatedAt.toIso8601String(),
          },
      ];
      final batches = <Map<String, dynamic>>[
        {
          'ranch_id': scope.ranchId,
          'id': 'cloud-batch',
          'device_id': device['id'],
          'device_sn': device['device_sn'],
          'device_unbound': false,
          'source_batch_id': 7,
          'name': 'Spring',
        },
      ];
      final requests =
          <
            ({
              int requestBytes,
              int responseBytes,
              String path,
              Map<String, String> query,
            })
          >[];
      var incrementalCalls = 0;
      var changed = false;
      final cloud = client((request) async {
        if (request.url.path.endsWith('/devices')) {
          final encoded = jsonEncode([device]);
          requests.add((
            requestBytes: request.bodyBytes.length,
            responseBytes: utf8.encode(encoded).length,
            path: request.url.path,
            query: request.url.queryParameters,
          ));
          return http.Response(
            encoded,
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/flocks') ||
            request.url.path.endsWith('/zones')) {
          final encoded = jsonEncode([]);
          requests.add((
            requestBytes: request.bodyBytes.length,
            responseBytes: utf8.encode(encoded).length,
            path: request.url.path,
            query: request.url.queryParameters,
          ));
          return http.Response(
            encoded,
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/wool-batches')) {
          final encoded = jsonEncode({'items': batches, 'next_cursor': null});
          requests.add((
            requestBytes: request.bodyBytes.length,
            responseBytes: utf8.encode(encoded).length,
            path: request.url.path,
            query: request.url.queryParameters,
          ));
          return http.Response(
            encoded,
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final incremental = request.url.queryParameters.containsKey(
          'updated_after',
        );
        if (incremental) incrementalCalls++;
        final source = incremental
            ? (changed ? [all.first] : <Map<String, dynamic>>[])
            : all;
        final cursor = request.url.queryParameters['cursor'];
        final offset = cursor == null ? 0 : int.parse(cursor);
        final page = source.skip(offset).take(100).toList();
        final next = offset + page.length < source.length
            ? '${offset + page.length}'
            : null;
        final encoded = jsonEncode({'items': page, 'next_cursor': next});
        requests.add((
          requestBytes: request.bodyBytes.length,
          responseBytes: utf8.encode(encoded).length,
          path: request.url.path,
          query: request.url.queryParameters,
        ));
        return http.Response(
          encoded,
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final repository = CloudReportRepository(db, cloud);
      final timer = Stopwatch()..start();
      await repository.refresh(scope);
      final firstScreenIds = (await repository.merged(
        scope,
      )).map((r) => r.recordId).toSet();
      timer.stop();
      expect(firstScreenIds, hasLength(101));
      final initialRequests = requests.length;
      final initialResponseBytes = requests.fold<int>(
        0,
        (sum, item) => sum + item.responseBytes,
      );

      requests.clear();
      await repository.refresh(scope);
      final unchangedRequests = requests.length;
      final unchangedBytes = requests.fold<int>(
        0,
        (sum, item) => sum + item.responseBytes,
      );
      final recordsRequest = requests.singleWhere(
        (item) => item.path.endsWith('/wool-records'),
      );
      expect(recordsRequest.query, contains('updated_after'));
      expect(incrementalCalls, 1);
      expect(unchangedRequests, 5);
      expect(unchangedBytes, lessThan(initialResponseBytes));

      changed = true;
      all.first['updated_at'] = changedAt.toIso8601String();
      all.first['photos'] = [
        {
          'photo_index': 0,
          'variant': 'original',
          'byte_size': 18,
          'sha256': 'a' * 64,
        },
      ];
      batches.single['name'] = 'Renamed in cloud';
      requests.clear();
      await repository.refresh(scope);
      final finalRows = await repository.merged(scope);
      final finalRecordIds = finalRows.map((r) => r.recordId).toSet();
      expect(finalRecordIds, firstScreenIds);
      expect(
        finalRows.singleWhere((r) => r.recordId == recordId).cloudPhotos,
        hasLength(1),
      );
      expect(finalRows.every((r) => r.batchName == 'Renamed in cloud'), isTrue);
      expect(
        requests
            .singleWhere((item) => item.path.endsWith('/wool-records'))
            .responseBytes,
        greaterThan(0),
      );
      expect(timer.elapsedMicroseconds, greaterThanOrEqualTo(0));
      expect(initialRequests, 6);
      // ignore: avoid_print
      print(
        'A4_MOCK_METRICS ${jsonEncode({'full_pass_request_count': initialRequests * 2, 'incremental_pass_request_count': initialRequests + unchangedRequests, 'full_pass_response_bytes': initialResponseBytes * 2, 'incremental_pass_response_bytes': initialResponseBytes + unchangedBytes, 'unchanged_pass_bytes': unchangedBytes, 'first_screen_ms': timer.elapsedMilliseconds, 'final_record_count': finalRows.length, 'final_record_id_set_equal': finalRecordIds.length == firstScreenIds.length && finalRecordIds.containsAll(firstScreenIds)})}',
      );
    },
  );

  test(
    'incremental baseline restores 1000 records across 10 stable pages',
    () async {
      const count = 1000;
      final rows = <Map<String, dynamic>>[
        for (var index = 0; index < count; index++)
          {
            'record_id':
                '${recordId.substring(0, 33)}${(index + 256).toRadixString(16)}',
            'ranch_id': scope.ranchId,
            'device_id': device['id'],
            'batch_id': 'cloud-batch-1000',
            'record': {
              ...boardImport().record,
              'record_id':
                  '${recordId.substring(0, 33)}${(index + 256).toRadixString(16)}',
            },
            'availability': {'details_available': false, 'original_count': 0},
            'photos': const <Map<String, dynamic>>[],
            'received_at': DateTime.utc(
              2026,
              12,
              1,
            ).add(Duration(seconds: index)).toIso8601String(),
            'updated_at': '2026-12-14T01:00:00Z',
          },
      ];
      final batch = {
        'ranch_id': scope.ranchId,
        'id': 'cloud-batch-1000',
        'device_id': device['id'],
        'device_sn': device['device_sn'],
        'device_unbound': false,
        'source_batch_id': 7,
        'name': 'One thousand',
      };
      var recordPageRequests = 0;
      var incrementalRecordRequests = 0;
      var responseBytes = 0;
      final cloud = client((request) async {
        String encoded;
        if (request.url.path.endsWith('/devices')) {
          encoded = jsonEncode([device]);
        } else if (request.url.path.endsWith('/flocks') ||
            request.url.path.endsWith('/zones')) {
          encoded = jsonEncode([]);
        } else if (request.url.path.endsWith('/wool-batches')) {
          encoded = jsonEncode({
            'items': [batch],
            'next_cursor': null,
          });
        } else {
          final incremental = request.url.queryParameters.containsKey(
            'updated_after',
          );
          if (incremental) incrementalRecordRequests++;
          if (!incremental) recordPageRequests++;
          final offset = int.parse(
            request.url.queryParameters['cursor'] ?? '0',
          );
          final items = incremental
              ? <Map<String, dynamic>>[]
              : rows.skip(offset).take(100).toList();
          final next = incremental
              ? null
              : offset + items.length < rows.length
              ? '${offset + items.length}'
              : null;
          encoded = jsonEncode({'items': items, 'next_cursor': next});
        }
        responseBytes += utf8.encode(encoded).length;
        return http.Response(
          encoded,
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final repository = CloudReportRepository(db, cloud);
      final firstScreenTimer = Stopwatch()..start();
      await repository.refresh(scope);
      final mergeTimer = Stopwatch()..start();
      final restored = await repository.merged(scope);
      mergeTimer.stop();
      firstScreenTimer.stop();
      final restoredIds = restored.map((record) => record.recordId).toSet();
      final sourceIds = rows.map((row) => row['record_id'] as String).toSet();
      expect(recordPageRequests, 10);
      expect(restoredIds, hasLength(count));
      expect(restoredIds, sourceIds);
      expect(responseBytes, greaterThan(1_000_000));
      final firstPassBytes = responseBytes;
      final firstPassFirstScreenMs = firstScreenTimer.elapsedMilliseconds;
      final firstPassMergeMs = mergeTimer.elapsedMilliseconds;
      await repository.refresh(scope);
      final incrementalBytes = responseBytes - firstPassBytes;
      final incrementallyRestored = await repository.merged(scope);
      final incrementallyRestoredIds = incrementallyRestored
          .map((record) => record.recordId)
          .toSet();
      expect(recordPageRequests, 10);
      expect(incrementalRecordRequests, 1);
      expect(incrementallyRestoredIds, sourceIds);
      expect(incrementalBytes, lessThan(firstPassBytes));
      // ignore: avoid_print
      print(
        'A4_SCALE_METRICS ${jsonEncode({'records': count, 'record_page_requests': recordPageRequests, 'incremental_record_requests': incrementalRecordRequests, 'full_response_bytes': firstPassBytes, 'incremental_response_bytes': incrementalBytes, 'first_screen_ms': firstPassFirstScreenMs, 'local_merge_ms': firstPassMergeMs, 'incremental_id_set_equal': incrementallyRestoredIds.length == sourceIds.length && incrementallyRestoredIds.containsAll(sourceIds)})}',
      );
    },
  );

  test(
    'two ranches upload only their scoped records and confirm independently',
    () async {
      const secondScope = RanchScope(userId: 'account', ranchId: 'ranch-two');
      const secondRecordId = '8e23c140-3cd1-4b6a-ab76-212f1af95391';
      await db.persistBoardImport(boardImport());
      await db.persistBoardImport(
        boardImport(targetScope: secondScope, id: secondRecordId),
      );
      final requests =
          <
            ({
              String ranchId,
              String method,
              String path,
              int bodyBytes,
              int responseBytes,
            })
          >[];
      final cloud = client((request) async {
        final segments = request.url.path.split('/');
        final ranchId = segments.length > 4 ? segments[4] : '';
        // 让两个牧场的请求真正重叠，验证调度器按 scope 并行且计量各自独立。
        await Future<void>.delayed(Duration.zero);
        late http.Response response;
        if (request.method == 'GET') {
          if (request.url.path.endsWith('/devices')) {
            response = json([
              {...device, 'id': 'device-$ranchId'},
            ]);
          } else {
            response = json([]);
          }
        } else if (request.url.path.endsWith('/wool-batches')) {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          expect(payload['device_id'], 'device-$ranchId');
          response = json({'id': 'batch-$ranchId'});
        } else {
          final items = (jsonDecode(request.body)['items'] as List);
          expect(items, hasLength(1));
          response = json({
            'items': [
              {
                'record_id': items.single['record']['record_id'],
                'status': 'successful',
                'received_at': '2026-12-14T01:00:00Z',
              },
            ],
          });
        }
        requests.add((
          ranchId: ranchId,
          method: request.method,
          path: request.url.path,
          bodyBytes: request.bodyBytes.length,
          responseBytes: response.bodyBytes.length,
        ));
        return response;
      });
      final engine = CloudWoolSyncEngine(
        database: db,
        client: cloud,
        isAuthorized: (requested) => requested.userId == 'account',
      );
      final results = await Future.wait([
        engine.run(scope),
        engine.run(secondScope),
      ]);
      expect(results.map((result) => result.synced), [1, 1]);
      expect(requests.map((request) => request.ranchId).toSet(), {
        scope.ranchId,
        secondScope.ranchId,
      });
      for (final ranchId in [scope.ranchId, secondScope.ranchId]) {
        final ranchRequests = requests
            .where((request) => request.ranchId == ranchId)
            .toList();
        expect(ranchRequests, isNotEmpty);
        expect(
          ranchRequests.fold<int>(0, (sum, request) => sum + request.bodyBytes),
          greaterThan(0),
        );
        expect(
          ranchRequests.fold<int>(
            0,
            (sum, request) => sum + request.responseBytes,
          ),
          greaterThan(0),
        );
      }
      // ignore: avoid_print
      print(
        'A4_MULTI_RANCH_METRICS ${jsonEncode({
          'parallel': true,
          'request_count': requests.length,
          'request_bytes': requests.fold<int>(0, (sum, request) => sum + request.bodyBytes),
          'response_bytes': requests.fold<int>(0, (sum, request) => sum + request.responseBytes),
          'by_ranch': {
            for (final ranchId in [scope.ranchId, secondScope.ranchId]) ranchId: {'request_count': requests.where((request) => request.ranchId == ranchId).length, 'request_bytes': requests.where((request) => request.ranchId == ranchId).fold<int>(0, (sum, request) => sum + request.bodyBytes), 'response_bytes': requests.where((request) => request.ranchId == ranchId).fold<int>(0, (sum, request) => sum + request.responseBytes)},
          },
        })}',
      );
      expect((await db.cloudTasks(scope)).single.status, 'synced');
      expect((await db.cloudTasks(secondScope)).single.status, 'synced');
      expect(
        await db.readCloudCache(scope, 'cloud:receipt:$secondRecordId'),
        isNull,
      );
      expect(
        await db.readCloudCache(secondScope, 'cloud:receipt:$recordId'),
        isNull,
      );
    },
  );

  test(
    'partial validation rejection confirms successful siblings and retries only the rejected UUID',
    () async {
      final rejectedId = '${recordId.substring(0, 34)}ac';
      final finalId = '${recordId.substring(0, 34)}ad';
      for (final id in [recordId, rejectedId, finalId]) {
        await db.persistBoardImport(boardImport(id: id));
      }
      var rejectOne = true;
      final ingestIds = <List<String>>[];
      final cloud = client((request) async {
        if (request.method == 'GET') {
          return json(request.url.path.endsWith('/devices') ? [device] : []);
        }
        if (request.url.path.endsWith('/wool-batches')) {
          return json({'id': 'partial-batch'});
        }
        final items = (jsonDecode(request.body)['items'] as List);
        ingestIds.add(
          items.map((item) => item['record']['record_id'] as String).toList(),
        );
        return json({
          'items': [
            for (final item in items)
              if (rejectOne && item['record']['record_id'] == rejectedId)
                {
                  'record_id': rejectedId,
                  'status': 'rejected',
                  'error': {'code': 'VALIDATION_FAILED'},
                }
              else
                {
                  'record_id': item['record']['record_id'],
                  'status': rejectOne ? 'successful' : 'duplicate',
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
      final first = await engine.run(scope);
      expect(first.synced, 2);
      expect(first.blocked, 1);
      final firstTasks = await db.cloudTasks(scope);
      expect(firstTasks.where((task) => task.status == 'synced'), hasLength(2));
      expect(
        firstTasks.singleWhere((task) => task.recordId == rejectedId).status,
        'blocked',
      );
      rejectOne = false;
      await db.resumeCloudTasks(scope, includeFailures: true);
      final second = await engine.run(
        scope,
        now: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      );
      expect(second.synced, 1);
      expect(ingestIds.first, containsAll([recordId, rejectedId, finalId]));
      expect(ingestIds.last, [rejectedId]);
      expect(
        (await db.cloudTasks(scope)).every((task) => task.status == 'synced'),
        isTrue,
      );
    },
  );

  test(
    'account departure during an in-flight ingest keeps work pending for idempotent replay',
    () async {
      await db.persistBoardImport(boardImport());
      void Function()? releaseDeparture;
      var ingestCalls = 0;
      final cloud = client((request) async {
        if (request.method == 'GET') {
          return json(request.url.path.endsWith('/devices') ? [device] : []);
        }
        if (request.url.path.endsWith('/wool-batches')) {
          return json({'id': 'departure-batch'});
        }
        ingestCalls++;
        if (ingestCalls == 1) {
          releaseDeparture = await db.beginAccountDeparture(scope.userId);
        }
        final items = (jsonDecode(request.body)['items'] as List);
        return json({
          'items': [
            {
              'record_id': items.single['record']['record_id'],
              'status': ingestCalls == 1 ? 'successful' : 'duplicate',
              'received_at': '2026-12-14T01:00:00Z',
            },
          ],
        });
      });
      final engine = CloudWoolSyncEngine(
        database: db,
        client: cloud,
        isAuthorized: (requested) =>
            requested.userId == scope.userId && releaseDeparture == null,
      );
      expect((await engine.run(scope)).synced, 0);
      expect((await db.cloudTasks(scope)).single.status, 'pending');
      expect((await db.pendingAccountBackup(scope.userId)).records, 1);
      releaseDeparture!();
      releaseDeparture = null;
      expect((await engine.run(scope)).synced, 1);
      expect(ingestCalls, 2);
      expect((await db.pendingAccountBackup(scope.userId)).records, 0);
    },
  );

  test(
    'sync batches at 100 and resumes an idempotent request after a lost response',
    () async {
      final folder = await Directory.systemTemp.createTemp('moxton-a4-resume-');
      final file = File('${folder.path}${Platform.pathSeparator}ranch.sqlite');
      var persistent = RanchDatabase.open(file);
      for (var i = 0; i < 101; i++) {
        final id = '${recordId.substring(0, 34)}${(i + 128).toRadixString(16)}';
        await persistent.persistBoardImport(boardImport(id: id));
      }
      var loseFirstResponse = true;
      final chunkSizes = <int>[];
      var ingestRequestBytes = 0;
      var singleItemBaselineBytes = 0;
      var ingestResponseBytes = 0;
      final cloud = client((request) async {
        if (request.method == 'GET') {
          return json(request.url.path.endsWith('/devices') ? [device] : []);
        }
        if (request.url.path.endsWith('/wool-batches')) {
          return json({'id': 'batch-for-101'});
        }
        final items = (jsonDecode(request.body)['items'] as List);
        chunkSizes.add(items.length);
        ingestRequestBytes += request.bodyBytes.length;
        for (final item in items) {
          singleItemBaselineBytes += utf8
              .encode(
                jsonEncode({
                  'items': [item],
                }),
              )
              .length;
        }
        if (loseFirstResponse) {
          loseFirstResponse = false;
          throw TimeoutException('response dropped after server commit');
        }
        final response = json({
          'items': [
            for (final item in items)
              {
                'record_id': item['record']['record_id'],
                'status': 'duplicate',
                'received_at': '2026-12-14T01:00:00Z',
              },
          ],
        });
        ingestResponseBytes += response.bodyBytes.length;
        return response;
      });
      var engine = CloudWoolSyncEngine(
        database: persistent,
        client: cloud,
        isAuthorized: (_) => true,
      );
      await engine.run(scope);
      expect(
        (await persistent.cloudTasks(
          scope,
        )).where((t) => t.status == 'pending'),
        hasLength(101),
      );
      await persistent.close();
      persistent = RanchDatabase.open(file);
      engine = CloudWoolSyncEngine(
        database: persistent,
        client: cloud,
        isAuthorized: (_) => true,
      );
      final retryChunkStart = chunkSizes.length;
      final result = await engine.run(
        scope,
        now: DateTime.now().toUtc().add(const Duration(minutes: 1)),
      );
      expect(result.synced, 101);
      expect(chunkSizes.sublist(retryChunkStart), [100, 1]);
      expect(
        (await persistent.cloudTasks(scope)).where((t) => t.status == 'synced'),
        hasLength(101),
      );
      // ignore: avoid_print
      print(
        'A4_UPLOAD_METRICS ${jsonEncode({'single_item_baseline_requests': 101, 'batched_requests_including_lost_response': chunkSizes.length, 'single_item_baseline_bytes': singleItemBaselineBytes, 'batched_request_bytes': ingestRequestBytes, 'batched_response_bytes': ingestResponseBytes, 'retried_after_database_reopen': true, 'confirmed_records': result.synced})}',
      );
      await persistent.close();
      await folder.delete(recursive: true);
    },
  );

  test(
    'A3 restart keeps two-ranch, two-account queue, photo, and conflict protection',
    () async {
      const secondRanch = RanchScope(userId: 'account', ranchId: 'ranch-two');
      const secondAccount = RanchScope(userId: 'account-two', ranchId: 'ranch');
      const ranchTwoId = '8e23c140-3cd1-4b6a-ab76-212f1af95340';
      const accountTwoId = '8e23c140-3cd1-4b6a-ab76-212f1af95341';
      final folder = await Directory.systemTemp.createTemp(
        'moxton-a3-restart-',
      );
      final file = File('${folder.path}${Platform.pathSeparator}ranch.sqlite');
      var persistent = RanchDatabase.open(file);
      await persistent.persistBoardImport(boardImport());
      await persistent.persistBoardImport(
        boardImport(targetScope: secondRanch, id: ranchTwoId),
      );
      await persistent.persistBoardImport(
        boardImport(targetScope: secondAccount, id: accountTwoId),
      );
      await persistent.updateCloudTask(
        secondRanch,
        ranchTwoId,
        status: 'conflict',
        code: 'RECORD_CONFLICT',
      );
      await persistent.putCloudCache(secondRanch, 'conflict:$ranchTwoId', {
        'local_record': boardImport(
          targetScope: secondRanch,
          id: ranchTwoId,
        ).record,
        'cloud_evidence': {
          'record': {
            ...boardImport(targetScope: secondRanch, id: ranchTwoId).record,
            'mode': 1,
          },
          'photos': [],
        },
      });

      await persistent.saveBoardPhotoManifest(scope, recordId, [
        {
          'photo_index': 0,
          'variant': 'original',
          'available': true,
          'sha256': 'b' * 64,
          'byte_size': 24,
        },
      ]);
      await persistent.markPhotoCached(
        scope: scope,
        recordId: recordId,
        photoIndex: 0,
        variant: 'original',
        path: 'original.jpg',
        byteSize: 24,
        sha256: 'b' * 64,
      );
      await persistent.close();

      persistent = RanchDatabase.open(file);
      expect((await persistent.cloudTasks(scope)).single.status, 'pending');
      expect(
        (await persistent.cloudTasks(secondRanch)).single.status,
        'conflict',
      );
      final evidence =
          await persistent.readCloudCache(secondRanch, 'conflict:$ranchTwoId')
              as Map;
      expect(evidence['local_record'], isA<Map>());
      expect(evidence['cloud_evidence'], isA<Map>());
      expect((await persistent.pendingAccountBackup('account')).records, 2);
      expect((await persistent.pendingAccountBackup('account')).originals, 1);
      expect((await persistent.pendingAccountBackup('account-two')).records, 1);
      expect(await persistent.pendingOriginalPhotos(secondRanch), isEmpty);
      await persistent.resumeCloudTasks(secondRanch, includeFailures: true);
      expect(
        (await persistent.cloudTasks(secondRanch)).single.status,
        'conflict',
      );

      var allowed = false;
      var revokeOnDeviceResponse = false;
      var networkRequests = 0;
      final cloud = client((request) async {
        networkRequests++;
        if (request.method == 'GET') {
          if (request.url.path.endsWith('/devices')) {
            final response = json([device]);
            if (revokeOnDeviceResponse) allowed = false;
            return response;
          }
          return json([]);
        }
        if (request.url.path.endsWith('/wool-batches')) {
          return json({'id': 'restored-batch'});
        }
        final items = (jsonDecode(request.body)['items'] as List);
        return json({
          'items': [
            for (final item in items)
              {
                'record_id': item['record']['record_id'],
                'status': 'successful',
                'received_at': '2026-12-14T01:00:00Z',
              },
          ],
        });
      });
      final engine = CloudWoolSyncEngine(
        database: persistent,
        client: cloud,
        isAuthorized: (_) => allowed,
      );
      await engine.run(scope);
      expect(networkRequests, 0);
      expect((await persistent.cloudTasks(scope)).single.status, 'pending');

      allowed = true;
      revokeOnDeviceResponse = true;
      await engine.run(scope);
      expect(networkRequests, 1);
      expect((await persistent.cloudTasks(scope)).single.status, 'pending');
      expect(await persistent.readCloudCache(scope, 'cloud:devices'), isNull);

      allowed = true;
      revokeOnDeviceResponse = false;
      expect((await engine.run(scope)).synced, 1);
      expect((await persistent.pendingAccountBackup('account')).records, 1);
      expect((await persistent.pendingAccountBackup('account')).originals, 1);
      await persistent.markCloudPhoto(scope, recordId, 0, 'original');
      expect((await persistent.pendingAccountBackup('account')).originals, 0);
      expect((await persistent.pendingAccountBackup('account')).records, 1);
      await persistent.markCloudSynced(secondRanch, ranchTwoId);
      expect((await persistent.pendingAccountBackup('account')).records, 0);
      expect((await persistent.pendingAccountBackup('account')).originals, 0);
      expect((await persistent.pendingAccountBackup('account-two')).records, 1);
      await persistent.close();
      await folder.delete(recursive: true);
    },
  );

  for (final denied in ['devices', 'wool-batches', 'wool-records:ingest']) {
    test(
      'HTTP 403 at $denied persists only this ranch’s pending work',
      () async {
        const other = RanchScope(userId: 'account', ranchId: 'other');
        const otherUser = RanchScope(userId: 'another', ranchId: 'ranch');
        final conflict = '${recordId.substring(0, 34)}ab';
        for (final target in [scope, other, otherUser]) {
          await db.persistBoardImport(boardImport(targetScope: target));
        }
        await db.persistBoardImport(boardImport(id: conflict));
        await db.updateCloudTask(
          scope,
          conflict,
          status: 'conflict',
          code: 'RECORD_CONFLICT',
        );
        var paused = false;
        final cloud = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('cloud-token'),
          onForbidden: (_) => paused = true,
          transport: MockClient((request) async {
            expect(paused, isFalse);
            if (request.url.path.endsWith('/$denied')) {
              return json({'code': 'FORBIDDEN'}, 403);
            }
            if (request.method == 'GET') {
              return json(
                request.url.path.endsWith('/devices') ? [device] : [],
              );
            }
            return json({'id': 'permission-batch'});
          }),
        );
        addTearDown(cloud.close);
        final engine = CloudWoolSyncEngine(
          database: db,
          client: cloud,
          isAuthorized: (_) => !paused,
        );
        final progress = await engine.run(scope);
        expect(paused, isTrue);
        expect(progress.blocked, 1);
        await engine.run(scope);
        final blocked = (await db.cloudTasks(scope, status: 'blocked')).single;
        expect(blocked.recordId, recordId);
        expect(blocked.errorCode, 'FORBIDDEN');
        expect(
          (await db.cloudTasks(scope, status: 'conflict')).single.recordId,
          conflict,
        );
        expect((await db.cloudTasks(other)).single.status, 'pending');
        expect((await db.cloudTasks(otherUser)).single.status, 'pending');
      },
    );
  }

  test(
    'a per-record FORBIDDEN pauses all remaining ranch writes until membership refresh',
    () async {
      final secondId = '${recordId.substring(0, 34)}aa';
      final thirdId = '${recordId.substring(0, 34)}ab';
      for (final id in [recordId, secondId, thirdId]) {
        await db.persistBoardImport(boardImport(id: id));
      }
      var allowed = true;
      var paused = false;
      var ingestRequests = 0;
      final cloud = client((request) async {
        if (request.method == 'GET') {
          return json(request.url.path.endsWith('/devices') ? [device] : []);
        }
        if (request.url.path.endsWith('/wool-batches')) {
          return json({'id': 'permission-batch'});
        }
        ingestRequests++;
        final items = (jsonDecode(request.body)['items'] as List);
        return json({
          'items': [
            for (final item in items)
              {
                'record_id': item['record']['record_id'],
                if (ingestRequests == 1 &&
                    item['record']['record_id'] == recordId)
                  'status': 'rejected'
                else
                  'status': ingestRequests == 1 ? 'successful' : 'duplicate',
                if (ingestRequests == 1 &&
                    item['record']['record_id'] == recordId)
                  'error': {'code': 'FORBIDDEN'},
                if (ingestRequests != 1 ||
                    item['record']['record_id'] != recordId)
                  'received_at': '2026-12-14T01:00:00Z',
              },
          ],
        });
      });
      final engine = CloudWoolSyncEngine(
        database: db,
        client: cloud,
        isAuthorized: (_) => allowed && !paused,
        onPermissionRevoked: (_) => paused = true,
      );

      final first = await engine.run(scope);
      expect(first.synced, 2);
      expect(
        (await db.cloudTasks(scope)).where((task) => task.status == 'blocked'),
        hasLength(1),
      );
      expect(
        (await db.cloudTasks(scope)).where((task) => task.status == 'pending'),
        isEmpty,
      );
      expect(paused, isTrue);
      await engine.run(scope);
      expect(ingestRequests, 1);

      await db.resumePermissionBlockedCloudTasks(scope);
      paused = false;
      allowed = true;
      expect((await engine.run(scope)).synced, 1);
      expect(ingestRequests, 2);
      expect(
        (await db.cloudTasks(scope)).every((task) => task.status == 'synced'),
        isTrue,
      );
    },
  );

  for (final success in ['successful', 'duplicate']) {
    test(
      '$success alone confirms cloud queue and uses canonical batch id',
      () async {
        await db.persistBoardImport(boardImport());
        await db.updateCloudTask(
          scope,
          recordId,
          status: 'pending',
          code: 'network',
          attempts: 1,
          retryAt: DateTime.utc(2025),
        );
        final order = <String>[];
        final cloud = client((r) async {
          order.add(r.url.path.split('/').last);
          if (r.method == 'GET') {
            return json(r.url.path.endsWith('/devices') ? [device] : []);
          }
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
        final task = (await db.cloudTasks(scope)).single;
        expect(task.status, 'synced');
        expect(task.errorCode, isNull);
        expect(task.nextAttemptAt, isNull);
        expect(task.attempts, 0);
        expect(order, [
          'devices',
          'flocks',
          'zones',
          'wool-batches',
          'wool-records:ingest',
        ]);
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
            if (r.method == 'GET') {
              return json(r.url.path.endsWith('/devices') ? [device] : []);
            }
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
        if (code == 'RECORD_CONFLICT') {
          expect(evidence['cloud_evidence'], isA<Map>());
        }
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
          if (r.method == 'GET') {
            return json(r.url.path.endsWith('/devices') ? [device] : []);
          }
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
          if (r.url.path.endsWith('/flocks') || r.url.path.endsWith('/zones')) {
            return json([]);
          }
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
