import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'package:ranch_features/src/zone_map_bitmaps.dart';

const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
final boundary = ZoneGeometry.polygon([
  const ZoneVertex(150, -30),
  const ZoneVertex(150.02, -30),
  const ZoneVertex(150.02, -30.02),
  const ZoneVertex(150, -30.02),
]);
LocalZone cachedZone() => LocalZone(
  accountId: scope.userId,
  ranchId: scope.ranchId,
  zoneId: 'zone-a',
  name: 'North paddock',
  boundaryGeoJson: jsonEncode(boundary),
  version: 2,
  updatedAt: DateTime.utc(2026),
);

class FailedOnceDraftRepository extends RanchZoneRepository {
  FailedOnceDraftRepository(RanchDatabase db, CloudHttpClient client)
    : super(database: db, client: client, canManage: (_) => true);
  int reads = 0, writes = 0;
  @override
  Future<ZoneDraft?> readDraft(RanchScope scope, String? zoneId) async {
    if (++reads == 1) throw StateError('temporary storage read failure');
    return const ZoneDraft(
      name: 'Recovered draft',
      vertices: [
        ZoneVertex(150, -30),
        ZoneVertex(151, -30),
        ZoneVertex(151, -31),
      ],
      version: 7,
      boundaryEdited: true,
    );
  }

  @override
  Future<void> writeDraft(
    RanchScope scope,
    String? zoneId,
    ZoneDraft draft,
  ) async {
    writes++;
  }
}

