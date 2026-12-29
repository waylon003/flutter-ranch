import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const scope = RanchScope(userId: 'layout', ranchId: 'layout-ranch');
const id = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

void main() {
  late RanchDatabase database;
  late DeviceSession session;
  setUp(() async {
    database = RanchDatabase.memory();
    await database.persistBoardImport(
      BoardImport(
        scope: scope,
        deviceSn: 'WA-028',
        batchName: 'Summer fleece check',
        recordId: id,
        sourceBatchId: 28,
        animalId: '000004218',
        record: {
          'record_id': id,
          'batch_id': 28,
          'animal_id': '000004218',
          'time': '2026-12-14 10:05:00',
          'measured_at': null,
          'mode': 0,
          'source': 0,
          'unit': 'μm',
          'stats': {
            'mean': 19.8,
            'stddev': 3.2,
            'cv': 16.16,
            'minimum': 12,
            'maximum': 28,
            'median': 20,
            'points': 240,
            'bins': List.generate(31, (i) => i == 19 ? 240 : 0),
          },
          'distribution': {
            'bin_width_um': 1,
            'bins': List.generate(256, (i) => i == 19 ? 240 : 0),
          },
          'complete': true,
          'requested': 240,
          'captured': 240,
          'analyzed': 240,
          'light': 88,
          'comparison_id': '',
          'comparison_round': 0,
          'retest_group': null,
          'retest_number': 0,
        },
        availability: const {'details_available': false, 'original_count': 0},
      ),
    );
    session = DeviceSession(
      id: 'layout',
      scope: scope,
      identity: const DeviceIdentity(
        productType: DeviceProductType.woolAnalyzer,
        deviceSn: 'WA-028',
      ),
      transport: DeviceLocalHttpClient(Uri.parse('http://10.42.0.1:8080')),
    );
  });
  tearDown(() async {
    await session.close();
    await database.close();
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('four pages fit 360 dp ${locale.languageCode} at $scale', (
        tester,
      ) async {
        final errors = <FlutterErrorDetails>[];
        final handler = FlutterError.onError!;
        FlutterError.onError = (details) {
          errors.add(details);
          handler(details);
        };
        addTearDown(() => FlutterError.onError = handler);
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final pages = [
          RanchHomePage(scope: scope, onScan: () {}),
          WoolDevicePage(session: session),
          const WoolRecordPage(recordId: id, scope: scope),
          RanchProfilePage(
            scope: scope,
            developmentBootstrap: true,
            onLocaleChanged: (_) {},
          ),
        ];
        for (final page in pages) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                ranchDatabaseProvider.overrideWithValue(database),
                woolDatabaseProvider.overrideWithValue(database),
              ],
              child: MaterialApp(
                theme: moxtonTheme(),
                locale: locale,
                localizationsDelegates: const [
                  RanchStrings.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: const [
                  Locale('zh', 'CN'),
                  Locale('en', 'AU'),
                ],
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: page,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                '${page.runtimeType} at $locale/$scale\n${errors.join('\n')}',
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      });
    }
  }

  test('offline export keeps its independent white canvas', () async {
    final records = await database.listRecords(scope);
    final report = WoolReportDocument(
      title: 'Moxton 羊毛检测',
      locale: 'zh-CN',
      records: records,
      missingPhotoCount: 0,
    );
    final pdf = await const WoolReportExporter().pdf(report);
    final images = await const WoolReportExporter().longImages(report);
    final output = Directory('build/visual_qa')..createSync(recursive: true);
    File('${output.path}/offline-report.pdf').writeAsBytesSync(pdf);
    File('${output.path}/offline-report.png').writeAsBytesSync(images.first);
    expect(pdf.take(4).toList(), [37, 80, 68, 70]);
    expect(images, isNotEmpty);
  });

  testWidgets('cached outlines render and keep the active ranch scope', (
    tester,
  ) async {
    for (final ranchId in [scope.ranchId, 'another-ranch']) {
      await database.customStatement(
        'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,1,0)',
        [
          scope.userId,
          ranchId,
          'north',
          ranchId == scope.ranchId ? '北部牧区' : '其他牧场分区',
          '{"type":"Polygon","coordinates":[[[133.1,-25.3],[133.2,-25.3],[133.2,-25.4],[133.1,-25.3]]]}',
        ],
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [ranchDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          theme: moxtonTheme(),
          home: RanchHomePage(scope: scope, onScan: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('北部牧区'), findsOneWidget);
    expect(find.text('其他牧场分区'), findsNothing);
    expect(find.text('No cached paddock boundaries'), findsNothing);
    await tester.tap(find.text('北部牧区'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
