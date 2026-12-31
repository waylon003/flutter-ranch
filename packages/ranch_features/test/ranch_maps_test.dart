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
  Future<ZoneMapSummary> readCachedMapSummary(RanchScope scope) async =>
      summary;
  @override
  Future<ZoneMapContext> readCachedMapContext(RanchScope scope) async =>
      mapContext;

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
              effectivePerms: defaultRanchPermissions(role),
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

  testWidgets('401 横幅可点击，重登只预填当前账号邮箱并聚焦密码', (tester) async {
    final container = await mount(
      tester,
      Scaffold(
        body: RanchMapCard(scope: scope, zones: [cachedZone()], height: 176),
      ),
      online: true,
      scale: 1.3,
      transport: MockClient((_) async => http.Response('{}', 401)),
    );
    container.read(ranchUserProvider.notifier).state = {
      'id': scope.userId,
      'email': 'field@example.org',
    };
    final login = find.byKey(const ValueKey('map-login'));
    expect(tester.getSize(login).height, greaterThanOrEqualTo(48));
    await tester.tap(login);
    await tester.pumpAndSettle();
    expect(find.text('field@example.org'), findsOneWidget);
    expect(
      tester
          .widgetList<EditableText>(find.byType(EditableText))
          .any((e) => e.obscureText && e.focusNode.hasFocus),
      isTrue,
    );
    await tester.enterText(
      find.byType(EditableText).first,
      'other@example.org',
    );
    expect(find.text('other@example.org'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
  });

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
    expect(find.byType(MoxtonWeatherCompactChip), findsOneWidget);
    expect(find.byType(MoxtonWeatherPillBar), findsNothing);
    expect(tester.takeException(), isNull);
    network.add(false);
    await tester.pumpAndSettle();
    expect(find.byType(RanchWeatherTopAction), findsNothing);
    network.add(true);
    await tester.pumpAndSettle();
    expect(weatherRequests, 2);
    expect(find.byType(MoxtonWeatherCompactChip), findsNothing);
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
    await tester.tap(find.byType(MoxtonLinkedPanelHandle));
    await tester.pumpAndSettle();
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
  testWidgets('离线时全屏切换土地用途，返回紧凑首页仍保留配色和图例', (tester) async {
    await mount(
      tester,
      Scaffold(
        body: Padding(
          padding: MoxtonSpacing.pageSides,
          child: RanchMapCard(scope: scope, zones: [cachedZone()], height: 152),
        ),
      ),
      size: const Size(360, 800),
      scale: 1.3,
      repositoryFactory: (db, client) => CachedZonesRepository(
        db,
        client,
        mapContext: const ZoneMapContext(zoneLandUses: {'zone-a': 'CROP'}),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('home-map-fullscreen-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-layers-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-layer-landUse')));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byKey(const ValueKey('map-layer-landUse'))),
    ).pop();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final legend = find.byKey(const ValueKey('map-land-use-legend'));
    final outline = find.byType(RanchOfflineOutline);
    expect(find.byType(RanchMapCard), findsOneWidget);
    expect(
      find.text('Offline outlines, not satellite imagery'),
      findsOneWidget,
    );
    expect(find.text('Crop'), findsOneWidget);
    expect(find.text('Not set'), findsNothing);
    expect(tester.widget<RanchOfflineOutline>(outline).zoneColors, const {
      'zone-a': Color(0xFFE8B838),
    });
    expect(
      tester.getBottomLeft(legend).dy,
      lessThanOrEqualTo(tester.getTopLeft(outline).dy),
    );
    expect(tester.takeException(), isNull);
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
    await tester.tap(find.byKey(const ValueKey('map-search-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-search-zone-zone-a')));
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
  testWidgets('viewer首页扫码禁用，离线全局同步悬浮胶囊可打开队列详情', (tester) async {
    var scans = 0;
    await mount(
      tester,
      Stack(
        children: [
          RanchHomePage(scope: scope, onScan: () => scans++),
          const PositionedDirectional(
            start: MoxtonSpacing.page,
            bottom: MoxtonSpacing.tight,
            child: RanchSyncQueuePill(scope: scope, padding: EdgeInsets.zero),
          ),
        ],
      ),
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
    final syncPill = find.byKey(const ValueKey('global-sync-queue-pill'));
    expect(syncPill, findsOneWidget);
    await tester.tap(syncPill);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open full queue'));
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

    // 1. 地图 ↔ 设备面板联动手柄满足 >= 48dp，点击按「展开/平衡 -> 紧凑 -> 折叠 -> 展开」循环，且支持上滑折叠。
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
    expect(find.byType(RanchMapCard), findsNothing);
    expect(find.textContaining('Show map'), findsOneWidget);
    await tester.tap(find.textContaining('Show map'));
    await tester.pumpAndSettle();
    final expandedHeight = tester.getSize(find.byType(RanchMapCard)).height;
    expect(expandedHeight, greaterThan(restingHeight));

    // 上滑手柄到底直接触发折叠，再点展开条恢复。
    await tester.fling(handle, const Offset(0, -260), 1200);
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsNothing);
    await tester.tap(find.textContaining('Show map'));
    await tester.pumpAndSettle();
    expect(find.byType(RanchMapCard), findsOneWidget);

    // 2. 分区胶囊采用单选切换：选北区聚焦北区，再点南区直接切至南区，再点南区或全部分区恢复全部，不出现「Clear · 2」。
    final northTab = find.widgetWithText(MoxtonZoneTab, 'North paddock');
    final southTab = find.widgetWithText(MoxtonZoneTab, 'South paddock');
    await tester.tap(northTab);
    await tester.pumpAndSettle();
    expect(find.text('Analyzer North'), findsOneWidget);
    expect(find.text('Analyzer South'), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    await tester.ensureVisible(southTab);
    await tester.tap(southTab);
    await tester.pumpAndSettle();
    expect(find.text('Clear · 2'), findsNothing);
    expect(find.text('Analyzer North'), findsNothing);
    expect(find.text('Analyzer South'), findsOneWidget);

    await tester.ensureVisible(southTab);
    await tester.tap(southTab);
    await tester.pumpAndSettle();
    expect(find.text('Analyzer North'), findsOneWidget);
    expect(find.text('Analyzer South'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shots 1465: 全屏地图精简顶栏，关闭详情仅收起抽屉不保留多余芯片栏', (tester) async {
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
    expect(find.byType(MoxtonMapTitle), findsNothing);
    expect(find.byType(MoxtonZoneTab), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.byKey(const ValueKey('map-search-bar')), findsOneWidget);
    expect(find.byType(MoxtonLinkedMapSheet), findsOneWidget);
    expect(find.textContaining('Devices: '), findsOneWidget);
    await tester.tap(find.byTooltip('Close paddock details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Devices: '), findsNothing);
    expect(find.byType(MoxtonMapStatusToast), findsNothing);
    expect(find.text('All paddocks (1)'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('土地用途沿用 Web 五色，缺失或无法识别的用途使用未设置色', () {
    const uses = ['PASTURE', 'CROP', 'FODDER', 'YARD', 'OTHER', 'UNKNOWN'];
    final colors = computeRanchZoneColors(
      mode: RanchMapLayerMode.landUse,
      zones: [
        for (final use in uses) cachedZone().copyWith(zoneId: use),
        cachedZone(),
      ],
      boundaries: const {},
      context: ZoneMapContext(zoneLandUses: {for (final use in uses) use: use}),
    );
    expect(colors, const {
      'PASTURE': Color(0xFF3FB97A),
      'CROP': Color(0xFFE8B838),
      'FODDER': Color(0xFF79C753),
      'YARD': Color(0xFF7E8B99),
      'OTHER': Color(0xFF9E86D8),
      'UNKNOWN': Color(0xFF8C8984),
      'zone-a': Color(0xFF8C8984),
    });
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
      zoneLandUses: {'zone-a': 'FODDER'},
      zoneEnterpriseIds: {'zone-a': 'ent-1'},
      enterpriseCategories: {'ent-1': 'SHEEP'},
    );

    final container = await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      online: false,
      transport: MockClient((_) async => throw http.ClientException('offline')),
      scale: 1.3,
      role: RanchRole.owner,
      repositoryFactory: (db, client) => CachedZonesRepository(
        db,
        client,
        summary: v2Summary,
        mapContext: v2Context,
      ),
      seed: (db) async {
        await db.saveTasks(scope, [
          for (var i = 0; i < 3; i++)
            {
              'id': 't$i',
              'ranch_id': scope.ranchId,
              'title': 'Inspect $i',
              'version': 1,
              'target_type': i < 2 ? 'ZONE' : 'FLOCK',
              'target_id': i < 2 ? 'zone-a' : 'flock-1',
              'status': 'TODO',
            },
        ]);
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
    expect(find.byType(MoxtonZoneTab), findsNothing);
    expect(find.byKey(const ValueKey('map-search-bar')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-layers-btn')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<MoxtonZoneTab>(find.byType(MoxtonZoneTab))
          .map((tab) => tab.label),
      ['Paddocks', 'Enterprise', 'Land use', 'Stocking'],
    );
    expect(find.byKey(const ValueKey('map-transfers-toggle')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('map-layer-landUse')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<RanchOfflineOutline>(find.byType(RanchOfflineOutline))
          .zoneColors,
      const {'zone-a': Color(0xFF79C753), 'zone-b': Color(0xFF8C8984)},
    );
    final legend = find.byKey(const ValueKey('map-land-use-legend'));
    expect(
      tester
          .widgetList<Text>(
            find.descendant(of: legend, matching: find.byType(Text)),
          )
          .map((text) => text.data),
      ['Pasture', 'Crop', 'Fodder', 'Yard', 'Other', 'Not set'],
    );

    final stockingPill = find.byKey(const ValueKey('map-layer-stocking'));
    await tester.ensureVisible(stockingPill);
    await tester.tap(stockingPill);
    await tester.pumpAndSettle();
    expect(
      container.read(ranchMapViewProvider(scope)).layerMode,
      RanchMapLayerMode.stocking,
    );
    expect(legend, findsNothing);

    final transfersPill = find.byKey(const ValueKey('map-transfers-toggle'));
    await tester.ensureVisible(transfersPill);
    await tester.tap(transfersPill);
    await tester.pumpAndSettle();
    expect(container.read(ranchMapViewProvider(scope)).showTransfers, true);
    Navigator.of(tester.element(transfersPill)).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-layers-active')), findsOneWidget);

    // 2. 现场作业摘要抽屉展示面积、设备数、待办任务数、畜群头数、停药期到期日与分区设备。
    expect(find.textContaining('18.50'), findsOneWidget);
    expect(find.textContaining('Devices: 1'), findsOneWidget);
    expect(find.text('3 open tasks'), findsOneWidget);
    expect(find.text('Merino Ewes'), findsOneWidget);
    expect(find.text('145 hd'), findsOneWidget);
    expect(find.textContaining('31/12/2026'), findsOneWidget);
    expect(find.byKey(const ValueKey('map-zone-device-dev-1')), findsOneWidget);
    expect(find.text('Counter A'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);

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

    // 4. 点击「畜群转场」，展示红色停药期提醒并确认提交，将 TRANSFER 异动写入离线队列。
    await tester.ensureVisible(
      find.byKey(const ValueKey('map-action-transfer-btn')),
    );
    await tester.tap(find.byKey(const ValueKey('map-action-transfer-btn')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('map-transfer-whp-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('31/12/2026'), findsWidgets);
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
    expect(find.text('Saved locally; will sync when online'), findsOneWidget);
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

  for (final online in [false, true]) {
    testWidgets('联网 $online 分区待办排除已完工、他人和其他分区，逾期可跳转本牧场任务中心', (tester) async {
      final records = [
        for (final id in ['overdue', 'other', 'closed', 'south'])
          {
            'id': id,
            'title': id,
            'version': 1,
            'ranch_id': scope.ranchId,
            'target_type': 'ZONE',
            'target_id': id == 'south' ? 'zone-b' : 'zone-a',
            'status': id == 'closed' ? 'DONE' : 'IN_PROGRESS',
            'assignee_user_id': id == 'other' ? 'another' : scope.userId,
            'planned_date': '2000-01-01',
          },
      ];
      await mount(
        tester,
        const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
        role: RanchRole.operator,
        online: online,
        scale: 1.3,
        repositoryFactory: (db, client) => CachedZonesRepository(db, client),
        seed: (db) async {
          await db.into(db.localZones).insert(cachedZone());
          if (!online) await db.saveTasks(scope, records);
        },
        transport: MockClient(
          (req) async => http.Response(
            jsonEncode(req.url.path.endsWith('/tasks') ? records : []),
            200,
          ),
        ),
      );
      final badge = find.byKey(const ValueKey('map-zone-pending-tasks-badge'));
      expect(find.text('1 open · 1 overdue'), findsOneWidget);
      expect(
        tester
            .widget<MoxtonStatusBadge>(
              find.descendant(
                of: badge,
                matching: find.byType(MoxtonStatusBadge),
              ),
            )
            .color,
        MoxtonColors.error,
      );
      expect(tester.getSize(badge).height, greaterThanOrEqualTo(48));
      expect(find.byKey(const ValueKey('map-zone-create-task')), findsNothing);
      await tester.tap(badge);
      await tester.pumpAndSettle();
      expect(
        tester.widget<FarmTasksPage>(find.byType(FarmTasksPage)).scope,
        scope,
      );
      expect(find.text('overdue'), findsOneWidget);
      expect(find.text('other'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('任务管理员从空分区预填新任务，校验标题并保存后更新待办', (tester) async {
    final posts = <Map<String, dynamic>>[];
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      scale: 1.3,
      online: true,
      size: const Size(360, 800),
      repositoryFactory: (db, client) => CachedZonesRepository(db, client),
      seed: (db) async {
        await db.into(db.localZones).insert(cachedZone());
      },
      transport: MockClient((req) async {
        if (req.method == 'GET') return http.Response('[]', 200);
        expect(req.method, 'POST');
        expect(req.url.path, '/api/v1/ranches/ranch-a/tasks');
        posts.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            ...posts.last,
            'id': 'created',
            'ranch_id': scope.ranchId,
            'version': 1,
            'status': 'TODO',
          }),
          201,
        );
      }),
    );
    await tester.tap(find.byKey(const ValueKey('map-zone-create-task')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(MoxtonSheetStackSurface),
        matching: find.text('North paddock'),
      ),
      findsOneWidget,
    );
    final submit = find.byKey(const ValueKey('map-zone-task-submit'));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(posts, isEmpty);
    expect(find.text('Enter a task title'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('map-zone-task-title')),
      '  Fix gate ',
    );
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(posts.single['title'], 'Fix gate');
    expect(posts.single['target_type'], 'ZONE');
    expect(posts.single['target_id'], 'zone-a');
    expect(
      find.byKey(const ValueKey('map-zone-pending-tasks-badge')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('分区新建任务离线保留标题，权限撤销后关闭入口', (tester) async {
    final container = await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      scale: 1.3,
      size: const Size(360, 640),
      repositoryFactory: (db, client) => CachedZonesRepository(db, client),
      seed: (db) async {
        await db.into(db.localZones).insert(cachedZone());
      },
      transport: MockClient(
        (request) async => throw http.ClientException('offline'),
      ),
    );
    final create = find.byKey(const ValueKey('map-zone-create-task'));
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('map-zone-task-title')),
      'Repair gate',
    );
    final submit = find.byKey(const ValueKey('map-zone-task-submit'));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Repair gate'), findsOneWidget);
    expect(find.text('This action requires internet access'), findsOneWidget);
    expect(
      await container.read(ranchDatabaseProvider).cachedTasks(scope),
      isEmpty,
    );
    container.read(ranchMembershipsProvider.notifier).state = [
      RanchMembership(
        ranch: {'id': scope.ranchId, 'name': 'Moxton station'},
        role: RanchRole.owner,
        effectivePerms: const {
          'task': {'level': 'none'},
        },
      ),
    ];
    await tester.pumpAndSettle();
    expect(create, findsNothing);
    expect(submit, findsNothing);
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
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('map-action-transfer-btn')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.byKey(const ValueKey('map-zone-pending-tasks-badge')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('map-action-apply-btn')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('map-action-edit-zone-btn')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('对齐 Web 地图交互：极简顶栏、topChrome 收缩、点击地图先收搜索再关卡片、全景聚焦清选中态', (
    tester,
  ) async {
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      online: true,
      configured: true,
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

    // 顶栏极简：无静态标题、无手动刷新按钮、无横向分区标签栏。
    expect(find.byType(MoxtonMapTitle), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.byType(MoxtonZoneTab), findsNothing);
    expect(find.byKey(const ValueKey('map-search-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-layers-btn')), findsOneWidget);

    // GoogleMap.padding.top 降到约 72（不含已移除的第二行标签栏），并绑定 onTap。
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.padding.top, closeTo(72, 1));
    expect(map.onTap, isNotNull);

    // 展开顶部原地搜索后，第一次点击地图仅收起搜索，保留底部详情卡片。
    await tester.tap(find.byKey(const ValueKey('map-search-bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-inline-search-bar')), findsOneWidget);
    expect(find.byType(MoxtonSheetStackSurface), findsNothing);

    map.onTap!(const LatLng(-30.01, 150.01));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-inline-search-bar')), findsNothing);
    expect(find.textContaining('Devices: '), findsOneWidget);

    // 再次点击地图仅关闭底部详情卡片。
    map.onTap!(const LatLng(-30.01, 150.01));
    await tester.pumpAndSettle();
    expect(find.textContaining('Devices: '), findsNothing);

    // 通过原地搜索重新打开分区，再点右下角全景聚焦按钮清除选中态并回归全览。
    await tester.tap(find.byKey(const ValueKey('map-search-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-search-zone-zone-a')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Devices: '), findsOneWidget);

    expect(find.byKey(const ValueKey('map-fit-all-btn')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-fit-all-btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Devices: '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶部原地搜索：畜群无业务编号不泄露 UUID，按分区/畜群/设备类型区分跳转并高亮滚动', (tester) async {
    final southBoundary = ZoneGeometry.polygon([
      const ZoneVertex(150.04, -30.04),
      const ZoneVertex(150.06, -30.04),
      const ZoneVertex(150.06, -30.06),
      const ZoneVertex(150.04, -30.06),
    ]);
    final summary = ZoneMapSummary(
      zones: [
        ZoneMapZoneSummary(
          id: 'zone-a',
          name: 'North paddock',
          areaHa: 20.0,
          totalHead: 320,
          totalDse: 640,
          dsePerHa: 32.0,
          flocks: [
            const ZoneMapFlockSummary(
              id: 'uuid-no-number-1111',
              name: 'Merino Ewes',
              quantity: 120,
              dsePerHead: 2.0,
              inWithholding: false,
            ),
            const ZoneMapFlockSummary(
              id: 'uuid-with-number-2222',
              name: 'Dorper Rams',
              quantity: 35,
              dsePerHead: 2.0,
              inWithholding: false,
            ),
            const ZoneMapFlockSummary(
              id: 'uuid-filler-3333',
              name: 'Autumn Weaners',
              quantity: 45,
              dsePerHead: 1.5,
              inWithholding: false,
            ),
            const ZoneMapFlockSummary(
              id: 'uuid-filler-4444',
              name: 'Spring Hoggets',
              quantity: 40,
              dsePerHead: 1.5,
              inWithholding: false,
            ),
            const ZoneMapFlockSummary(
              id: 'uuid-target-scroll-5555',
              name: 'Target Lambs',
              quantity: 80,
              dsePerHead: 1.2,
              inWithholding: false,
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
          id: 'dev-online',
          name: 'Counter A',
          productType: 'ai_camera',
          status: 'active',
          zoneId: 'zone-a',
          online: true,
        ),
        ZoneMapDeviceSummary(
          id: 'dev-offline',
          name: 'Analyzer B',
          productType: 'wool_analyzer',
          status: 'active',
          zoneId: 'zone-a',
          online: false,
        ),
      ],
      recentTransfers: const [],
    );

    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope),
      online: false,
      scale: 1.3,
      repositoryFactory: (db, client) =>
          CachedZonesRepository(db, client, summary: summary),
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
        await db.customStatement(
          'INSERT INTO local_flocks (account_id,ranch_id,flock_id,number,name,zone_id,quantity,status,version) VALUES (?,?,?,?,?,?,?, ?,1)',
          [
            scope.userId,
            scope.ranchId,
            'uuid-no-number-1111',
            '',
            'Merino Ewes',
            'zone-a',
            120,
            'active',
          ],
        );
        await db.customStatement(
          'INSERT INTO local_flocks (account_id,ranch_id,flock_id,number,name,zone_id,quantity,status,version) VALUES (?,?,?,?,?,?,?, ?,1)',
          [
            scope.userId,
            scope.ranchId,
            'uuid-with-number-2222',
            'FL-02',
            'Dorper Rams',
            'zone-a',
            35,
            'active',
          ],
        );
      },
    );

    // 1. 展开顶部原地搜索，验证无 showMoxtonSheet 且畜群无业务编号时不泄露 UUID。
    await tester.tap(find.byKey(const ValueKey('map-search-bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-inline-search-bar')), findsOneWidget);
    expect(find.byType(MoxtonSheetStackSurface), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('map-search-input')),
      'Merino',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('map-search-flock-uuid-no-number-1111')),
      findsOneWidget,
    );
    expect(find.text('Merino Ewes'), findsOneWidget);
    expect(find.text('Mob · 120 hd · North paddock'), findsOneWidget);
    expect(find.textContaining('uuid-no-number-1111'), findsNothing);

    // 搜索 UUID 字符串不匹配任何畜群，且点右侧清空按钮可清空。
    await tester.enterText(
      find.byKey(const ValueKey('map-search-input')),
      'uuid-no-number',
    );
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-search-clear-btn')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('map-search-input')))
          .controller
          ?.text,
      isEmpty,
    );

    // 有业务编号的畜群支持按编号搜索与展示。
    await tester.enterText(
      find.byKey(const ValueKey('map-search-input')),
      'FL-02',
    );
    await tester.pumpAndSettle();
    expect(find.text('Dorper Rams · FL-02'), findsOneWidget);

    // 2. 点击畜群条目：收起搜索、打开所属分区卡片并高亮/滚动到对应畜群。
    await tester.enterText(
      find.byKey(const ValueKey('map-search-input')),
      'Target Lambs',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('map-search-flock-uuid-target-scroll-5555')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-inline-search-bar')), findsNothing);
    final highlightedFlock = tester.widget<Container>(
      find.byKey(const ValueKey('map-zone-flock-uuid-target-scroll-5555')),
    );
    final flockDeco = highlightedFlock.decoration! as BoxDecoration;
    expect(flockDeco.color, MoxtonColors.surfaceSelected);
    expect(flockDeco.border!.top.color, MoxtonColors.accentBright);

    // 3. 点击设备条目：收起搜索、打开所属分区卡片并高亮对应设备且显示在线/离线状态点。
    await tester.tap(find.byKey(const ValueKey('map-search-bar')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('map-search-input')),
      'Analyzer B',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('map-search-device-dev-offline')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-inline-search-bar')), findsNothing);

    final highlightedDevice = tester.widget<Container>(
      find.byKey(const ValueKey('map-zone-device-dev-offline')),
    );
    final deviceDeco = highlightedDevice.decoration! as BoxDecoration;
    expect(deviceDeco.color, MoxtonColors.surfaceSelected);
    expect(deviceDeco.border!.top.color, MoxtonColors.accentBright);

    final onlineDot =
        tester
                .widget<Container>(
                  find.byKey(
                    const ValueKey('map-zone-device-status-dev-online'),
                  ),
                )
                .decoration!
            as BoxDecoration;
    final offlineDot =
        tester
                .widget<Container>(
                  find.byKey(
                    const ValueKey('map-zone-device-status-dev-offline'),
                  ),
                )
                .decoration!
            as BoxDecoration;
    expect(onlineDot.color, MoxtonColors.success);
    expect(offlineDot.color, MoxtonColors.textMuted);
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);

    // 4. 点击空分区条目：收起搜索、禁用转场按钮、不渲染 0 项待办徽章与设备列表。
    await tester.tap(find.byKey(const ValueKey('map-search-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-search-zone-zone-b')));
    await tester.pumpAndSettle();
    expect(find.text('South paddock'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('map-zone-pending-tasks-badge')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('map-zone-device-dev-online')),
      findsNothing,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('map-action-transfer-btn')),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('转场弹窗按所选畜群动态显隐红色停药期提醒，拉取失败报错条支持重试', (tester) async {
    final southBoundary = ZoneGeometry.polygon([
      const ZoneVertex(150.04, -30.04),
      const ZoneVertex(150.06, -30.04),
      const ZoneVertex(150.06, -30.06),
      const ZoneVertex(150.04, -30.06),
    ]);
    final summary = ZoneMapSummary(
      zones: [
        ZoneMapZoneSummary(
          id: 'zone-a',
          name: 'North paddock',
          areaHa: 15.0,
          totalHead: 200,
          totalDse: 400,
          dsePerHa: 26.7,
          flocks: [
            ZoneMapFlockSummary(
              id: 'flock-whp',
              name: 'Treated Ewes',
              quantity: 110,
              dsePerHead: 2.0,
              inWithholding: true,
              withholdingUntil: DateTime.utc(2026, 12, 31),
            ),
            const ZoneMapFlockSummary(
              id: 'flock-clean',
              name: 'Clean Wethers',
              quantity: 90,
              dsePerHead: 2.0,
              inWithholding: false,
            ),
          ],
        ),
        const ZoneMapZoneSummary(
          id: 'zone-b',
          name: 'South paddock',
          areaHa: 10.0,
          totalHead: 0,
          totalDse: 0,
          dsePerHa: 0,
          flocks: [],
        ),
      ],
      devices: const [],
      recentTransfers: const [],
    );

    var failFirst = true;
    await mount(
      tester,
      const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'zone-a'),
      online: true,
      scale: 1.3,
      size: const Size(360, 800),
      repositoryFactory: (db, client) => _FailOnceMapRepo(
        db,
        client,
        summary: summary,
        shouldFail: () {
          if (failFirst) {
            failFirst = false;
            return true;
          }
          return false;
        },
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

    // 首次拉取失败时展示报错条及「重试」按钮，点击重试恢复正常。
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);

    // 打开转场弹窗：默认选中处于停药期的畜群，展示醒目红色停药期提醒及截止日期。
    await tester.ensureVisible(
      find.byKey(const ValueKey('map-action-transfer-btn')),
    );
    await tester.tap(find.byKey(const ValueKey('map-action-transfer-btn')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('map-transfer-whp-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('31/12/2026'), findsWidgets);

    // 切换到非停药期畜群后，红色提醒条立即消失。
    await tester.tap(find.text('Treated Ewes (110 hd)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clean Wethers (90 hd)'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('map-transfer-whp-warning')),
      findsNothing,
    );

    // 切回停药期畜群后，红色提醒条重新显示。
    await tester.tap(find.text('Clean Wethers (90 hd)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Treated Ewes (110 hd)'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('map-transfer-whp-warning')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页缩略地图移除刷新按钮和卫星地图文字，多分区概览防标签堆叠并保留边界与进全屏入口', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
          if (call.method == 'create') return Completer<int>().future;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform_views, null),
    );

    final zones = [
      for (var i = 0; i < 6; i++)
        LocalZone(
          accountId: scope.userId,
          ranchId: scope.ranchId,
          zoneId: 'zone-$i',
          name: 'Paddock ${i + 1}',
          boundaryGeoJson: jsonEncode(
            ZoneGeometry.polygon([
              ZoneVertex(150.0 + (i % 3) * 0.02, -30.0 - (i ~/ 3) * 0.02),
              ZoneVertex(150.018 + (i % 3) * 0.02, -30.0 - (i ~/ 3) * 0.02),
              ZoneVertex(150.018 + (i % 3) * 0.02, -30.018 - (i ~/ 3) * 0.02),
              ZoneVertex(150.0 + (i % 3) * 0.02, -30.018 - (i ~/ 3) * 0.02),
            ]),
          ),
          version: 1,
          updatedAt: DateTime.utc(2026),
        ),
    ];

    final selectedZone = ValueNotifier<String?>(null);
    addTearDown(selectedZone.dispose);
    await mount(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: ValueListenableBuilder<String?>(
            valueListenable: selectedZone,
            builder: (context, selectedId, _) => RanchMapCard(
              scope: scope,
              zones: zones,
              selectedZoneId: selectedId,
              height: 192,
            ),
          ),
        ),
      ),
      online: true,
      configured: true,
      scale: 1.3,
      repositoryFactory: CachedZonesRepository.new,
    );

    // 1. 左上角无折叠按钮、无刷新按钮、无「Satellite map」文字标签；右侧单列收拢图层、全览复位与全屏按钮，零重叠且 >= 48dp。
    final strings = await RanchStrings.loadLocale('en');
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.text(strings.text('mapSatellite')), findsNothing);
    expect(find.text('卫星地图'), findsNothing);
    expect(find.byKey(const ValueKey('home-map-collapse-btn')), findsNothing);
    expect(find.byIcon(Icons.expand_less), findsNothing);

    final layersBtn = find.byKey(const ValueKey('home-map-layers-btn'));
    final fitAllBtn = find.byKey(const ValueKey('home-map-fit-all-btn'));
    final fullBtn = find.byKey(const ValueKey('home-map-fullscreen-btn'));
    expect(
      find.byKey(const ValueKey('home-map-right-actions')),
      findsOneWidget,
    );
    expect(layersBtn, findsOneWidget);
    expect(fitAllBtn, findsOneWidget);
    expect(fullBtn, findsOneWidget);
    final layersRect = tester.getRect(layersBtn);
    final fitAllRect = tester.getRect(fitAllBtn);
    final fullRect = tester.getRect(fullBtn);
    expect(layersRect.height, greaterThanOrEqualTo(48));
    expect(fitAllRect.height, greaterThanOrEqualTo(48));
    expect(fullRect.height, greaterThanOrEqualTo(48));
    expect(layersRect.bottom, lessThan(fitAllRect.top));
    expect(fitAllRect.bottom, lessThan(fullRect.top));

    // 2. 6 个分区全部绘制色块边界，但缩略图概览态收起大文字胶囊避免中央堆叠。
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.polygons, hasLength(6));
    expect(map.markers, isEmpty);

    // 3. 选中单个分区时，仅显示该分区的 1 枚聚焦徽标，避免堆叠。
    selectedZone.value = 'zone-0';
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pumpAndSettle();
    final selectedMap = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(selectedMap.polygons, hasLength(6));
    expect(selectedMap.markers, hasLength(1));
    expect(selectedMap.markers.single.infoWindow.title, 'Paddock 1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('紧凑高度地图右侧单一 Column 按钮间距清晰、零重叠且触控区不低于 44dp（全屏保持 48dp）', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
          if (call.method == 'create') return Completer<int>().future;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform_views, null),
    );

    await mount(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: RanchMapCard(scope: scope, zones: [cachedZone()], height: 152),
        ),
      ),
      online: true,
      configured: true,
      scale: 1.3,
      transport: MockClient((request) async {
        if (request.url.path.endsWith('/zones')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'zone-a',
                'ranch_id': scope.ranchId,
                'name': 'North paddock',
                'version': 2,
                'updated_at': '2026-01-01T00:00:00Z',
                'boundary_geojson': boundary,
                'land_use': 'PASTURE',
              },
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('/map-summary')) {
          return http.Response(
            '{"zones":[],"devices":[],"recent_transfers":[]}',
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    final layersRect = tester.getRect(
      find.byKey(const ValueKey('home-map-layers-btn')),
    );
    final fitAllRect = tester.getRect(
      find.byKey(const ValueKey('home-map-fit-all-btn')),
    );
    final fullRect = tester.getRect(
      find.byKey(const ValueKey('home-map-fullscreen-btn')),
    );
    expect(layersRect.shortestSide, greaterThanOrEqualTo(44));
    expect(fitAllRect.shortestSide, greaterThanOrEqualTo(44));
    expect(fullRect.shortestSide, greaterThanOrEqualTo(48));
    expect(fitAllRect.top - layersRect.bottom, greaterThanOrEqualTo(4));
    expect(fullRect.top - fitAllRect.bottom, greaterThanOrEqualTo(4));
    await tester.tap(find.byKey(const ValueKey('home-map-layers-btn')));
    await tester.pumpAndSettle();
    final landUse = find.byKey(const ValueKey('map-layer-landUse'));
    await tester.ensureVisible(landUse);
    await tester.tap(landUse);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(landUse)).pop();
    await tester.pumpAndSettle();
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.polygons.single.strokeColor, const Color(0xFF3FB97A));
    final legend = tester.getRect(
      find.byKey(const ValueKey('map-land-use-legend')),
    );
    expect(legend.right, lessThan(layersRect.left));
    expect(find.text('Not set'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _FailOnceMapRepo extends CachedZonesRepository {
  _FailOnceMapRepo(
    super.db,
    super.client, {
    required super.summary,
    required this.shouldFail,
  });

  final bool Function() shouldFail;

  @override
  Future<void> refresh(RanchScope scope) async {
    if (shouldFail()) {
      throw StateError('transient map failure');
    }
    await super.refresh(scope);
  }
}
