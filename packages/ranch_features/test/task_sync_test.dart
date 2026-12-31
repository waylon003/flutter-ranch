import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/src/field_mutation_sync.dart';
import 'package:ranch_features/src/field_photo.dart';

const scope = RanchScope(userId: 'a', ranchId: 'r');
const worker = RanchMembership(
  ranch: {'id': 'r'},
  role: RanchRole.operator,
  effectivePerms: {
    'task': {'level': 'operate', 'scope': 'assigned_only'},
    'asset': {'level': 'none'},
  },
);
Map<String, dynamic> task(String id) => {
  'id': id,
  'ranch_id': 'r',
  'assignee_user_id': 'a',
  'version': 1,
  'status': 'IN_PROGRESS',
  'title': 'Task $id',
};
http.Response response(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  late RanchDatabase db;
  late Directory dir;
  setUp(() async {
    db = RanchDatabase.memory();
    dir = await Directory.systemTemp.createTemp('task-photos-');
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  RanchFieldMutationSync setupSync(
    Future<http.Response> Function(http.Request) handler, {
    Future<http.Response> Function(http.Request)? put,
  }) {
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient(handler),
    );
    final media = SignedMediaTransport(
      transport: MockClient(put ?? ((_) async => http.Response('', 200))),
    );
    addTearDown(client.close);
    addTearDown(media.close);
    return RanchFieldMutationSync(db, client, media);
  }

  test('本机队列从 v6 升级后保留旧操作并接受地图点位', () async {
    final file = File('${dir.path}/v6.db');
    final old = RanchDatabase.open(file);
    await old.queueFieldMutation(
      scope,
      mutationId: 'before',
      kind: 'farm_note',
      targetId: 'note',
      clientUuid: 'note',
      payload: {'content': 'inspect'},
    );
    await old.customStatement('PRAGMA user_version = 6');
    await old.close();
    final migrated = RanchDatabase.open(file);
    try {
      await migrated.queueFieldMutation(
        scope,
        mutationId: 'after',
        kind: 'map_pin',
        targetId: 'pin',
        clientUuid: 'pin',
        payload: {'status': 'RESOLVED'},
      );
      expect(
        (await migrated.pendingFieldMutations(scope)).map((r) => r.mutationId),
        ['before', 'after'],
      );
    } finally {
      await migrated.close();
    }
  });

  final transfer = {
    ...task('move'),
    'target_type': 'FLOCK',
    'target_id': 'mob',
    'to_zone_id': 'south',
  };
  for (final camera in [true, false]) {
    test('转场确认：AI=$camera，401 后从完工重试，刷新地图与畜群且不重复关联', () async {
      await db.saveTasks(scope, [
        {...transfer, 'status': 'TODO'},
      ]);
      await db.queueTaskChange(
        scope,
        taskId: 'move',
        clientUuid: 'start',
        status: 'IN_PROGRESS',
      );
      await db.queueTaskChange(
        scope,
        taskId: 'move',
        clientUuid: 'done',
        status: 'DONE',
        actualQty: 492,
        notes: 'Recount',
        sourceRefId: camera ? 'camera' : null,
        sourceRefKey: camera ? 'session' : null,
      );
      final ack = {
        ...transfer,
        'actual_qty': 492,
        'version': 3,
        if (camera) ...{
          'camera_source_ref_id': 'camera',
          'camera_source_ref_key': 'session',
        },
      };
      final calls = <String>[];
      final bodies = <dynamic>[];
      var expired = true;
      final sync = setupSync((req) async {
        final path = req.url.pathSegments.last;
        calls.add(path);
        if (req.method == 'POST') bodies.add(jsonDecode(req.body));
        return switch (path) {
          'sync-batch' => response({
            'results': [
              {
                'index': 0,
                'id': 'move',
                'task': {...transfer, 'version': 2},
              },
            ],
          }),
          'apply-camera-count' => response(ack),
          'complete' =>
            expired
                ? response({}, 401)
                : response({...ack, 'status': 'DONE', 'version': 4}),
          'map-summary' => response({
            'zones': [],
            'pins': [],
            'pending_transfer_tasks': [],
            'devices': [],
            'recent_transfers': [],
          }),
          'flocks' => response([
            {
              'id': 'mob',
              'ranch_id': 'r',
              'quantity': 492,
              'zone_id': 'south',
              'version': 2,
            },
          ]),
          _ => response({}, 404),
        };
      });
      await sync.syncTasks(scope, worker);
      expect(calls, [
        'sync-batch',
        if (camera) 'apply-camera-count',
        'complete',
      ]);
      if (camera) {
        expect(bodies[1], {
          'source_ref_id': 'camera',
          'source_ref_key': 'session',
        });
      }
      expect(bodies.last, {'actual_qty': 492, 'notes': 'Recount'});
      expect((await db.pendingFieldMutations(scope)).single.clientUuid, 'done');
      expired = false;
      await sync.syncTasks(scope, worker);
      expect(calls, [
        'sync-batch',
        if (camera) 'apply-camera-count',
        'complete',
        'complete',
        'map-summary',
        'flocks',
      ]);
      expect(await db.pendingFieldMutations(scope), isEmpty);
      expect((await db.cachedTasks(scope)).single['status'], 'DONE');
      expect(
        (await db.readCloudCache(scope, 'cloud:flocks') as List)
            .single['quantity'],
        492,
      );
      expect(await db.readCloudCache(scope, 'zone-map-summary:r'), isNotNull);
    });
  }

  test('插钉、401、刷新、离线解除：回执替换本机 ID，刷新不复活已解除点位', () async {
    final payload = {
      'pin_type': 'HAZARD',
      'name': 'Fence',
      'notes': '',
      'lat': -30.1,
      'lng': 150.2,
    };
    final pin = {
      ...payload,
      'id': 'remote',
      'ranch_id': 'r',
      'status': 'ACTIVE',
    };
    var expired = true, created = false, resolved = false;
    final writes = <String>[];
    final sync = setupSync((req) async {
      if (req.url.path.endsWith('/map-summary')) {
        return response({
          'zones': [],
          'devices': [],
          'recent_transfers': [],
          'pending_transfer_tasks': [],
          'pins': [if (created && !resolved) pin],
        });
      }
      if (req.method == 'GET') return response([]);
      if (expired) return response({}, 401);
      writes.add('${req.method} ${req.url.path} ${req.body}');
      if (req.method == 'POST') {
        created = true;
        return response(pin, 201);
      }
      resolved = true;
      return response({...pin, 'status': 'RESOLVED'});
    });
    await sync.queuePin(scope, payload: payload);
    await sync.sync(scope);
    final local = (await sync.zones.refreshMapSummary(scope)).pins.single;
    expect(local.name, 'Fence');
    expect((await db.pendingFieldMutations(scope)).single.attempts, 1);
    await sync.queuePin(
      scope,
      resolveId: local.id,
      payload: {'status': 'RESOLVED'},
    );
    expect((await sync.zones.readCachedMapSummary(scope))!.pins, isEmpty);
    expect((await db.pendingFieldMutations(scope)).length, 2);
    expired = false;
    await sync.sync(scope);
    expect(writes, [
      'POST /api/v1/ranches/r/map-pins ${jsonEncode(payload)}',
      'PATCH /api/v1/ranches/r/map-pins/remote {"status":"RESOLVED"}',
    ]);
    expect((await sync.zones.readCachedMapSummary(scope))!.pins, isEmpty);
    expect(await db.pendingFieldMutations(scope), isEmpty);
  });

  test('后台打卡在途时新增完工，等待第二批回执且只发送一次', () async {
    await db.saveTasks(scope, [
      {...task('a'), 'status': 'TODO'},
    ]);
    await db.queueTaskChange(
      scope,
      taskId: 'a',
      clientUuid: 'start',
      status: 'IN_PROGRESS',
    );
    final started = Completer<void>();
    final release = Completer<void>();
    final sent = <String>[];
    final sync = setupSync((req) async {
      final item = (jsonDecode(req.body)['items'] as List).single;
      sent.add(item['client_uuid']);
      if (sent.length == 1) {
        started.complete();
        await release.future;
      }
      return response({
        'results': [
          {
            'id': 'a',
            'index': 0,
            'task': {
              ...task('a'),
              'status': item['status'],
              'version': sent.length + 1,
            },
          },
        ],
      });
    });
    final background = sync.syncTasks(scope, worker);
    await started.future;
    await db.queueTaskChange(
      scope,
      taskId: 'a',
      clientUuid: 'finish',
      status: 'DONE',
    );
    final submit = sync.syncTasks(scope, worker);
    release.complete();
    await submit.timeout(const Duration(seconds: 3));
    expect(sent, ['start', 'finish']);
    expect(await db.pendingFieldMutations(scope), isEmpty);
    await background;
  });

  test('20 个任务 50 张私有照片，断网续传后批次 503 保留原件和 UUID，确认后清理', () async {
    final photos = <File>[];
    final tasks = [for (var i = 0; i < 20; i++) task('t$i')];
    await db.saveTasks(scope, tasks);
    final source = File('${dir.path}/camera.jpg');
    final uuids = <String>[];
    for (var i = 0; i < 20; i++) {
      final paths = <String>[];
      for (var j = 0; j < (i.isEven ? 3 : 2); j++) {
        await source.writeAsBytes([photos.length, 1, 2, 3]);
        final path = await copyFieldPhoto(scope, source, dir);
        expect(path, contains('/ranch-field/a/r/'));
        paths.add(path);
        photos.add(File(path));
      }
      uuids.add(newFieldUuid());
      await db.queueTaskChange(
        scope,
        taskId: 't$i',
        clientUuid: uuids.last,
        status: 'DONE',
        actualQty: i + 1,
        photoPaths: paths,
      );
    }
    await source.delete();
    final events = <String>[];
    final batches = <List>[];
    final keys = <String, List<String>>{};
    final digests = <String>[];
    var interrupted = false;
    final sync = setupSync(
      (req) async {
        final path = req.url.path;
        final body = jsonDecode(req.body);
        if (path.endsWith('/photo-uploads')) {
          final id = body['sha256'] as String;
          digests.add(id);
          events.add('sign');
          return response({
            'upload_id': id,
            'upload_url': 'https://bucket.invalid/$id',
            'method': 'PUT',
            'headers': {'Content-Type': 'image/jpeg', 'Content-Length': '4'},
            'completion_token': 'token',
          }, 201);
        }
        if (path.endsWith('/complete')) {
          final tid = req.url.pathSegments[5];
          final photo = req.url.pathSegments[7];
          final key = 'verified/tasks/$tid/$photo';
          (keys[tid] ??= []).add(key);
          events.add('complete');
          return response({'photo_id': photo, 'object_key': key});
        }
        if (path == '/api/v1/ranches/r/tasks/sync-batch') {
          events.add('batch');
          final items = body['items'] as List;
          batches.add(items);
          if (batches.length == 1) return response({}, 503);
          return response({
            'results': [
              for (var i = 0; i < items.length; i++)
                {
                  'id': items[i]['id'],
                  'index': i,
                  'task': {
                    ...task(items[i]['id']),
                    'status': 'DONE',
                    'version': 5,
                    'photos': keys[items[i]['id']],
                  },
                },
            ],
          });
        }
        return response({}, 404);
      },
      put: (req) async {
        events.add('put');
        expect(req.headers.containsKey('authorization'), isFalse);
        expect(
          req.url.pathSegments.single,
          sha256.convert(req.bodyBytes).toString(),
        );
        if (digests.length == 2 && !interrupted) {
          interrupted = true;
          throw http.ClientException('offline');
        }
        return http.Response('', 200);
      },
    );
    await sync.syncTasks(scope, worker);
    expect(events, ['sign', 'put', 'complete', 'sign', 'put']);
    expect(await db.pendingFieldMutations(scope), hasLength(20));
    await Future.wait([
      sync.syncTasks(scope, worker),
      sync.syncTasks(scope, worker),
    ]);
    expect(events.where((e) => e == 'complete'), hasLength(50));
    expect(digests.toSet(), hasLength(50));
    expect(digests, hasLength(51));
    expect(batches, hasLength(1));
    expect(
      batches.single.map((item) => item['client_uuid']),
      unorderedEquals(uuids),
    );
    expect(
      batches.single.any(
        (item) =>
            item.containsKey('uploaded_keys') || item.containsKey('photos'),
      ),
      isFalse,
    );
    expect(await db.pendingFieldMutations(scope), hasLength(20));
    expect(photos.every((f) => f.existsSync()), isTrue);
    await sync.syncTasks(scope, worker);
    await sync.syncTasks(scope, worker);
    expect(batches, hasLength(2));
    expect(batches.first, batches.last);
    expect(events.reversed.take(2), ['batch', 'batch']);
    expect(await db.pendingFieldMutations(scope), isEmpty);
    expect(photos.any((f) => f.existsSync()), isFalse);
  });

  test('离线连贯打卡再完工，网络异常、缺失回执保留队列，条目错误互不影响', () async {
    await db.saveTasks(scope, [
      {...task('a'), 'status': 'TODO'},
      task('b'),
      task('c'),
    ]);
    await db.queueTaskChange(
      scope,
      taskId: 'a',
      clientUuid: 'start',
      status: 'IN_PROGRESS',
    );
    for (final id in ['a', 'b', 'c']) {
      await db.queueTaskChange(
        scope,
        taskId: id,
        clientUuid: 'finish-$id',
        status: 'DONE',
      );
    }
    final calls = <List>[];
    final sync = setupSync((req) async {
      final items = jsonDecode(req.body)['items'] as List;
      calls.add(items.map((i) => i['client_uuid']).toList());
      if (calls.length == 1) throw http.ClientException('offline');
      if (calls.length == 2) {
        return response({
          'results': [
            for (var i = 0; i < items.length; i++)
              {
                'index': i,
                'id': items[i]['id'],
                'error': items[i]['id'] == 'b'
                    ? 'TASK_STATE_CONFLICT'
                    : 'FORBIDDEN',
              },
          ],
        });
      }
      if (calls.length == 3) return response({'results': []});
      return response({
        'results': [
          {
            'index': 0,
            'id': 'a',
            'task': {
              ...task('a'),
              'version': calls.length,
              'status': items.single['status'],
            },
          },
        ],
      });
    });
    await sync.syncTasks(scope, worker);
    expect(calls.first, ['start']);
    expect(calls[1], unorderedEquals(['finish-b', 'finish-c']));
    expect(await db.pendingFieldMutations(scope), hasLength(2));
    await sync.syncTasks(scope, worker);
    expect(calls[2], ['start']);
    expect(await db.pendingFieldMutations(scope), hasLength(2));
    await sync.syncTasks(scope, worker);
    expect(calls.skip(3), [
      ['start'],
      ['finish-a'],
    ]);
    expect(await db.retryFailedFieldMutations(scope), 0);
    final history = await db.fieldMutationHistory(scope);
    expect(history.where((row) => row.status == 'synced'), hasLength(2));
    expect(
      history
          .where((row) => row.status == 'failed')
          .map((row) => row.errorCode),
      unorderedEquals(['TASK_STATE_CONFLICT', 'FORBIDDEN']),
    );
  });

  test('一批任务按条目确认，终态冲突保留，限流重试沿用原 UUID', () async {
    final ids = ['done', 'conflict', 'limited'];
    await db.saveTasks(scope, ids.map(task).toList());
    for (final id in ids) {
      await db.queueTaskChange(
        scope,
        taskId: id,
        clientUuid: 'uuid-$id',
        status: 'DONE',
      );
    }
    final batches = <List>[];
    final sync = setupSync((req) async {
      final items = jsonDecode(req.body)['items'] as List;
      batches.add(items);
      return response({
        'results': [
          for (final (index, item) in items.indexed)
            {
              'index': index,
              'id': item['id'],
              if (item['id'] == 'conflict')
                'error': 'TASK_STATE_CONFLICT'
              else if (item['id'] == 'limited' && batches.length == 1)
                'error': 'RATE_LIMITED'
              else
                'task': {...task(item['id']), 'version': 2, 'status': 'DONE'},
            },
        ],
      });
    });
    await sync.syncTasks(scope, worker);
    expect(
      (await db.pendingFieldMutations(scope)).single.clientUuid,
      'uuid-limited',
    );
    await sync.syncTasks(scope, worker);
    expect(batches.last.single['client_uuid'], 'uuid-limited');
    final history = await db.fieldMutationHistory(scope);
    expect(
      history.where((r) => r.status == 'failed').single.targetId,
      'conflict',
    );
    expect(history.where((r) => r.status == 'synced'), hasLength(2));
    await db.queueTaskChange(
      scope,
      taskId: 'done',
      clientUuid: 'uuid-done',
      status: 'DONE',
    );
    expect(await db.pendingFieldMutations(scope), isEmpty);
  });

  for (final code in [403, 404, 409]) {
    test('任务照片请求 $code 后保留文件与失败记录，停止自动重试', () async {
      await db.saveTasks(scope, [task('t')]);
      final photo = await File('${dir.path}/photo.jpg').writeAsBytes([1, 2, 3]);
      await db.queueTaskChange(
        scope,
        taskId: 't',
        clientUuid: 'finish',
        status: 'DONE',
        photoPaths: [photo.path],
      );
      var calls = 0;
      final sync = setupSync((req) async {
        calls++;
        return response({
          'code': code == 409 ? 'TASK_STATE_CONFLICT' : 'FORBIDDEN',
        }, code);
      });
      await sync.sync(scope);
      expect(calls, 0);
      await sync.syncTasks(scope, worker);
      await db.retryFailedFieldMutations(scope);
      await sync.syncTasks(scope, worker);
      expect(calls, 1);
      expect((await db.fieldMutationHistory(scope)).single.status, 'failed');
      expect(await photo.exists(), isTrue);
    });
  }
}
