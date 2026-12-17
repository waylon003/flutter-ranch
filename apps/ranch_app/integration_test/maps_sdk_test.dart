import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

/// 仅验证原生地图与本机 Key；分区是测试夹具，不写入账号业务库。
class _MapVerificationRepository extends RanchZoneRepository {
  _MapVerificationRepository(RanchDatabase database, CloudHttpClient client)
    : super(database: database, client: client, canManage: (_) => false);
  @override
  Future<void> refresh(RanchScope scope) async {}
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('configured native satellite map renders the ranch polygon', (
    tester,
  ) async {
    const scope = RanchScope(
      userId: 'maps-sdk-verification',
      ranchId: 'maps-sdk-verification',
    );
    final database = RanchDatabase.memory();
    final cloud = CloudHttpClient(Uri.parse('https://api.moxton.invalid'));
    final container = ProviderContainer(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(database),
        ranchInternetProvider.overrideWith((ref) => Stream.value(true)),
        ranchZoneRepositoryProvider.overrideWithValue(
          _MapVerificationRepository(database, cloud),
        ),
      ],
    );
    try {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      expect(await container.read(ranchMapsConfiguredProvider.future), isTrue);
      final zone = LocalZone(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        zoneId: 'verification-zone',
        name: 'Maps verification',
        boundaryGeoJson: jsonEncode({
          'type': 'Polygon',
          'coordinates': [
            [
              [147.345, -35.105],
              [147.365, -35.105],
              [147.365, -35.12],
              [147.345, -35.12],
              [147.345, -35.105],
            ],
          ],
        }),
        version: 1,
        updatedAt: DateTime.utc(2026, 12, 14),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: const Locale('zh', 'CN'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            home: Scaffold(
              body: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    RanchMapCard(
                      scope: scope,
                      zones: [zone],
                      selectedZoneId: zone.zoneId,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (find.byType(GoogleMap).evaluate().isEmpty) {
        if (DateTime.now().isAfter(deadline)) fail('原生 GoogleMap 未创建');
        await tester.pump(const Duration(milliseconds: 200));
      }
      final widget = tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(widget.mapType, MapType.satellite);
      expect(widget.polygons, hasLength(1));
      // 地图平台初始化与瓦片下载异步，截图由验收时另行视觉核对。
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      final markers = tester.widget<GoogleMap>(find.byType(GoogleMap)).markers;
      expect(markers, hasLength(1));
      expect(markers.single.infoWindow.title, zone.name);
      expect(markers.single.icon, isA<BytesMapBitmap>());
      binding.reportData = {
        'zeroDeviceZoneLabel': markers.single.infoWindow.title,
        'nativeConfigured': true,
        'satelliteMode': true,
        'polygonCount': widget.polygons.length,
      };
      await binding.convertFlutterSurfaceToImage();
      await tester.pump();
      await binding.takeScreenshot('maps-satellite-screen');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      container.dispose();
      cloud.close();
      await database.close();
    }
  });
}
