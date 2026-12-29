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
  CachedZonesRepository(
    RanchDatabase db,
    CloudHttpClient client, {
    this.summary = const ZoneMapSummary(
      zones: [],
      devices: [],
      recentTransfers: [],
    ),
    this.mapContext = const ZoneMapContext(),
  }) : super(database: db, client: client, canManage: (_) => true);
  final ZoneMapSummary summary;
  final ZoneMapContext mapContext;
  final refreshes = <RanchScope>[];
  @override
  Future<void> refresh(RanchScope scope) async {
    refreshes.add(scope);
  }

  @override
  Future<ZoneMapSummary> refreshMapSummary(RanchScope scope) async => summary;

  @override
  Future<ZoneMapSummary> loadMapSummary(RanchScope scope) async => summary;

  @override
  Future<ZoneMapContext> loadMapContext(RanchScope scope) async => mapContext;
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
        ranchZoneMapRefreshProvider.overrideWith(
          (ref, s) => const Stream<int>.empty(),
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
  testWidgets('原生标记在滚动时保留停药期红底，结束后复用静态位图', (tester) async {
    await tester.runAsync(() async {
      final renderer = ZoneMapBitmaps();
      Future<BytesMapBitmap> render([ZoneHeadRoll? roll]) async =>
          await renderer.zoneFieldStatusBadge(
                headcount: 145,
                hasWithholding: true,
                deviceCount: 1,
                zoneColor: MoxtonColors.accentBright,
                selected: false,
                ratio: 2,
                textScaler: const TextScaler.linear(1.3),
                zoneLabel: 'South',
                roll: roll,
              )
              as BytesMapBitmap;

      Future<int> redPixels(BytesMapBitmap badge) async {
        final codec = await ui.instantiateImageCodec(badge.byteData);
        final image = (await codec.getNextFrame()).image;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        codec.dispose();
        var count = 0;
        for (var i = 0; i < data!.lengthInBytes; i += 4) {
          if (data.getUint32(i) == 0xD9382EFF) count++;
        }
        return count;
      }

      final stable = await render();
      final frame = await render(const ZoneHeadRoll(0, 145, .5));
      expect(frame.height, greaterThan(stable.height!));
      final red = await redPixels(stable);
      expect(red, greaterThan(100));
      expect(await redPixels(frame), closeTo(red, 50));
      expect(await render(), same(stable));
    });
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
  testWidgets('小屏首页在线展示本牧场天气，离线和空快照不占位', (tester) async {
    final network = StreamController<bool>()..add(true);
    addTearDown(network.close);
    var weatherRequests = 0;
    await mount(
      tester,
      RanchHomePage(scope: scope, onScan: () {}),
      size: const Size(360, 520),
      scale: 1.3,
      connectivity: network.stream,
      repositoryFactory: CachedZonesRepository.new,
      transport: MockClient((request) async {
        if (!request.url.path.endsWith('/weather')) {
          return http.Response('[]', 200);
        }
        expect(request.url.path, '/api/v1/ranches/ranch-a/weather');
        weatherRequests++;
        return http.Response(
          jsonEncode({
            'available': true,
            'current': weatherRequests == 1
                ? {'temperature_c': 23, 'condition_code': 'CLEAR'}
                : {},
          }),
          200,
        );
      }),
    );
    expect(find.byType(MoxtonWeatherPillBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    network.add(false);
    await tester.pumpAndSettle();
    expect(find.byType(RanchWeatherPillSection), findsNothing);
    network.add(true);
    await tester.pumpAndSettle();
    expect(weatherRequests, 2);
    expect(find.byType(MoxtonWeatherPillBar), findsNothing);
    expect(tester.takeException(), isNull);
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
    expect(find.textContaining('Devices: '), findsOneWidget);
    await tester.tap(find.text('Edit paddock'));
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
            widget is IconButton && widget.tooltip == 'Scan wool analyser',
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
      expect(find.text('New paddock'), findsNothing);
      expect(find.textContaining('Only farm owners'), findsOneWidget);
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

  testWidgets('Shots 1465: 全屏地图详情收起后只保留分区计数并缩放回全览', (tester) async {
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
    expect(find.textContaining('Devices: '), findsOneWidget);
    await tester.tap(find.byTooltip('Close paddock details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Devices: '), findsNothing);
    expect(find.byType(MoxtonMapStatusToast), findsNothing);
    expect(find.text('All paddocks (1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('V2.1 图层着色支持分区色、业务线归属与 5 档放牧密度热力', () {
    final zoneA = cachedZone();
    final zoneB = LocalZone(
      accountId: scope.userId,
      ranchId: scope.ranchId,
      zoneId: 'zone-b',
      name: 'South paddock',
      boundaryGeoJson: jsonEncode(boundary),
      version: 1,
      updatedAt: DateTime.utc(2026),
    );
    final zoneC = LocalZone(
      accountId: scope.userId,
      ranchId: scope.ranchId,
      zoneId: 'zone-c',
      name: 'East paddock',
      boundaryGeoJson: null,
      version: 1,
      updatedAt: DateTime.utc(2026),
    );
    final zones = [zoneA, zoneB, zoneC];
    final boundaries = {
      'zone-a': ZoneGeometry.read(zoneA.boundaryGeoJson)!,
      'zone-b': ZoneGeometry.read(zoneB.boundaryGeoJson)!,
    };
    final summary = ZoneMapSummary(
      zones: [
        const ZoneMapZoneSummary(
          id: 'zone-a',
          name: 'North paddock',
          areaHa: 10,
          totalHead: 120,
          totalDse: 240,
          dsePerHa: 24.0,
          flocks: [],
        ),
        const ZoneMapZoneSummary(
          id: 'zone-b',
          name: 'South paddock',
          areaHa: 10,
          totalHead: 40,
          totalDse: 50,
          dsePerHa: 5.0,
          flocks: [],
        ),
      ],
      devices: const [],
      recentTransfers: const [],
    );
    const ctx = ZoneMapContext(
      zoneEnterpriseIds: {'zone-a': 'ent-sheep', 'zone-b': 'ent-cattle'},
      enterpriseCategories: {'ent-sheep': 'SHEEP', 'ent-cattle': 'CATTLE'},
    );

    final entColors = computeRanchZoneColors(
      mode: RanchMapLayerMode.enterprise,
      zones: zones,
      boundaries: boundaries,
      summary: summary,
      context: ctx,
    );
    expect(entColors['zone-a'], const Color(0xFFF39A50));
    expect(entColors['zone-b'], const Color(0xFFE05A47));
    expect(entColors['zone-c'], const Color(0xFF8C8984));

    final heatColors = computeRanchZoneColors(
      mode: RanchMapLayerMode.stocking,
      zones: zones,
      boundaries: boundaries,
      summary: summary,
      context: ctx,
    );
    expect(heatColors['zone-a'], const Color(0xFFEF4444));
    expect(heatColors['zone-b'], const Color(0xFF4ADE80));
    expect(heatColors['zone-c'], const Color(0xFF8C8984));
  });

  test('72h 静态箭头过滤无效起点，分段加深并保留轮廓', () {
    final north = ZoneGeometry.read(boundary)!;
    final south = [
      const ZoneVertex(150.05, -30.05),
      const ZoneVertex(150.07, -30.05),
      const ZoneVertex(150.07, -30.07),
      const ZoneVertex(150.05, -30.07),
    ];
    final polylines = buildTransferPolylines(
      transfers: [
        ZoneMapTransferSummary(
          id: 'tr-1',
          fromZoneId: 'zone-a',
          toZoneId: 'zone-b',
          flockId: 'flock-1',
          flockName: 'Merino Ewes',
          headcountDelta: 65,
          sourceRefType: 'MANUAL',
          eventDate: DateTime.utc(2026, 12, 24),
          createdAt: DateTime.utc(2026, 12, 24, 9),
        ),
        ZoneMapTransferSummary(
          id: 'tr-ignored',
          fromZoneId: null,
          toZoneId: 'zone-b',
          flockId: 'flock-1',
          flockName: 'Merino Ewes',
          headcountDelta: 20,
          sourceRefType: 'MANUAL',
          eventDate: DateTime.utc(2026, 12, 24),
          createdAt: DateTime.utc(2026, 12, 24, 10),
        ),
      ],
      boundaries: {'zone-a': north, 'zone-b': south},
    );

    expect(polylines, hasLength(6));
    final start = polylines.firstWhere(
      (p) => p.polylineId.value == 'transfer-line-tr-1',
    );
    final arrow = polylines.firstWhere(
      (p) => p.polylineId.value == 'transfer-arrow-tr-1',
    );
    expect(polylines.every((line) => line.patterns.isEmpty), isTrue);
    expect(start.color, isNot(arrow.color));
    expect(arrow.points, hasLength(3));
  });

  testWidgets('V2.1 全屏地图支持图层切换与 72h 开关，点击分区弹出含畜群/停药期/待办任务与一键动作的现场摘要抽屉并支持转场入队', (
    tester,
  ) async {
    final southBoundary = ZoneGeometry.polygon([
      const ZoneVertex(150.04, -30.04),
      const ZoneVertex(150.06, -30.04),
      const ZoneVertex(150.06, -30.06),
      const ZoneVertex(150.04, -30.06),
    ]);
    final v2Summary = ZoneMapSummary(
      zones: [
        ZoneMapZoneSummary(
          id: 'zone-a',
          name: 'North paddock',
          areaHa: 18.5,
          totalHead: 145,
          totalDse: 290,
          dsePerHa: 15.7,
          flocks: [
            ZoneMapFlockSummary(
              id: 'flock-1',
              name: 'Merino Ewes',
              quantity: 145,
              dsePerHead: 2.0,
              inWithholding: true,
              withholdingUntil: DateTime.utc(2026, 12, 31),
            ),
          ],
        ),
        const ZoneMapZoneSummary(
          id: 'zone-b',
          name: 'South paddock',
          areaHa: 12.0,
          totalHead: 0,
          totalDse: 0,
          dsePerHa: 0,
          flocks: [],
        ),
      ],
      devices: const [
        ZoneMapDeviceSummary(
          id: 'dev-1',
          name: 'Counter A',
          productType: 'ai_camera',
          status: 'active',
          zoneId: 'zone-a',
          online: true,
        ),
      ],
      recentTransfers: [
        ZoneMapTransferSummary(
          id: 'tr-72',
          fromZoneId: 'zone-b',
          toZoneId: 'zone-a',
          flockId: 'flock-1',
          flockName: 'Merino Ewes',
          headcountDelta: 145,
          sourceRefType: 'MANUAL',
          eventDate: DateTime.utc(2026, 12, 24),
          createdAt: DateTime.utc(2026, 12, 24, 12),
        ),
      ],
    );
    const v2Context = ZoneMapContext(
      zoneEnterpriseIds: {'zone-a': 'ent-1'},
      enterpriseCategories: {'ent-1': 'SHEEP'},
      pendingTasksByZone: {'zone-a': 2},
      pendingTasksByFlock: {'flock-1': 1},
    );

    final container = await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      online: false,
      scale: 1.3,
      role: RanchRole.owner,
      repositoryFactory: (db, client) => CachedZonesRepository(
        db,
        client,
        summary: v2Summary,
        mapContext: v2Context,
      ),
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
            jsonEncode(southBoundary),
          ],
        );
      },
    );

    expect(find.byKey(const ValueKey('map-layer-zone')), findsNothing);
    expect(find.byKey(const ValueKey('map-layers-active')), findsNothing);
    expect(find.text('All paddocks (2)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-layers-btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-layer-zone')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-layer-enterprise')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-layer-stocking')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-transfers-toggle')), findsOneWidget);

    final stockingPill = find.byKey(const ValueKey('map-layer-stocking'));
    await tester.ensureVisible(stockingPill);
    await tester.tap(stockingPill);
    await tester.pumpAndSettle();
    expect(
      container.read(ranchMapViewProvider(scope)).layerMode,
      RanchMapLayerMode.stocking,
    );

    final transfersPill = find.byKey(const ValueKey('map-transfers-toggle'));
    await tester.ensureVisible(transfersPill);
    await tester.tap(transfersPill);
    await tester.pumpAndSettle();
    expect(container.read(ranchMapViewProvider(scope)).showTransfers, true);
    Navigator.of(tester.element(transfersPill)).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-layers-active')), findsOneWidget);

    // 2. 现场作业摘要抽屉展示面积、设备数、待办任务数、畜群头数与停药期到期日。
    expect(find.textContaining('18.50'), findsOneWidget);
    expect(find.textContaining('Devices: 1'), findsOneWidget);
    expect(find.text('3 open tasks'), findsOneWidget);
    expect(find.text('Merino Ewes'), findsOneWidget);
    expect(find.text('145 hd'), findsOneWidget);
    expect(find.textContaining('31/12/2026'), findsOneWidget);

    // 3. 高频一键动作按钮全部可见（管理员可见「编辑围栏」）。
    expect(
      find.byKey(const ValueKey('map-action-transfer-btn')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('map-action-apply-btn')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('map-action-edit-zone-btn')),
      findsOneWidget,
    );

    // 4. 点击「畜群转场」并确认提交，将 TRANSFER 异动写入离线队列。
    await tester.ensureVisible(
      find.byKey(const ValueKey('map-action-transfer-btn')),
    );
    await tester.tap(find.byKey(const ValueKey('map-action-transfer-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-transfer-confirm-btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
    final outline = tester.widget<RanchOfflineOutline>(
      find.byType(RanchOfflineOutline),
    );
    expect(outline.rolls['zone-a']?.delta, -145);
    expect(outline.rolls['zone-b']?.delta, 145);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-transfers-pending')), findsOneWidget);
    final landed = tester.widget<RanchOfflineOutline>(
      find.byType(RanchOfflineOutline),
    );
    expect(landed.zoneSummaries['zone-b']!.flocks.single.inWithholding, isTrue);
    expect(landed.zoneSummaries['zone-a']!.totalHead, 0);

    final db = container.read(ranchDatabaseProvider);
    final history = await db.fieldMutationHistory(scope);
    expect(history, hasLength(1));
    final payload = jsonDecode(history.single.payloadJson) as Map;
    expect(payload['event_type'], 'TRANSFER');
    expect(payload['from_zone_id'], 'zone-a');
    expect(payload['to_zone_id'], 'zone-b');
    expect(payload['headcount_delta'], 0);
    expect(
      tester
          .widget<RanchOfflineOutline>(find.byType(RanchOfflineOutline))
          .rolls,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('V2.1 非管理员（operator）在分区摘要抽屉可见转场与施用，隐藏编辑围栏，且离线 1.3x 零溢出', (
    tester,
  ) async {
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      online: false,
      scale: 1.3,
      role: RanchRole.operator,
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
    expect(
      find.byKey(const ValueKey('map-action-transfer-btn')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('map-action-apply-btn')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('map-action-edit-zone-btn')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