class CachedZonesRepository extends RanchZoneRepository {
  CachedZonesRepository(RanchDatabase db, CloudHttpClient client)
    : super(database: db, client: client, canManage: (_) => true);
  final refreshes = <RanchScope>[];
  @override
  Future<void> refresh(RanchScope scope) async {
    refreshes.add(scope);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('MapTestFont');
    font.addFont(
      File(
        '../plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
      ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
    );
    await font.load();
  });
  Future<ProviderContainer> mount(
    WidgetTester tester,
    Widget page, {
    RanchRole role = RanchRole.owner,
    bool online = false,
    MockClient? transport,
    Stream<bool>? connectivity,
    bool configured = false,
    double scale = 1,
    Size size = const Size(390, 844),
    GlobalKey? capture,
    RanchZoneRepository Function(RanchDatabase, CloudHttpClient)?
    repositoryFactory,
    Future<void> Function(RanchDatabase)? seed,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = RanchDatabase.memory();
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: transport ?? MockClient((_) async => http.Response('[]', 200)),
    );
    if (seed != null) await seed(db);
    final container = ProviderContainer(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        if (repositoryFactory != null)
          ranchZoneRepositoryProvider.overrideWithValue(
            repositoryFactory(db, client),
          ),
        ranchInternetProvider.overrideWith(
          (ref) => connectivity ?? Stream.value(online),
        ),
        ranchMapsConfiguredProvider.overrideWith((ref) async => configured),
        ranchAuthSessionProvider.overrideWith(
          (ref) => RanchAuthSession(
            userId: scope.userId,
            accessToken: 'token',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        ),
        activeRanchIdProvider.overrideWith((ref) => scope.ranchId),
        ranchMembershipsProvider.overrideWith(
          (ref) => [
            RanchMembership(
              ranch: {'id': scope.ranchId, 'name': 'Moxton station'},
              role: role,
            ),
          ],
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      client.close();
      await db.close();
    });
    var theme = moxtonTheme();
    theme = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'MapTestFont'),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            theme: theme,
            locale: const Locale('en', 'AU'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: page,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  test('地图按纬度、经度解析并拒绝越界坐标', () {
    expect(
      parseRanchCoordinates('-34.512, 148.921'),
      const LatLng(-34.512, 148.921),
    );
    expect(parseRanchCoordinates(' -90， 180 '), const LatLng(-90, 180));
    for (final query in [
      '91, 83',
      '34, -182',
      'NaN, 3',
      'Sydney',
      '123 Main St',
    ]) {
      expect(parseRanchCoordinates(query), isNull);
    }
  });
  testWidgets('零设备分区绘制独立名称，改名后刷新缓存', (tester) async {
    final bitmaps = ZoneMapBitmaps();
    Future<BitmapDescriptor> badge(String label) => bitmaps.zoneDeviceBadge(
      count: 0,
      zoneColor: MoxtonColors.accentBright,
      selected: false,
      ratio: 2,
      textScaler: const TextScaler.linear(1.3),
      zoneLabel: label,
    );
    final first = await tester.runAsync(() => badge('North paddock'));
    final other = await tester.runAsync(() => badge('West'));
    expect(first, isNotNull);
    expect(first, isNot(same(other)));
    expect(await tester.runAsync(() => badge('North paddock')), same(first));
  });
  testWidgets('全屏地址联想与详情共享会话，坐标不发网络请求', (tester) async {
    final calls = <Uri>[];
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope),
      scale: 1.3,
      repositoryFactory: CachedZonesRepository.new,
      transport: MockClient((request) async {
        final uri = request.url;
        calls.add(uri);
        if (uri.path.endsWith('address-autocomplete')) {
          return http.Response(
            '{"configured":true,"suggestions":[{"description":"Sydney NSW","place_id":"abc"}]}',
            200,
          );
        }
        return http.Response('{"latitude":-33.86,"longitude":151.2}', 200);
      }),
    );
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '-34.512, 148.921');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Go to location'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.enterText(find.byType(TextField), 'Syd');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sydney NSW'));
    await tester.pumpAndSettle();
    expect(calls.map((u) => u.path), [
      '/api/v1/system/address-autocomplete',
      '/api/v1/system/address-details',
    ]);
    expect(calls.last.queryParameters['place_id'], 'abc');
    expect(calls.first.queryParameters['session_token'], isNotEmpty);
    expect(
      calls.last.queryParameters['session_token'],
      calls.first.queryParameters['session_token'],
    );
    expect(find.byType(TextField), findsNothing);
  });
  testWidgets('未确认牧场位置时，全屏地图以澳大利亚全境为初始视野', (tester) async {
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope),
      online: true,
      configured: true,
      repositoryFactory: CachedZonesRepository.new,
    );
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.initialCameraPosition.target, const LatLng(-25.2744, 133.7751));
    expect(map.initialCameraPosition.zoom, 4);
  });
  testWidgets('地图收起期间恢复联网仍刷新分区，展开和重复在线通知不重复请求', (tester) async {
    final network = StreamController<bool>()..add(false);
    addTearDown(network.close);
    late CachedZonesRepository repo;
    await mount(
      tester,
      RanchHomePage(scope: scope, onScan: () {}),
      connectivity: network.stream,
      repositoryFactory: (db, client) =>
          repo = CachedZonesRepository(db, client),
    );
    await tester.tap(find.byTooltip('Collapse map'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsNothing);
    expect(repo.refreshes, isEmpty);
    network.add(true);
    await tester.pumpAndSettle();
    expect(repo.refreshes, [scope]);

    await tester.tap(find.textContaining('Show map'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsOneWidget);
    network.add(true);
    await tester.pumpAndSettle();
    expect(repo.refreshes, [scope]);
    network.add(false);
    await tester.pumpAndSettle();
    network.add(true);
    await tester.pumpAndSettle();
    expect(repo.refreshes, [scope, scope]);
  });

  testWidgets('缺Key且在线时不构造GoogleMap，显示缓存轮廓和解释', (tester) async {
    await mount(
      tester,
      Scaffold(
        body: RanchMapCard(scope: scope, zones: [cachedZone()]),
      ),
      online: true,
    );
    expect(find.byType(GoogleMap), findsNothing);
    expect(find.byType(RanchOfflineOutline), findsOneWidget);
    final outline = tester.widget<RanchOfflineOutline>(
      find.byType(RanchOfflineOutline),
    );
    expect(outline.deviceCounts, isEmpty);
    expect(outline.zoneNames['zone-a'], 'North paddock');
    expect(find.bySemanticsLabel(RegExp('North paddock')), findsWidgets);
    expect(find.text('Satellite map unavailable'), findsOneWidget);
    expect(
      find.text('Offline outlines, not satellite imagery'),
      findsOneWidget,
    );
  });
  testWidgets('首页可一步进入全屏地图，分区详情直接进入编辑而不经过列表', (tester) async {
    await mount(
      tester,
      RanchHomePage(scope: scope, onScan: () {}),
      online: true,
      repositoryFactory: (db, client) => CachedZonesRepository(db, client),
      seed: (db) async {
        await db.customStatement(
          'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,2,0)',
          [
            scope.userId,
            scope.ranchId,
            'zone-a',
            'North paddock',
            jsonEncode(boundary),
          ],
        );
      },
    );
    await tester.tap(find.byTooltip('Expand map'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapWorkspacePage), findsOneWidget);
    await tester.tap(find.text('North paddock'));
    await tester.pumpAndSettle();
    expect(find.textContaining('devices ·'), findsOneWidget);
    await tester.tap(find.text('Edit zone'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchZoneEditorPage), findsOneWidget);
    expect(find.byType(RanchZoneManagementPage), findsNothing);
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('全屏快速建区在390宽和$scale倍文字仍可填写保存', (tester) async {
      await mount(
        tester,
        const RanchZoneEditorPage(scope: scope),
        online: true,
        scale: scale,
      );
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField), 'North paddock');
      await tester.pumpAndSettle();
      expect(find.text('North paddock'), findsOneWidget);
      await tester.ensureVisible(find.text('Save'));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('草稿恢复失败锁定编辑，重试后完整恢复顶点与版本', (tester) async {
    late FailedOnceDraftRepository repo;
    await mount(
      tester,
      RanchZoneEditorPage(scope: scope, zone: cachedZone()),
      online: true,
      repositoryFactory: (db, client) =>
          repo = FailedOnceDraftRepository(db, client),
    );
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(repo.writes, 0);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'Recovered draft',
    );
    expect(find.textContaining('3'), findsWidgets);
    expect(repo.writes, 0);
  });
  testWidgets('断网时即使已配置Key也不构造原生卫星地图', (tester) async {
    await mount(
      tester,
      Scaffold(
        body: RanchMapCard(scope: scope, zones: [cachedZone()]),
      ),
      configured: true,
    );
    expect(find.byType(GoogleMap), findsNothing);
    expect(find.byType(RanchOfflineOutline), findsOneWidget);
  });
  testWidgets('平台channel缺Key布尔值不会作为字符串或Key暴露', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ranchNetworkSettingsChannel, (call) async {
          calls.add(call.method);
          return false;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ranchNetworkSettingsChannel, null),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await container.read(ranchMapsConfiguredProvider.future), false);
    expect(calls, ['mapsConfigured']);
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets('viewer首页扫码禁用，云同步详情仍可访问', (tester) async {
    var scans = 0;
    await mount(
      tester,
      RanchHomePage(scope: scope, onScan: () => scans++),
      role: RanchRole.viewer,
    );
    final scan = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == 'Scan wool analyzer',
      ),
    );
    expect(scan.onPressed, isNull);
    expect(scans, 0);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == 'Cloud sync and conflicts',
            ),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('Cloud sync and conflicts'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCloudQueuePage), findsOneWidget);
  });
  for (final role in [RanchRole.operator, RanchRole.viewer]) {
    testWidgets('${role.name}不能创建或编辑分区', (tester) async {
      await mount(
        tester,
        const RanchZoneManagementPage(scope: scope),
        role: role,
        online: true,
      );
      expect(find.text('New zone'), findsNothing);
      expect(find.textContaining('Only ranch owners'), findsOneWidget);
    });
  }
  testWidgets('在线缺Key可只填名称，未提交离开要确认并保留隔离草稿', (tester) async {
    final container = await mount(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const RanchZoneEditorPage(scope: scope),
              ),
            ),
            child: const Text('Open editor'),
          ),
        ),
      ),
      online: true,
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, true);
    await tester.enterText(find.byType(TextField), 'Draft north');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Keep your unsubmitted draft?'), findsOneWidget);
    await tester.tap(find.text('Keep and leave'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchZoneEditorPage), findsNothing);
    final repo = container.read(ranchZoneRepositoryProvider);
    expect((await repo.readDraft(scope, null))?.name, 'Draft north');
    expect(
      await repo.readDraft(
        const RanchScope(userId: 'other', ranchId: 'ranch-a'),
        null,
      ),
      isNull,
    );
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Restored the unsubmitted draft'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'Draft north',
    );
  });
  testWidgets('跨端编辑返回 409 时提示版本冲突，保留名称、原始版本和轮廓', (tester) async {
    final zone = cachedZone();
    final container = await mount(
      tester,
      RanchZoneEditorPage(scope: scope, zone: zone),
      online: true,
      repositoryFactory: (db, client) => RanchZoneRepository(
        database: db,
        client: client,
        canManage: (_) => true,
        probe: () async => true,
      ),
      transport: MockClient((request) async {
        expect(request.method, 'PATCH');
        expect(jsonDecode(request.body), {'version': 2, 'name': 'North draft'});
        return http.Response('{"code":"VERSION_CONFLICT"}', 409);
      }),
    );
    await tester.enterText(find.byType(TextField), 'North draft');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your draft is preserved'), findsOneWidget);
    expect(find.text('North draft'), findsOneWidget);
    final repo = container.read(ranchZoneRepositoryProvider);
    final stored = await repo.readDraft(scope, zone.zoneId);
    expect(stored?.name, 'North draft');
    expect(stored?.version, 2);
    expect(stored?.vertices, ZoneGeometry.read(boundary));
    expect(stored?.boundaryEdited, false);
  });

  testWidgets('离线编辑页不能修改名称和保存', (tester) async {
    await mount(
      tester,
      RanchZoneEditorPage(scope: scope, zone: cachedZone()),
      configured: true,
    );
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, false);
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(find.byType(GoogleMap), findsNothing);
  });
  for (final fixture in [
    (const Size(390, 844), 1.0),
    (const Size(1024, 800), 2.0),
  ]) {
    testWidgets('离线地图视觉与文字放大 ${fixture.$1} x${fixture.$2}', (tester) async {
      final capture = GlobalKey();
      await mount(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: RanchMapCard(scope: scope, zones: [cachedZone()]),
          ),
        ),
        size: fixture.$1,
        scale: fixture.$2,
        capture: capture,
      );
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final image =
            await (capture.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory('../../.superpowers/sdd/4b2/map-shots')
          ..createSync(recursive: true);
        await File(
          '${dir.path}/outline-${fixture.$1.width.toInt()}-${fixture.$2}.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    });
  }

  testWidgets('Shots 1465/1911: 首页地图联动手柄平滑缩放，多分区胶囊展开收缩并清空恢复', (tester) async {
    await mount(
      tester,
      RanchHomePage(scope: scope, onScan: () {}),
      online: false,
      scale: 1.3,
      size: const Size(390, 844),
      repositoryFactory: CachedZonesRepository.new,
      seed: (db) async {
        await db.customStatement(
          'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,2,0)',
          [
            scope.userId,
            scope.ranchId,
            'zone-a',
            'North paddock',
            jsonEncode(boundary),
          ],
        );
        await db.customStatement(
          'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,2,0)',
          [
            scope.userId,
            scope.ranchId,
            'zone-b',
            'South paddock',
            jsonEncode(boundary),
          ],
        );
        await db.cacheDevices(scope, [
          {
            'id': 'd1',
            'device_sn': 'WA-001',
            'name': 'Analyzer North',
            'product_type': 'wool_analyzer',
            'zone_id': 'zone-a',
            'status': 'active',
          },
          {
            'id': 'd2',
            'device_sn': 'WA-002',
            'name': 'Analyzer South',
            'product_type': 'wool_analyzer',
            'zone_id': 'zone-b',
            'status': 'active',
          },
        ]);
      },
    );

    // 1. 地图 ↔ 设备面板联动手柄满足 >= 48dp 并同步调整地图高度。
    final handle = find.byType(MoxtonLinkedPanelHandle);
    expect(handle, findsOneWidget);
    expect(tester.getSize(handle).height, greaterThanOrEqualTo(48));
    final restingHeight = tester.getSize(find.byType(RanchMapCard)).height;
    await tester.tap(handle);
    await tester.pumpAndSettle();
    final compactHeight = tester.getSize(find.byType(RanchMapCard)).height;
    expect(compactHeight, lessThan(restingHeight));
    await tester.tap(handle);
    await tester.pumpAndSettle();
    final expandedHeight = tester.getSize(find.byType(RanchMapCard)).height;
    expect(expandedHeight, greaterThan(restingHeight));

    // 2. 多分区胶囊筛选平滑展开并显示清空胶囊，联动过滤设备卡。
    final northTab = find.widgetWithText(MoxtonZoneTab, 'North paddock');
    final southTab = find.widgetWithText(MoxtonZoneTab, 'South paddock');
    final initialNorthWidth = tester.getSize(northTab).width;
    await tester.tap(northTab);
    await tester.pumpAndSettle();
    expect(tester.getSize(northTab).width, greaterThan(initialNorthWidth));
    expect(find.text('Analyzer North'), findsOneWidget);
    expect(find.text('Analyzer South'), findsNothing);

    await tester.ensureVisible(southTab);
    await tester.tap(southTab);
    await tester.pumpAndSettle();
    expect(find.text('Clear · 2'), findsOneWidget);
    expect(find.text('Analyzer North'), findsOneWidget);
    expect(find.text('Analyzer South'), findsOneWidget);

    await tester.ensureVisible(find.text('Clear · 2'));
    await tester.tap(find.text('Clear · 2'));
    await tester.pumpAndSettle();
    expect(find.text('Clear · 2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shots 1465: 全屏地图围场详情抽屉收起后展示顶部概览胶囊并缩放回全览', (tester) async {
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      online: true,
      scale: 1.3,
      repositoryFactory: CachedZonesRepository.new,
      seed: (db) async {
        await db.customStatement(
          'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,2,0)',
          [
            scope.userId,
            scope.ranchId,
            'zone-a',
            'North paddock',
            jsonEncode(boundary),
          ],
        );
      },
    );
    expect(find.byType(MoxtonLinkedMapSheet), findsOneWidget);
    expect(find.textContaining('devices ·'), findsOneWidget);
    await tester.tap(find.byTooltip('Close zone details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('devices ·'), findsNothing);
    expect(find.byType(MoxtonMapStatusToast), findsOneWidget);
    expect(find.text('1 zones · 0 devices'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
