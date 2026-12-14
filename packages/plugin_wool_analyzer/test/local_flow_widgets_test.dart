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
  }) async {
    throw Exception('SQLite disk write failed');
  }
}

void main() {
  testWidgets('256-bin chart labels use sparse physical intervals', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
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
        overrides: [woolDatabaseProvider.overrideWithValue(database)],
        child: const MaterialApp(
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
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('storage failures leave the workbench retryable', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          woolDatabaseProvider.overrideWithValue(database),
          woolSyncServiceProvider.overrideWithValue(
            FailingSyncService(database),
          ),
        ],
        child: MaterialApp(home: WoolDevicePage(session: session)),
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
}
