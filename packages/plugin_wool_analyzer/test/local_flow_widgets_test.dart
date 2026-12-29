import 'dart:io';

import 'package:ranch_ui/ranch_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'sync_service_test.dart' as fixtures;

class FailingSyncService extends WoolAnalyzerSyncService {
  const FailingSyncService(super.database);

  @override
  Future<WoolSyncResult> synchronize(
    DeviceSession session, {
    bool includeDelivered = false,
    int? expectedWriteEpoch,
  }) async {
    throw Exception('SQLite disk write failed');
  }
}

class TrackingCloudPhotos extends CloudWoolPhotoService {
  TrackingCloudPhotos(RanchDatabase database, CloudHttpClient cloud)
    : super(database: database, client: cloud);
  int calls = 0;
  bool storageEnabled = true;
  @override
  Future<bool> uploadCached(
    RanchScope scope, {
    required Future<bool> Function(int) confirmCellular,
  }) async {
    calls++;
    if (!storageEnabled) {
      throw const RanchFailure(
        FailureKind.server,
        code: 'OBJECT_STORAGE_UNAVAILABLE',
      );
    }
    return confirmCellular(123);
  }
}

void main() {
  testWidgets('256-bin chart labels use sparse physical intervals', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: ranchLocalizationsDelegates,
        supportedLocales: ranchSupportedLocales,
        home: Scaffold(
          body: SizedBox(
            height: 240,
            child: WoolHistogramChart(
              bins: List.filled(256, 1),
              binWidthUm: 2,
              stepLabel: '2 μm',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('64'), findsOneWidget);
    expect(find.text('62'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  const scope = RanchScope(userId: 'account', ranchId: 'ranch');
  const recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';
  late RanchDatabase database;
  late DeviceSession session;
  setUp(() {
    database = RanchDatabase.memory();
    session = DeviceSession(
      id: 'widget-session',
      scope: scope,
      identity: const DeviceIdentity(
        productType: DeviceProductType.woolAnalyzer,
        deviceSn: 'WA-007',
      ),
      transport: DeviceLocalHttpClient(
        Uri.parse('http://192.168.1.40:8080'),
        transport: MockClient((request) async => http.Response('{}', 200)),
      ),
    );
  });
  tearDown(() async {
    await session.close();
    await database.close();
  });
  testWidgets('incomplete history retries and unbound reports stay read-only', (
    tester,
  ) async {
    var missing = true;
    const activeId = '8e23c140-3cd1-4b6a-ab76-212f1af95329';
    final cloud = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('test'),
      transport: MockClient((request) async {
        final path = request.url.pathSegments.last;
        if (path == 'devices') {
          return fixtures.jsonResponse([
            {
              'id': 'current',
              'device_sn': 'WA-007',
              'product_type': 'wool_analyzer',
              'name': 'WA',
              'status': 'active',
              'ranch_id': 'ranch',
            },
          ]);
        }
        if (path == 'flocks' || path == 'zones') {
          return fixtures.jsonResponse([]);
        }
        return fixtures.jsonResponse({
          'items': [
            for (final (id, binding) in [
              (recordId, 'old'),
              (activeId, 'current'),
            ])
              if (path == 'wool-batches') ...[
                if (binding != 'old' || !missing)
                  {
                    'id': 'batch-$binding',
                    'name': 'Spring',
                    'device_sn': 'WA-007',
                    'ranch_id': 'ranch',
                    'device_id': binding,
                    'source_batch_id': 7,
                    'device_unbound': binding == 'old',
                  },
              ] else
                {
                  'record_id': id,
                  'batch_id': 'batch-$binding',
                  'device_id': binding,
                  'ranch_id': 'ranch',
                  'record': fixtures.item(id, '000017')['record'],
                  'availability': {
                    'details_available': false,
                    'original_count': 0,
                  },
                  'photos': [],
                },
          ],
        });
      }),
    );
    addTearDown(cloud.close);
    final repo = CloudReportRepository(database, cloud);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          woolDatabaseProvider.overrideWithValue(database),
          woolCloudReportsProvider.overrideWithValue(repo),
          woolCanImportProvider(scope).overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          home: const WoolReportsPage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('incomplete (1 pending)'), findsOneWidget);
    expect(find.text('Spring'), findsOneWidget);
    missing = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('incomplete'), findsNothing);
    await tester.tap(find.text('All batches'));
    await tester.pumpAndSettle();
    expect(find.text('Spring · WA-007 · #7'), findsOneWidget);
    await tester.tap(find.text('Spring · WA-007 · Unlinked · old · #7'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('000017'),
      200,
      scrollable: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.tap(find.text('000017'));
    await tester.pumpAndSettle();
    expect(find.textContaining('read-only'), findsOneWidget);
    await tester.scrollUntilVisible(find.byType(SelectableText), 300);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains(recordId),
    );
    expect(find.text('View device images'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  testWidgets(
    'reports can back up cached photos after restart without a board session',
    (tester) async {
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('test'),
        transport: MockClient((_) async => http.Response('[]', 200)),
      );
      final photos = TrackingCloudPhotos(database, cloud)
        ..storageEnabled = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            woolDatabaseProvider.overrideWithValue(database),
            woolCanImportProvider(scope).overrideWithValue(true),
            woolCloudPhotoProvider.overrideWithValue(photos),
            woolCloudSyncProvider.overrideWithValue(
              CloudWoolSyncEngine(
                database: database,
                client: cloud,
                isAuthorized: (_) => false,
              ),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            home: WoolReportsPage(scope: scope),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back up cached photos'));
      await tester.pumpAndSettle();
      expect(
        find.text('Photo storage is disabled. Photos stay on this device.'),
        findsOneWidget,
      );
      expect(
        find.text('Cloud is unavailable. Showing saved reports.'),
        findsNothing,
      );
      expect(find.text('Photos backed up to cloud'), findsNothing);
      photos.storageEnabled = true;
      await tester.tap(find.byTooltip('Back up cached photos'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Use mobile data?'), findsOneWidget);
      expect(find.textContaining('123'), findsOneWidget);
      await tester.tap(find.text('Use mobile data'));
      await tester.pumpAndSettle();
      expect(photos.calls, 2);
      expect(find.text('Photos backed up to cloud'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      photos.objects.close();
      cloud.close();
    },
  );
  testWidgets(
    'changing ranch clears filters and cannot retain another ranch report snapshot',
    (tester) async {
      const other = RanchScope(userId: 'account', ranchId: 'other-ranch');
      for (final item in [
        (scope, 'A batch', '000017'),
        (other, 'B batch', '000018'),
      ]) {
        await database.persistBoardImport(
          BoardImport.fromJson(
            scope: item.$1,
            deviceSn: 'WA-007',
            item: fixtures.item(recordId, item.$3)..['batch_name'] = item.$2,
          ),
        );
      }
      Future<void> mount(RanchScope current) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [woolDatabaseProvider.overrideWithValue(database)],
            child: MaterialApp(
              localizationsDelegates: ranchLocalizationsDelegates,
              supportedLocales: ranchSupportedLocales,
              home: WoolReportsPage(scope: current),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount(scope);
      await tester.tap(find.text('All batches'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A batch').last);
      await tester.pumpAndSettle();
      await mount(other);
      expect(tester.takeException(), isNull);
      expect(find.text('A batch'), findsNothing);
      expect(find.text('B batch'), findsWidgets);
      expect(find.text('All batches'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('无照片且待备份的本机检测可双语导出，导出不改变备份状态', (tester) async {
    await database.persistBoardImport(
      BoardImport.fromJson(
        scope: scope,
        deviceSn: 'WA-007',
        item: fixtures.item(recordId, '000017'),
      ),
    );
    final records = await database.listRecords(scope);
    expect(records.single.originalCount, 0);
    expect(records.single.detailsAvailable, isFalse);
    final task = await database.select(database.cloudQueue).getSingle();
    expect(task.status, 'pending');
    for (final locale in [const Locale('zh', 'CN'), const Locale('en', 'AU')]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [woolDatabaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            home: const WoolReportsPage(scope: scope),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final strings = RanchStrings.of(
        tester.element(find.byType(WoolReportsPage)),
      );
      expect(find.text(strings.text('batchPending')), findsOneWidget);
      for (final key in ['reportPdf', 'uiLongImageb5fd0d']) {
        final button = find.ancestor(
          of: find.text(strings.text(key)),
          matching: find.byWidgetPredicate((widget) => widget is TextButton),
        );
        expect(tester.widget<TextButton>(button).onPressed, isNotNull);
      }
      await tester.runAsync(() async {
        final report = WoolReportDocument(
          title: records.single.batchName,
          locale: locale.toLanguageTag(),
          records: records,
        );
        const exporter = WoolReportExporter();
        final pdf = await exporter.pdf(report);
        final image = (await exporter.longImages(report)).single;
        expect(pdf.take(4), [37, 80, 68, 70]);
        expect(image.take(4), [137, 80, 78, 71]);
        final dir = await Directory(
          'build/test_exports',
        ).create(recursive: true);
        final path = '${dir.path}/pending-${report.locale}';
        await File('$path.pdf').writeAsBytes(pdf);
        await File('$path.png').writeAsBytes(image);
      });
      expect(await database.select(database.cloudQueue).getSingle(), task);
      expect(await database.listPhotos(scope, recordId), isEmpty);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('close batch picker keeps the local result and skip action', (
    tester,
  ) async {
    await database.putCloudCache(scope, 'cloud:flocks', [
      {'id': 'a', 'name': 'Alpha', 'zone_id': 'z', 'status': 'active'},
    ]);
    await database.putCloudCache(scope, 'cloud:zones', [
      {'id': 'z', 'name': 'North'},
    ]);
    await database.persistBoardImport(
      BoardImport.fromJson(
        scope: scope,
        deviceSn: 'WA-007',
        item: fixtures.item(recordId, '000017'),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          woolDatabaseProvider.overrideWithValue(database),
          woolCanImportProvider(scope).overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          home: const WoolReportsPage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Choose mob or paddock');
    await tap('No mob');
    await tap('Alpha');
    expect(find.text('North'), findsWidgets);
    expect(find.textContaining('New ear tags'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('Awaiting backup'), findsWidgets);
    await tap('Back up without linking');
    expect(find.text('Choose mob or paddock'), findsNothing);
    expect(find.textContaining('Unlinked'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('first imported record offers on-demand image retrieval', (
    tester,
  ) async {
    await database.persistBoardImport(
      BoardImport.fromJson(
        scope: scope,
        deviceSn: 'WA-007',
        item: fixtures.item(recordId, '000017'),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          woolCanImportProvider(scope).overrideWithValue(true),
          woolDatabaseProvider.overrideWithValue(database),
        ],
        child: const MaterialApp(
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          home: WoolRecordPage(recordId: recordId, scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('View device images'), 300);
    expect(
      find.widgetWithText(OutlinedButton, 'View device images'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Export or share report'));
    await tester.pumpAndSettle();
    expect(find.text('Share PDF'), findsWidgets);
    expect(find.text('Share long image'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'reports filter pills support ear tag search and advanced sheet',
    (tester) async {
      await database.persistBoardImport(
        BoardImport.fromJson(
          scope: scope,
          deviceSn: 'WA-007',
          item: fixtures.item(recordId, 'AU-9001')..['batch_name'] = 'Spring',
        ),
      );
      await database.persistBoardImport(
        BoardImport.fromJson(
          scope: scope,
          deviceSn: 'WA-008',
          item: fixtures.item('11111111-1111-4111-8111-111111111111', 'AU-9002')
            ..['batch_name'] = 'Autumn',
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [woolDatabaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: moxtonTheme(),
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            home: const WoolReportsPage(scope: scope),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 不再常驻显示技术性 SwitchListTile。
      expect(find.byType(SwitchListTile), findsNothing);

      // 耳标筛选抽屉支持关键词搜索并过滤。
      await tester.tap(find.text('All ear tags'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '9002');
      await tester.pump();
      expect(find.text('AU-9002'), findsWidgets);
      await tester.tap(find.text('AU-9002').last);
      await tester.pumpAndSettle();
      expect(find.text('AU-9001'), findsNothing);
      expect(find.text('Reset'), findsOneWidget);

      // 一键重置恢复全部记录。
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('All ear tags'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('AU-9001'),
        200,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      expect(find.text('AU-9001'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('same-name batches stay selectable by device and source batch', (
    tester,
  ) async {
    const otherId = '11111111-1111-4111-8111-111111111111';
    await database.persistBoardImport(
      BoardImport.fromJson(
        scope: scope,
        deviceSn: 'WA-007',
        item: fixtures.item(recordId, 'AU-9001')..['batch_name'] = 'Spring',
      ),
    );
    await database.persistBoardImport(
      BoardImport.fromJson(
        scope: scope,
        deviceSn: 'WA-008',
        item: fixtures.item(otherId, 'AU-9002')..['batch_name'] = 'Spring',
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [woolDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          home: const WoolReportsPage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('All batches'));
    await tester.pumpAndSettle();
    const firstLabel = 'Spring · WA-007 · #7';
    const secondLabel = 'Spring · WA-008 · #7';
    expect(find.text(firstLabel), findsOneWidget);
    expect(find.text(secondLabel), findsOneWidget);
    await tester.tap(find.text(firstLabel));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('AU-9001'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('AU-9001'), findsOneWidget);
    expect(find.text('AU-9002'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('storage failures leave the workbench retryable', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          woolCanImportProvider(scope).overrideWithValue(true),
          woolDatabaseProvider.overrideWithValue(database),
          woolSyncServiceProvider.overrideWithValue(
            FailingSyncService(database),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          home: WoolDevicePage(session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync test records'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Sync test records'),
          )
          .onPressed,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'offline WoolDevicePage shows device history and scan connect CTA',
    (tester) async {
      await database.persistBoardImport(
        BoardImport.fromJson(
          scope: scope,
          deviceSn: 'WA-007',
          item: fixtures.item(recordId, 'AU-7701')..['batch_name'] = 'Spring',
        ),
      );
      var scanTapped = false;
      final device = LocalDevice(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        deviceSn: 'WA-007',
        productType: 'wool_analyzer',
        name: 'Analyzer 07',
        status: 'active',
        updatedAt: DateTime.utc(2026, 12, 15),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            woolCanImportProvider(scope).overrideWithValue(true),
            woolDatabaseProvider.overrideWithValue(database),
          ],
          child: MaterialApp(
            theme: moxtonTheme(),
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            home: WoolDevicePage(
              scope: scope,
              device: device,
              onConnectScan: (_) async {
                scanTapped = true;
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Analyzer 07'), findsWidgets);
      expect(find.text('Scan to connect & sync'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('AU-7701'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('AU-7701'), findsOneWidget);
      // 低频选项已收口到右上角菜单，主屏无 SwitchListTile。
      expect(find.byType(SwitchListTile), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Scan to connect & sync'),
        -150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Scan to connect & sync'));
      await tester.pumpAndSettle();
      expect(scanTapped, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    '31/256-bin histogram scrubs with synchronized readout and reduced motion',
    (tester) async {
      final bins31 = List<int>.filled(31, 0)
        ..[18] = 24
        ..[19] = 42
        ..[20] = 14;
      int? activeBin;
      await tester.pumpWidget(
        MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: const TextScaler.linear(1.3),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: MoxtonSpacing.pageSides,
              child: WoolHistogramChart(
                bins: bins31,
                binWidthUm: 1,
                stepLabel: '31 档 · 1 μm',
                plotHeight: 176,
                onBinSelected: (index) => activeBin = index,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 静息态显示总纤维根数与峰值区间。
      expect(find.text('19–20 μm'), findsOneWidget);

      // 步进查点切换至分箱 0，再横向拖动吸附到更高分箱。
      await tester.tap(find.byTooltip('下一分箱'));
      await tester.pumpAndSettle();
      expect(activeBin, 0);
      expect(find.text('0–1 μm'), findsWidgets);

      final chartBox = tester.getRect(find.byType(WoolHistogramChart));
      final drag = await tester.startGesture(
        Offset(chartBox.left + 80, chartBox.center.dy),
      );
      await drag.moveBy(const Offset(120, 0));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(activeBin, isNotNull);
      expect(activeBin!, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'WoolReportsPage caliper timeline scrubs records and toggles focus',
    (tester) async {
      await database.persistBoardImport(
        BoardImport.fromJson(
          scope: scope,
          deviceSn: 'WA-007',
          item: fixtures.item(recordId, 'AU-9101')..['batch_name'] = 'Spring',
        ),
      );
      await database.persistBoardImport(
        BoardImport.fromJson(
          scope: scope,
          deviceSn: 'WA-007',
          item: fixtures.item('22222222-2222-4222-8222-222222222222', 'AU-9102')
            ..['batch_name'] = 'Autumn',
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [woolDatabaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: const Locale('zh', 'CN'),
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            home: const WoolReportsPage(scope: scope),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MoxtonTimelineRuler), findsOneWidget);
      expect(find.text('仅看此项'), findsOneWidget);

      // 切换时间轴步进并开启单条聚焦。
      await tester.tap(find.byTooltip('下一条记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅看此项'));
      await tester.pumpAndSettle();
      expect(find.text('看全部'), findsOneWidget);

      // 恢复看全部。
      await tester.tap(find.text('看全部'));
      await tester.pumpAndSettle();
      expect(find.text('仅看此项'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  for (final reduced in const [false, true]) {
    testWidgets(
      'Shots 1466: 报表时间/批次筛选弹窗支持分段切换维度、确认收起与英文 1.3x 防溢出 (reduced=$reduced)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await database.persistBoardImport(
          BoardImport.fromJson(
            scope: scope,
            deviceSn: 'WA-007',
            item: fixtures.item(recordId, 'AU-9301')..['batch_name'] = 'Spring',
          ),
        );
        await database.persistBoardImport(
          BoardImport.fromJson(
            scope: scope,
            deviceSn: 'WA-008',
            item: fixtures.item(
              '33333333-3333-4333-8333-333333333333',
              'AU-9302',
            )..['batch_name'] = 'Autumn',
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [woolDatabaseProvider.overrideWithValue(database)],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: const Locale('en', 'AU'),
              localizationsDelegates: ranchLocalizationsDelegates,
              supportedLocales: ranchSupportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: reduced,
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const WoolReportsPage(scope: scope),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(WoolReportsPage)),
        );
        final datesPill = find.text(strings.text('filterDates'));
        await tester.ensureVisible(datesPill);
        await tester.tap(datesPill);
        await tester.pumpAndSettle();

        expect(find.byType(MoxtonSegmentedFilterSheet), findsOneWidget);
        expect(find.text('Month'), findsOneWidget);
        expect(find.text('Year'), findsOneWidget);
        expect(find.text('Batch'), findsOneWidget);

        // 切至按年与按批次维度并选中 Autumn。
        await tester.tap(find.text('Year'));
        await tester.pumpAndSettle();
        expect(find.text('All years'), findsOneWidget);

        await tester.tap(find.text('Batch'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Autumn').last);
        await tester.pumpAndSettle();

        // 点击品牌橙主按钮确认并顺滑收起。
        final applyBtn = find.widgetWithText(
          FilledButton,
          strings.text('reportFilterApply'),
        );
        expect(tester.getSize(applyBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(applyBtn);
        await tester.pumpAndSettle();
        expect(find.byType(MoxtonSegmentedFilterSheet), findsNothing);
        expect(find.text('Autumn'), findsWidgets);
        await tester.scrollUntilVisible(
          find.text('AU-9302'),
          200,
          scrollable: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        );
        expect(find.text('AU-9302'), findsWidgets);
        expect(find.text('AU-9301'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
