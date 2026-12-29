import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _MemStorage implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');

  late RanchDatabase db;
  late RanchSecureTokenStore store;

  Future<void> seedZone(
    String id,
    String name, {
    bool withBoundary = false,
  }) async {
    await db
        .into(db.localZones)
        .insertOnConflictUpdate(
          LocalZonesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            zoneId: id,
            name: name,
            boundaryGeoJson: Value(
              withBoundary
                  ? '{"type":"Polygon","coordinates":[[[150,-30],[150.02,-30],[150.02,-30.02],[150,-30]]]}'
                  : null,
            ),
            version: 1,
            updatedAt: DateTime.utc(2026, 12, 15),
          ),
        );
  }

  setUp(() {
    db = RanchDatabase.memory();
    store = RanchSecureTokenStore(storage: _MemStorage());
  });

  tearDown(() async => db.close());

  testWidgets('管理分区支持新增、改名不丢草稿、有设备拦截删除、空分区删除与个人排序', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seedZone('z1', 'North paddock', withBoundary: true);
    await seedZone('z2', 'Nursery');
    await db.cacheDevices(scope, [
      {
        'id': 'dev-1',
        'device_sn': 'WA-001',
        'name': 'Analyzer 01',
        'product_type': 'wool_analyzer',
        'zone_id': 'z1',
        'status': 'active',
      },
    ]);

    final serverZones = <Map<String, Object?>>[
      {
        'id': 'z1',
        'ranch_id': scope.ranchId,
        'name': 'North paddock',
        'version': 1,
        'boundary_geojson': {
          'type': 'Polygon',
          'coordinates': [
            [
              [150.0, -30.0],
              [150.02, -30.0],
              [150.02, -30.02],
              [150.0, -30.0],
            ],
          ],
        },
        'updated_at': '2026-12-15T00:00:00Z',
      },
      {
        'id': 'z2',
        'ranch_id': scope.ranchId,
        'name': 'Nursery',
        'version': 1,
        'boundary_geojson': null,
        'updated_at': '2026-12-15T00:00:00Z',
      },
    ];

    final cloud = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (request.url.path.endsWith('/system/app-version')) {
          return http.Response('{}', 200);
        }
        if (request.url.path == '/api/v1/ranches/ranch-a/zones' &&
            request.method == 'GET') {
          return http.Response(jsonEncode(serverZones), 200);
        }
        if (request.url.path == '/api/v1/ranches/ranch-a/zones' &&
            request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final created = {
            'id': 'z3',
            'ranch_id': scope.ranchId,
            'name': body['name'],
            'version': 1,
            'boundary_geojson': null,
            'updated_at': '2026-12-15T00:00:00Z',
          };
          serverZones.add(created);
          return http.Response(jsonEncode(created), 201);
        }
        if (request.url.path == '/api/v1/ranches/ranch-a/zones/z1' &&
            request.method == 'PATCH') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body.containsKey('boundary_geojson'), isFalse);
          serverZones[0]['name'] = body['name'];
          serverZones[0]['version'] = 2;
          return http.Response(jsonEncode(serverZones[0]), 200);
        }
        if (request.url.path == '/api/v1/ranches/ranch-a/zones/z2' &&
            request.method == 'DELETE') {
          serverZones.removeWhere((z) => z['id'] == 'z2');
          return http.Response('', 204);
        }
        return http.Response('{"code":"OFFLINE"}', 503);
      }),
    );
    addTearDown(cloud.close);

    final repo = RanchZoneRepository(
      database: db,
      client: cloud,
      canManage: (_) => true,
      probe: () async => true,
    );
    await repo.writeDraft(
      scope,
      'z1',
      const ZoneDraft(
        name: 'North draft',
        vertices: [
          ZoneVertex(150, -30),
          ZoneVertex(150.1, -30),
          ZoneVertex(150.1, -30.1),
        ],
        version: 1,
        boundaryEdited: true,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          ranchDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(cloud),
          ranchZoneRepositoryProvider.overrideWithValue(repo),
          ranchInternetProvider.overrideWith((_) => Stream.value(true)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: scope.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scope.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              const RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('en', 'AU'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: RanchHomePage(scope: scope, onScan: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Manage paddocks'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchZoneManagementPage), findsOneWidget);

    await tester.tap(find.text('New paddock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'north paddock');
    await tester.tap(find.text('Create paddock'));
    await tester.pumpAndSettle();
    expect(
      find.text('A paddock with this name already exists'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'East paddock');
    await tester.tap(find.text('Create paddock'));
    await tester.pumpAndSettle();
    expect(find.text('East paddock'), findsOneWidget);

    await tester.tap(find.byTooltip('Manage North paddock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'North Ridge');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('North Ridge'), findsOneWidget);
    expect((await repo.readDraft(scope, 'z1'))?.name, 'North draft');

    await tester.tap(find.byTooltip('Manage North Ridge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete paddock'));
    await tester.pumpAndSettle();
    expect(find.text('Cannot delete paddock'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Manage Nursery'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete paddock'));
    await tester.pumpAndSettle();
    expect(find.text('Delete "Nursery"?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete paddock'));
    await tester.pumpAndSettle();
    expect(find.text('Nursery'), findsNothing);

    await tester.timedDrag(
      find.byIcon(Icons.drag_indicator).first,
      const Offset(0, 120),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.widgetWithText(MoxtonZoneTab, 'East paddock')).dx,
      lessThan(
        tester.getTopLeft(find.widgetWithText(MoxtonZoneTab, 'North Ridge')).dx,
      ),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('设备卡片锚定菜单移动分区仅提交 zone_id，未认领设备给出认领入口', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await seedZone('z1', 'North paddock');
    await seedZone('z2', 'South paddock');
    await db.cacheDevices(scope, [
      {
        'id': 'cloud-dev-1',
        'device_sn': 'WA-001',
        'name': 'Analyzer 01',
        'product_type': 'wool_analyzer',
        'zone_id': 'z1',
        'status': 'active',
      },
    ]);
    await db
        .into(db.localDevices)
        .insertOnConflictUpdate(
          LocalDevicesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: 'WA-002',
            productType: 'wool_analyzer',
            name: 'Unclaimed 02',
            zoneId: const Value('z1'),
            status: 'active',
            updatedAt: DateTime.utc(2026, 12, 15),
          ),
        );

    Map<String, Object?>? capturedPatch;
    var currentZoneId = 'z1';
    final cloud = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (request.url.path == '/api/v1/ranches/ranch-a/devices/cloud-dev-1' &&
            request.method == 'PATCH') {
          capturedPatch = jsonDecode(request.body) as Map<String, Object?>;
          currentZoneId = capturedPatch!['zone_id'] as String;
          return http.Response(
            jsonEncode({
              'id': 'cloud-dev-1',
              'device_sn': 'WA-001',
              'name': 'Analyzer 01',
              'product_type': 'wool_analyzer',
              'zone_id': currentZoneId,
              'status': 'active',
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/ranches/ranch-a/devices' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode([
              {
                'id': 'cloud-dev-1',
                'device_sn': 'WA-001',
                'name': 'Analyzer 01',
                'product_type': 'wool_analyzer',
                'zone_id': currentZoneId,
                'status': 'active',
              },
            ]),
            200,
          );
        }
        return http.Response('{"code":"OFFLINE"}', 503);
      }),
    );
    addTearDown(cloud.close);

    final products = {
      'wool_analyzer': HomeProduct(
        labelKey: 'woolAnalyzer',
        icon: Icons.sensors_outlined,
        supportsManagement: true,
        buildCard: (device, zone, large, options) => MoxtonDeviceCard(
          name: device.name,
          serial: device.deviceSn,
          zone: zone,
          icon: Icons.sensors_outlined,
          status: Text(device.status),
          onOptions: options,
        ),
      ),
    };

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          ranchDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(cloud),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: scope.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scope.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => [
              const RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('en', 'AU'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: RanchHomePage(scope: scope, onScan: () {}, products: products),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 已认领设备移动分区：仅发送 zone_id，避免覆盖设备名和启停状态。
    await tester.tap(find.byTooltip('Card options for Analyzer 01'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to paddock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('South paddock').last);
    await tester.pumpAndSettle();
    expect(capturedPatch, {'zone_id': 'z2'});
    expect(find.text('Device paddock updated'), findsOneWidget);

    // 未认领设备移动分区：提示认领并跳转设备管理页。
    await tester.tap(find.byTooltip('Card options for Unclaimed 02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to paddock'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm cloud ownership'), findsOneWidget);
    await tester.tap(find.text('Confirm cloud ownership'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchDeviceManagementPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
