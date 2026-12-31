import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' show Value;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';

const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
const draft = ZoneDraft(
  name: 'North',
  vertices: [],
  version: 3,
  boundaryEdited: false,
);
Map<String, Object?> zone({String ranch = 'ranch-a', int version = 4}) => {
  'id': 'zone-a',
  'ranch_id': ranch,
  'name': 'North',
  'version': version,
  'boundary_geojson': null,
  'updated_at': '2026-12-14T00:00:00Z',
};

void main() {
  test('版本元数据不可用仍证明云端可达，不应让卫星地图误入离线', () async {
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      transport: MockClient(
        (request) async =>
            http.Response(jsonEncode({'code': 'APP_VERSION_UNAVAILABLE'}), 503),
      ),
    );
    addTearDown(client.close);
    expect(await probeRanchInternet(client), true);
  });
  test('连接失败与跨源重定向均不能证明云端可达', () async {
    for (final redirect in [false, true]) {
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        transport: MockClient((request) async {
          if (redirect) {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://other.invalid'},
              isRedirect: true,
            );
          }
          throw http.ClientException('network unavailable');
        }),
      );
      addTearDown(client.close);
      expect(await probeRanchInternet(client), false);
    }
  });
  late RanchDatabase db;
  setUp(() => db = RanchDatabase.memory());
  tearDown(() => db.close());
  RanchZoneRepository repository(
    Future<http.Response> Function(http.Request) send, {
    bool authorized = true,
    bool online = true,
  }) {
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient(send),
    );
    addTearDown(client.close);
    return RanchZoneRepository(
      database: db,
      client: client,
      canManage: (_) => authorized,
      probe: () async => online,
    );
  }

  test('土地用途随分区版本保存，断网后按账号及牧场恢复，清空后不会沿用旧色', () async {
    var data = {...zone(), 'land_use': 'CROP', 'enterprise_id': 'e1'};
    final repo = repository(
      (request) async => http.Response(
        jsonEncode(request.url.path.endsWith('/zones') ? [data] : []),
        200,
      ),
    );
    await repo.refresh(scope);
    final online = await repo.loadMapContext(scope);
    expect(online.zoneLandUses, {'zone-a': 'CROP'});
    expect(online.zoneEnterpriseIds, {'zone-a': 'e1'});

    final offline = repository(
      (_) async => throw http.ClientException('offline'),
    );
    data = {...zone(version: 3), 'land_use': 'YARD'};
    await repo.refresh(scope);
    expect(
      (await offline.loadMapContext(scope)).zoneLandUses,
      online.zoneLandUses,
    );
    for (final other in const [
      RanchScope(userId: 'user-b', ranchId: 'ranch-a'),
      RanchScope(userId: 'user-a', ranchId: 'ranch-b'),
    ]) {
      expect((await offline.loadMapContext(other)).zoneLandUses, isEmpty);
    }
    data = {...zone(version: 5), 'land_use': null};
    await repo.refresh(scope);
    expect((await offline.loadMapContext(scope)).zoneLandUses, isEmpty);
  });

  const drawn = ZoneDraft(
    name: 'North',
    vertices: [
      ZoneVertex(150, -30),
      ZoneVertex(151, -30),
      ZoneVertex(151, -31),
    ],
    version: 1,
    boundaryEdited: true,
  );
  final withBoundary = {
    ...zone(version: 2),
    'boundary_geojson': ZoneGeometry.polygon(drawn.vertices),
  };

  test('先按名称建区并放入设备，补画后迟到的无边界列表不能回滚离线轮廓', () async {
    final started = Completer<void>(), reply = Completer<http.Response>();
    final repo = repository((request) async {
      if (request.method == 'POST') {
        expect(jsonDecode(request.body)['boundary_geojson'], isNull);
        return http.Response(jsonEncode(zone(version: 1)), 201);
      }
      if (request.method == 'GET') {
        started.complete();
        return reply.future;
      }
      expect(jsonDecode(request.body), {
        'name': 'North',
        'version': 1,
        'boundary_geojson': withBoundary['boundary_geojson'],
      });
      return http.Response(
        jsonEncode({...withBoundary, 'land_use': 'YARD'}),
        200,
      );
    });
    await repo.createZoneByName(scope, 'North');
    await db
        .into(db.localDevices)
        .insert(
          LocalDevicesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: 'WA-1',
            productType: 'wool_analyzer',
            name: 'WA-1',
            zoneId: const Value('zone-a'),
            status: 'active',
            updatedAt: DateTime.utc(2026),
          ),
        );
    final pending = repo.refresh(scope);
    await started.future;
    await repo.save(scope, 'zone-a', drawn);
    reply.complete(http.Response(jsonEncode([zone(version: 1)]), 200));
    await pending;
    final offline = repository(
      (_) async => throw http.ClientException('offline'),
    );
    await expectLater(offline.refresh(scope), throwsA(isA<RanchFailure>()));
    final cached = await db.select(db.localZones).getSingle();
    expect(cached.version, 2);
    expect(ZoneGeometry.read(cached.boundaryGeoJson), drawn.vertices);
    expect((await offline.loadMapContext(scope)).zoneLandUses, {
      'zone-a': 'YARD',
    });
    expect((await repo.zoneReferences(scope, 'zone-a')).devices, 1);
  });

  test('旧列表不删除请求期间新建的分区，也不复活已经删除的分区', () async {
    for (final create in [true, false]) {
      final started = Completer<void>(), reply = Completer<http.Response>();
      final slow = repository((_) {
        started.complete();
        return reply.future;
      });
      final pending = slow.refresh(scope);
      await started.future;
      final repo = repository(
        (request) async => switch (request.method) {
          'POST' => http.Response(jsonEncode(zone(version: 1)), 201),
          'DELETE' => http.Response('', 204),
          _ => http.Response('[]', 200),
        },
      );
      if (create) {
        await repo.createZoneByName(scope, 'North');
      } else {
        await repo.deleteZone(scope, 'zone-a');
      }
      reply.complete(
        http.Response(jsonEncode(create ? [] : [zone(version: 1)]), 200),
      );
      await pending;
      expect(await db.select(db.localZones).get(), hasLength(create ? 1 : 0));
    }
  });

  test('保存响应迟到不能覆盖更高版本，也不能清掉请求期间改写的草稿', () async {
    final started = Completer<void>(), reply = Completer<http.Response>();
    final repo = repository((_) {
      started.complete();
      return reply.future;
    });
    final pending = repo.save(scope, 'zone-a', drawn);
    await started.future;
    await repo.writeDraft(scope, 'zone-a', draft);
    final refreshed = repository(
      (_) async => http.Response(jsonEncode([zone()]), 200),
    );
    await refreshed.refresh(scope);
    reply.complete(http.Response(jsonEncode(withBoundary), 200));
    await pending;
    expect((await repo.readDraft(scope, 'zone-a'))?.toJson(), draft.toJson());
    expect((await db.select(db.localZones).getSingle()).version, 4);
  });

  test('刷新分区更新version并保留本机批次外键', () async {
    final repo = repository(
      (_) async => http.Response(jsonEncode([zone()]), 200),
    );
    await repo.refresh(scope);
    await db
        .into(db.localDevices)
        .insert(
          LocalDevicesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: 'WA',
            productType: 'wool_analyzer',
            name: 'WA',
            status: 'active',
            updatedAt: DateTime.now(),
          ),
        );
    await db
        .into(db.localBatches)
        .insert(
          LocalBatchesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: 'WA',
            sourceBatchId: 1,
            batchName: 'batch',
            zoneId: const Value('zone-a'),
          ),
        );
    await repo.refresh(scope);
    expect((await db.select(db.localBatches).get()).single.zoneId, 'zone-a');
    expect((await db.select(db.localZones).get()).single.version, 4);
  });

  test('地图摘要读取后缓存，离线时返回最近缓存', () async {
    final summaryJson = {
      'zones': [
        {
          'id': 'zone-a',
          'name': 'North',
          'area_ha': 12,
          'total_head': 10,
          'total_dse': 80,
          'dse_per_ha': 6.67,
          'target_dse_per_ha': 8.25,
          'last_grazed_at': '2026-09-01',
          'zone_withholding_until': '2027-01-15',
          'flocks': [
            {
              'id': 'flock-a',
              'name': 'Merino',
              'quantity': 10,
              'dse_per_head': 8,
              'in_withholding': false,
              'withholding_until': null,
            },
          ],
        },
      ],
      'devices': [
        {
          'id': 'device-a',
          'name': 'Camera',
          'product_type': 'camera',
          'status': 'active',
          'zone_id': 'zone-a',
          'online': true,
        },
      ],
      'recent_transfers': [],
      'pending_transfer_tasks': [
        {
          'id': 'task',
          'flock_id': 'flock-a',
          'to_zone_id': 'south',
          'planned_date': '2027-01-01',
        },
      ],
      'pins': [
        for (final t in ['HAZARD', 'EXCLUSION', 'WATER', 'GATE'])
          {
            'id': t,
            'pin_type': t,
            'ranch_id': 'ranch-a',
            'name': 'Point',
            'notes': '',
            'lat': -30,
            'lng': 150,
            'status': 'ACTIVE',
          },
      ],
    };
    final online = repository((request) async {
      expect(request.url.path, '/api/v1/ranches/ranch-a/zones/map-summary');
      return http.Response(jsonEncode(summaryJson), 200);
    });
    final received = await online.loadMapSummary(scope);
    expect(received.zones.single.totalHead, 10);
    expect(received.devices.single.zoneId, 'zone-a');
    final offline = repository(
      (_) async => throw http.ClientException('offline'),
    );
    final cached = await offline.loadMapSummary(scope);
    expect(cached.zones.single.name, 'North');
    expect(cached.zones.single.targetDsePerHa, 8.25);
    expect(cached.zones.single.lastGrazedAt, DateTime(2026, 9));
    expect(cached.zones.single.zoneWithholdingUntil, DateTime(2027, 1, 15));
    expect(cached.pendingTransferTasks.single.toZoneId, 'south');
    expect(
      cached.toJson()['pending_transfer_tasks'],
      summaryJson['pending_transfer_tasks'],
    );
    expect(cached.toJson()['pins'], summaryJson['pins']);
    expect(
      cached.pins.where((p) => p.visible(facilities: false)).map((p) => p.id),
      ['HAZARD', 'EXCLUSION'],
    );
    expect(cached.pins.where((p) => p.visible(facilities: true)), hasLength(4));
    expect(
      cached.pins.where((p) => p.visible(facilities: false, route: true)),
      hasLength(4),
    );
  });

  test('草稿按账号、牧场、分区隔离，删除草稿不会影响其他范围', () async {
    final repo = repository((_) async => http.Response('', 500));
    await repo.writeDraft(scope, 'zone-a', draft);
    await repo.writeDraft(
      scope,
      'zone-b',
      const ZoneDraft(
        name: 'South',
        vertices: [],
        version: 1,
        boundaryEdited: true,
      ),
    );
    expect((await repo.readDraft(scope, 'zone-a'))?.name, 'North');
    expect(
      await repo.readDraft(
        const RanchScope(userId: 'user-b', ranchId: 'ranch-a'),
        'zone-a',
      ),
      isNull,
    );
    expect(
      await repo.readDraft(
        const RanchScope(userId: 'user-a', ranchId: 'ranch-b'),
        'zone-a',
      ),
      isNull,
    );
    expect(await repo.readDraft(scope, null), isNull);
    await repo.clearDraft(scope, 'zone-a');
    expect(await repo.readDraft(scope, 'zone-a'), isNull);
    expect((await repo.readDraft(scope, 'zone-b'))?.name, 'South');
  });
  test('离线时包括只填名称创建也不会提交，草稿保留', () async {
    var calls = 0;
    final repo = repository((_) async {
      calls++;
      return http.Response('{}', 201);
    }, online: false);
    await expectLater(
      repo.save(scope, null, draft),
      throwsA(
        isA<RanchFailure>().having((e) => e.kind, 'kind', FailureKind.network),
      ),
    );
    expect(calls, 0);
    expect((await repo.readDraft(scope, null))?.name, 'North');
  });
  test('只读或操作员无法保存且不会发送请求', () async {
    var calls = 0;
    final repo = repository((_) async {
      calls++;
      return http.Response('{}', 200);
    }, authorized: false);
    await expectLater(
      repo.save(scope, 'zone-a', draft),
      throwsA(
        isA<RanchFailure>().having(
          (e) => e.kind,
          'kind',
          FailureKind.forbidden,
        ),
      ),
    );
    expect(calls, 0);
    expect((await repo.readDraft(scope, 'zone-a'))?.version, 3);
  });
  test('只填名称在线创建边界为 null，成功后清草稿并更新缓存', () async {
    final repo = repository((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/ranches/ranch-a/zones');
      expect(jsonDecode(request.body), {
        'name': 'North',
        'boundary_geojson': null,
      });
      return http.Response(jsonEncode(zone(version: 1)), 201);
    });
    await repo.save(scope, null, draft);
    expect(await repo.readDraft(scope, null), isNull);
    final cached = await db.select(db.localZones).getSingle();
    expect(cached.version, 1);
    expect(cached.boundaryGeoJson, isNull);
  });
  test('PATCH携带旧version，409保留名称、顶点及版本草稿且不覆盖缓存', () async {
    final edited = ZoneDraft(
      name: 'North',
      vertices: [
        const ZoneVertex(150, -30),
        const ZoneVertex(151, -30),
        const ZoneVertex(151, -31),
      ],
      version: 3,
      boundaryEdited: true,
    );
    final repo = repository((request) async {
      expect(request.method, 'PATCH');
      final body = jsonDecode(request.body) as Map;
      expect(body['version'], 3);
      expect(ZoneGeometry.read(body['boundary_geojson']), edited.vertices);
      return http.Response('{"code":"VERSION_CONFLICT"}', 409);
    });
    await expectLater(
      repo.save(scope, 'zone-a', edited),
      throwsA(
        isA<RanchFailure>().having((e) => e.kind, 'kind', FailureKind.conflict),
      ),
    );
    final stored = await repo.readDraft(scope, 'zone-a');
    expect(stored?.name, 'North');
    expect(stored?.version, 3);
    expect(stored?.vertices, edited.vertices);
    expect(await db.select(db.localZones).get(), isEmpty);
  });
  test('只改名称时PATCH省略边界，显式清除时提交null', () async {
    var i = 0;
    final repo = repository((request) async {
      final body = jsonDecode(request.body) as Map;
      if (i++ == 0) {
        expect(body.containsKey('boundary_geojson'), false);
      } else {
        expect(body['boundary_geojson'], isNull);
        expect(body.containsKey('boundary_geojson'), true);
      }
      return http.Response(jsonEncode(zone()), 200);
    });
    await repo.save(scope, 'zone-a', draft);
    await repo.save(
      scope,
      'zone-a',
      const ZoneDraft(
        name: 'North',
        vertices: [],
        version: 4,
        boundaryEdited: true,
      ),
    );
  });
  test('刷新只更新当前账号牧场，失败保留已有轮廓', () async {
    final repo = repository(
      (_) async => http.Response(jsonEncode([zone()]), 200),
    );
    await repo.refresh(scope);
    final other = repository(
      (_) async => http.Response(jsonEncode([zone(ranch: 'ranch-b')]), 200),
    );
    await other.refresh(const RanchScope(userId: 'user-a', ranchId: 'ranch-b'));
    await other.refresh(const RanchScope(userId: 'user-b', ranchId: 'ranch-b'));
    final failed = repository((_) async => http.Response('offline', 503));
    await expectLater(failed.refresh(scope), throwsA(isA<RanchFailure>()));
    expect(await db.select(db.localZones).get(), hasLength(3));
    final mismatch = repository(
      (_) async => http.Response(jsonEncode([zone(ranch: 'wrong')]), 200),
    );
    await expectLater(mismatch.refresh(scope), throwsA(isA<RanchFailure>()));
    expect(await db.select(db.localZones).get(), hasLength(3));
  });
  test('互联网探测使用公开API且不依赖登录状态', () async {
    var calls = 0;
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      transport: MockClient((request) async {
        calls++;
        expect(request.url.path, '/api/v1/system/app-version');
        expect(request.headers.containsKey('authorization'), false);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);
    expect(await probeRanchInternet(client), true);
    expect(calls, 1);
  });
  test('分区删除409保留缓存和草稿，成功后刷新并清除草稿', () async {
    var conflict = true, deleted = false;
    final repo = repository((request) async {
      if (request.method == 'DELETE') {
        if (conflict) return http.Response('{"code":"ZONE_IN_USE"}', 409);
        deleted = true;
        return http.Response('', 204);
      }
      return http.Response(jsonEncode(deleted ? [] : [zone()]), 200);
    });
    await repo.refresh(scope);
    await repo.writeDraft(scope, 'zone-a', draft);
    await expectLater(
      repo.deleteZone(scope, 'zone-a'),
      throwsA(isA<RanchFailure>()),
    );
    expect(await db.select(db.localZones).get(), hasLength(1));
    expect(await repo.readDraft(scope, 'zone-a'), isNotNull);
    conflict = false;
    await repo.deleteZone(scope, 'zone-a');
    expect(await db.select(db.localZones).get(), isEmpty);
    expect(await repo.readDraft(scope, 'zone-a'), isNull);
  });

  test('分区改名与按名创建均不覆盖或清除未提交的地图草稿', () async {
    const existingDraft = ZoneDraft(
      name: 'Unsaved boundary edit',
      vertices: [
        ZoneVertex(150, -30),
        ZoneVertex(150.5, -30),
        ZoneVertex(150.5, -30.5),
      ],
      version: 2,
      boundaryEdited: true,
    );
    const newDraft = ZoneDraft(
      name: 'New unsaved drawing',
      vertices: [
        ZoneVertex(151, -31),
        ZoneVertex(151.5, -31),
        ZoneVertex(151.5, -31.5),
      ],
      version: null,
      boundaryEdited: true,
    );
    final requests = <Map<String, Object?>>[];
    final repo = repository((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      requests.add({
        'method': request.method,
        'path': request.url.path,
        'body': body,
      });
      if (request.method == 'POST') {
        return http.Response(
          jsonEncode({
            'id': 'zone-new',
            'ranch_id': scope.ranchId,
            'name': body['name'],
            'version': 1,
            'boundary_geojson': null,
            'updated_at': '2026-12-15T00:00:00Z',
          }),
          201,
        );
      }
      return http.Response(
        jsonEncode({
          'id': 'zone-a',
          'ranch_id': scope.ranchId,
          'name': body['name'],
          'version': 3,
          'boundary_geojson': null,
          'updated_at': '2026-12-15T00:00:00Z',
        }),
        200,
      );
    });
    await repo.writeDraft(scope, 'zone-a', existingDraft);
    await repo.writeDraft(scope, null, newDraft);

    await repo.createZoneByName(scope, '  East paddock  ');
    expect(requests.last['method'], 'POST');
    expect(requests.last['body'], {
      'name': 'East paddock',
      'boundary_geojson': null,
    });
    expect((await repo.readDraft(scope, null))?.name, 'New unsaved drawing');

    await repo.renameZone(
      scope,
      LocalZone(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        zoneId: 'zone-a',
        name: 'North',
        boundaryGeoJson: null,
        version: 2,
        updatedAt: DateTime.utc(2026),
      ),
      'North Renamed',
    );
    expect(requests.last['method'], 'PATCH');
    final patchBody = requests.last['body'] as Map<String, Object?>;
    expect(patchBody, {'name': 'North Renamed', 'version': 2});
    expect(patchBody.containsKey('boundary_geojson'), false);
    final preserved = await repo.readDraft(scope, 'zone-a');
    expect(preserved?.name, 'Unsaved boundary edit');
    expect(preserved?.vertices, existingDraft.vertices);
    expect(preserved?.boundaryEdited, true);
  });

  test('zoneReferences 按账号与牧场隔离统计设备、批次与羊群关联', () async {
    final repo = repository(
      (_) async => http.Response(jsonEncode([zone()]), 200),
    );
    await repo.refresh(scope);
    await db
        .into(db.localDevices)
        .insert(
          LocalDevicesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: 'WA-1',
            productType: 'wool_analyzer',
            name: 'WA-1',
            zoneId: const Value('zone-a'),
            status: 'active',
            updatedAt: DateTime.now(),
          ),
        );
    await db
        .into(db.localBatches)
        .insert(
          LocalBatchesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: 'WA-1',
            sourceBatchId: 1,
            batchName: 'batch-1',
            zoneId: const Value('zone-a'),
          ),
        );
    await db
        .into(db.localFlocks)
        .insert(
          LocalFlocksCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            flockId: 'flock-1',
            number: 'F-01',
            name: 'Merino',
            zoneId: const Value('zone-a'),
            status: 'active',
            version: 1,
          ),
        );
    final refs = await repo.zoneReferences(scope, 'zone-a');
    expect(refs, (devices: 1, batches: 1, flocks: 1));
    final other = await repo.zoneReferences(
      const RanchScope(userId: 'other', ranchId: 'ranch-a'),
      'zone-a',
    );
    expect(other, (devices: 0, batches: 0, flocks: 0));
  });
}
