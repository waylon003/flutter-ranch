import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'board_import_test.dart' show boardImport, recordId, scope;

void main() {
  late RanchDatabase db;
  late Directory dir;
  late File file;
  final posts = <Map<String, dynamic>>[];
  final zones = [
    {'id': 'north', 'name': 'North'},
  ];
  final flocks = [
    {'id': 'a', 'name': 'A', 'zone_id': 'north', 'status': 'active'},
  ];
  String? error;
  bool empty = false;
  final cloud = CloudHttpClient(
    Uri.parse('https://cloud.invalid'),
    credentials: const CloudCredential('token'),
    transport: MockClient((request) async {
      http.Response response(Object body, [int code = 200]) => http.Response(
        jsonEncode(body),
        code,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      switch (request.url.pathSegments.last) {
        case 'devices':
          return response([
            {
              'id': 'device',
              'device_sn': 'WA-007',
              'product_type': 'wool_analyzer',
              'name': 'WA',
              'status': 'active',
            },
          ]);
        case 'zones':
          return response(empty ? [] : zones);
        case 'flocks':
          return response(empty ? [] : flocks);
        case 'wool-batches':
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          posts.add(body);
          if (error != null) return response({'code': error}, 409);
          return response({...body, 'id': 'cloud', 'name': 'Renamed'});
        case 'wool-records:ingest':
          return response({
            'items': [
              {'record_id': recordId, 'status': 'successful'},
            ],
          });
        default:
          throw StateError(request.url.toString());
      }
    }),
  );
  Future<CloudSyncProgress> run() => CloudWoolSyncEngine(
    database: db,
    client: cloud,
    isAuthorized: (_) => true,
  ).run(scope);
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ranch-attribution');
    file = File('${dir.path}/report.sqlite');
    db = RanchDatabase.open(file);
    posts.clear();
    error = null;
    empty = false;
    await db.persistBoardImport(boardImport());
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'first sync discovers choices and waits without delaying the board ACK',
    () async {
      expect((await db.pendingAcks(scope, 'WA-007')).single.recordId, recordId);
      expect((await run()).awaitingChoice, 1);
      expect((await run()).awaitingChoice, 1);
      expect(posts, isEmpty);
      expect((await db.cloudTasks(scope)).single.attempts, 0);
    },
  );
  test(
    'a report refresh cannot release a pending choice or replace it with a sibling upload',
    () async {
      await run();
      const sibling = '8e23c140-3cd1-4b6a-ab76-212f1af95329';
      final repo = CloudReportRepository(
        db,
        CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            final rows = switch (request.url.pathSegments.last) {
              'devices' => [
                {
                  'id': 'device',
                  'device_sn': 'WA-007',
                  'name': 'WA',
                  'status': 'active',
                  'product_type': 'wool_analyzer',
                },
              ],
              'zones' => zones,
              'flocks' => flocks,
              'wool-batches' => {
                'items': [
                  {
                    'id': 'remote',
                    'device_id': 'device',
                    'source_batch_id': 7,
                    'name': 'Other phone',
                    'flock_id': 'other',
                    'zone_id': null,
                  },
                ],
              },
              _ => {
                'items': [
                  for (final id in [recordId, sibling])
                    {
                      'record_id': id,
                      'ranch_id': scope.ranchId,
                      'device_id': 'device',
                      'batch_id': 'remote',
                      'record': boardImport(id: id).record,
                      'photos': [],
                      'availability': {
                        'original_count': 0,
                        'details_available': false,
                      },
                    },
                ],
              },
            };
            return http.Response(
              jsonEncode(rows),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
      );
      await repo.refresh(scope);
      expect((await db.sourceBatch(scope, 'WA-007', 7))!.cloudBatchId, isNull);
      expect((await repo.read(scope, recordId))!.cloudBatchId, isNull);
      await run();
      expect(posts, isEmpty);
      await db.chooseBatch(scope, 'WA-007', 7, flockId: 'a');
      error = 'BATCH_CONTEXT_CONFLICT';
      await run();
      await repo.refresh(scope);
      expect(posts.single['flock_id'], 'a');
      expect((await db.batchDecision(scope, 'WA-007', 7)).conflict, isTrue);
      expect((await repo.read(scope, recordId))!.cloudBatchId, isNull);
      expect((await repo.read(scope, sibling))!.flockId, 'other');
    },
  );
  test(
    'opening a cached picker prevents an empty refresh from auto-uploading',
    () async {
      await db.putCloudCache(scope, 'cloud:flocks', flocks);
      await db.putCloudCache(scope, 'cloud:zones', zones);
      await db.prepareBatch(scope, 'WA-007', 7, empty: false);
      empty = true;
      await run();
      await db.close();
      db = RanchDatabase.open(file);
      await run();
      expect(posts, isEmpty);
      await db.chooseBatch(scope, 'WA-007', 7);
      expect((await run()).synced, 1);
    },
  );
  test('empty ranch backs up with both references omitted', () async {
    empty = true;
    expect((await run()).synced, 1);
    expect(
      posts.single.keys,
      unorderedEquals(['device_id', 'source_batch_id', 'name']),
    );
  });
  for (final choice in ['zone', 'flock', 'skip']) {
    test(
      'offline $choice survives database reopen and no repeated prompt',
      () async {
        await run();
        await db.close();
        db = RanchDatabase.open(file);
        expect((await db.batchOptions(scope)).flocks['a'], 'A');
        await db.chooseBatch(
          scope,
          'WA-007',
          7,
          flockId: choice == 'flock' ? 'a' : null,
          zoneId: choice == 'zone' ? 'north' : null,
        );
        await db.close();
        db = RanchDatabase.open(file);
        expect((await run()).synced, 1);
        expect(posts.single['zone_id'], choice == 'skip' ? null : 'north');
        expect(posts.single['flock_id'], choice == 'flock' ? 'a' : null);
        if (choice == 'skip') {
          expect(posts.single.containsKey('flock_id'), false);
        }
        expect(
          (await CloudReportRepository(
            db,
            cloud,
          ).merged(scope)).single.batchName,
          'Renamed',
        );
      },
    );
  }
  for (final code in ['BATCH_CONTEXT_INVALID', 'BATCH_CONTEXT_CONFLICT']) {
    test(
      '$code pauses the batch and accepts a new decision without re-import',
      () async {
        await run();
        await db.chooseBatch(scope, 'WA-007', 7, flockId: 'a');
        error = code;
        await run();
        await run();
        expect(posts, hasLength(1));
        expect((await db.batchDecision(scope, 'WA-007', 7)).error, code);
        error = null;
        await db.chooseBatch(
          scope,
          'WA-007',
          7,
          zoneId: code.endsWith('INVALID') ? 'north' : null,
        );
        expect((await run()).synced, 1);
        expect(posts.last['flock_id'], isNull);
        expect(
          posts.last['zone_id'],
          code.endsWith('INVALID') ? 'north' : null,
        );
        expect((await db.pendingAcks(scope, 'WA-007')), hasLength(1));
      },
    );
  }
}
