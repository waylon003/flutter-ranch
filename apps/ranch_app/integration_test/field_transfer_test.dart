import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const scope = RanchScope(userId: 'qa', ranchId: 'farm');
const task = {
  'id': 'task',
  'target_type': 'FLOCK',
  'target_id': 'a',
  'to_zone_id': 'south',
  'ranch_id': 'farm',
  'version': 1,
  'status': 'IN_PROGRESS',
  'title': 'Morning move',
};
final summary = {
  'zones': [
    for (final north in [true, false])
      {
        'id': north ? 'north' : 'south',
        'name': north ? 'North' : 'South',
        'total_head': north ? 500 : 0,
        'total_dse': 0,
        'flocks': [
          if (north)
            {
              'id': 'a',
              'name': 'Merino',
              'quantity': 500,
              'in_withholding': false,
            },
        ],
      },
  ],
  'pins': [
    for (final (type, lat, lng) in [
      ('HAZARD', -30.004, 150.006),
      ('EXCLUSION', -30.016, 150.014),
      ('WATER', -30.015, 150.005),
      ('GATE', -30.005, 150.015),
    ])
      {
        'id': type,
        'pin_type': type,
        'lat': lat,
        'lng': lng,
        'ranch_id': 'farm',
        'status': 'ACTIVE',
        'notes': 'Check fence',
        'name': type,
      },
  ],
  'pending_transfer_tasks': [
    {'id': 'task', 'flock_id': 'a', 'to_zone_id': 'south'},
  ],
  'recent_transfers': [],
  'devices': [],
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('中英文 1.3 倍字号下重登、离线标点和转场完工', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    var expired = true, empty = false;
    final client = CloudHttpClient(
      Uri.parse('https://example.invalid'),
      credentials: const CloudCredential('qa'),
      transport: MockClient((request) async {
        final path = request.url.path;
        http.Response ok(Object data) =>
            http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
        if (expired && path.contains('/ranches/')) {
          return http.Response('{}', 401);
        }
        if (path.endsWith('/legal')) return ok(<String, dynamic>{});
        if (path.endsWith('/tasks')) return ok([task]);
        if (path.endsWith('/devices')) {
          return ok([
            {
              'id': 'cam',
              'name': 'Yard 1',
              'product_type': 'ai_camera',
              'status': 'active',
              'ranch_id': 'farm',
            },
          ]);
        }
        if (path.endsWith('/camera-sessions')) {
          return ok({
            'items': [
              if (!empty)
                {
                  'id': 's',
                  'started_at_ms': 1798675200000,
                  'ended_at_ms': 1798675201000,
                  'total': 492,
                },
            ],
          });
        }
        if (request.method != 'GET') throw http.ClientException('offline');
        return ok([]);
      }),
    );
    addTearDown(client.close);
    final zone = LocalZone(
      accountId: 'qa',
      ranchId: 'farm',
      zoneId: 'north',
      name: 'North',
      version: 1,
      updatedAt: DateTime.utc(2026),
      boundaryGeoJson: jsonEncode(
        ZoneGeometry.polygon([
          const ZoneVertex(150, -30),
          const ZoneVertex(150.02, -30),
          const ZoneVertex(150.02, -30.02),
          const ZoneVertex(150, -30.02),
        ]),
      ),
    );
    await db.into(db.localZones).insert(zone);
    Future<void> mount(
      Widget page,
      String lang, {
      bool online = false,
      bool native = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ranchDatabaseProvider.overrideWithValue(db),
            cloudHttpClientProvider.overrideWithValue(client),
            ranchInternetProvider.overrideWith((_) => Stream.value(online)),
            if (!native)
              ranchMapsConfiguredProvider.overrideWith((_) async => false),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: 'qa',
                accessToken: 'test',
                expiresAt: DateTime.now().add(const Duration(hours: 1)),
              ),
            ),
            ranchUserProvider.overrideWith(
              (_) => {'id': 'qa', 'email': 'ranger@example.org'},
            ),
            activeRanchIdProvider.overrideWith((_) => 'farm'),
            ranchMembershipsProvider.overrideWith(
              (_) => [
                RanchMembership(
                  ranch: const {'id': 'farm', 'name': 'Station'},
                  role: RanchRole.owner,
                  effectivePerms: defaultRanchPermissions(RanchRole.owner),
                ),
              ],
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: moxtonTheme(),
            locale: Locale(lang, lang == 'zh' ? 'CN' : 'AU'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            builder: (c, w) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(1.3)),
              child: w!,
            ),
            home: page,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder key(String value) => find.byKey(ValueKey(value));
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      debugPrint('FIELD_QA $name');
      if (const bool.fromEnvironment('RANCH_SCREENSHOTS')) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }

    for (final lang in ['zh', 'en']) {
      final tr = (await RanchStrings.loadLocale(lang)).text;
      expired = true;
      await db.putCloudCache(scope, 'zone-map-summary:farm', summary);
      await mount(
        Scaffold(
          body: SafeArea(
            child: RanchMapCard(scope: scope, zones: [zone], height: 184),
          ),
        ),
        lang,
        online: true,
      );
      await shot('expired-$lang');
      await tap(key('map-login'));
      expect(find.text('ranger@example.org'), findsOneWidget);
      expect(
        tester
            .widgetList<EditableText>(find.byType(EditableText))
            .any((e) => e.obscureText && e.focusNode.hasFocus),
        isTrue,
      );
      await shot('login-$lang');
      expired = false;
      await mount(const RanchMapWorkspacePage(scope: scope), lang);
      expect(key('map-pin-WATER'), findsNothing);
      await shot('map-$lang');
      await tap(key('map-layers-btn'));
      await tap(key('map-facilities-toggle'));
      await shot('layers-$lang');
      Navigator.of(tester.element(key('map-facilities-toggle'))).pop();
      await tester.pumpAndSettle();
      expect(key('map-pin-WATER'), findsOneWidget);
      await tap(key('map-pin-HAZARD'));
      await shot('pin-$lang');
      await tap(key('pin-resolve'));
      expect(key('map-pin-HAZARD'), findsNothing);
      await tester.drag(find.byType(RanchOfflineOutline), const Offset(18, 32));
      await tester.pumpAndSettle();
      await tap(key('map-add-pin'));
      await tap(key('pinFence'));
      await shot('new-$lang');
      await tap(key('pin-save'));
      expect(find.byTooltip(tr('pinFence')), findsWidgets);
      await mount(
        const RanchMapWorkspacePage(scope: scope, selectedZoneId: 'north'),
        lang,
      );
      expect(
        find.text(tr('transferPending', {'zone': 'South'})),
        findsOneWidget,
      );
      await shot('paddock-$lang');
      empty = lang == 'zh';
      await mount(const FarmTasksPage(scope: scope), lang);
      await shot('task-$lang');
      await tap(key('transfer-map-task'));
      expect(key('map-pin-GATE'), findsOneWidget);
      expect(key('map-pin-WATER'), findsOneWidget);
      await shot('route-$lang');
      await tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      await tap(find.text(tr('taskFinish')));
      expect(find.text('500'), findsOneWidget);
      await shot('manual-$lang');
      await tap(key('count-ai'));
      if (empty) {
        expect(find.text(tr('transferNoCounts')), findsOneWidget);
        await shot('empty-$lang');
        await tap(key('count-manual'));
        await tester.enterText(key('transfer-qty'), '492');
      } else {
        await tap(key('count-s'));
      }
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(key('transfer-submit')).onPressed,
        isNull,
      );
      await shot('difference-$lang');
      await tester.enterText(key('transfer-reason'), 'Recount');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(key('transfer-submit')).onPressed,
        isNotNull,
      );
      if (lang == 'en') {
        await tap(key('transfer-submit'));
        final row = (await db.pendingFieldMutations(
          scope,
        )).singleWhere((r) => r.kind == 'task_update');
        expect(jsonDecode(row.payloadJson)['source_ref_key'], 's');
        await shot('pending-$lang');
      }
    }
    if (const bool.fromEnvironment('RANCH_NATIVE_MAP')) {
      expired = true;
      await db.putCloudCache(scope, 'zone-map-summary:farm', summary);
      await mount(
        const RanchMapWorkspacePage(
          scope: scope,
          transferRoute: 'North → South',
        ),
        'en',
        online: true,
        native: true,
      );
      // 原生地图和瓦片加载独立于 Flutter 帧，留出真实渲染时间。
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await tester.pump();
      }
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      final markers = map.markers.where(
        (m) => m.markerId.value.startsWith('pin-'),
      );
      expect(markers, hasLength(4));
      expect(markers.every((m) => m.icon is BytesMapBitmap), isTrue);
      await shot('native-en');
    }
    await tester.pumpWidget(const SizedBox());
  });
}
