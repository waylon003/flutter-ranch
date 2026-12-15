import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/home_products.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _Storage implements RanchKeyValueStorage {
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
  const a = RanchScope(userId: 'a', ranchId: 'one');
  const b = RanchScope(userId: 'b', ranchId: 'one');
  const c = RanchScope(userId: 'a', ranchId: 'two');
  late RanchDatabase db;
  late RanchSecureTokenStore store;
  late List<String> opened;
  setUp(() async {
    store = RanchSecureTokenStore(storage: _Storage());
    db = RanchDatabase.memory();
    opened = [];
    for (final scope in [a, b, c]) {
      await db.cacheDevices(scope, [
        for (final (sn, type) in [
          ('A1', 'wool_analyzer'),
          ('A2', 'wool_analyzer'),
          ('C1', 'ai_camera'),
          ('P1', 'rfid_printer'),
        ])
          {
            'device_sn': sn,
            'name': 'Device $sn',
            'product_type': type,
            'status': 'active',
          },
      ]);
    }
  });
  tearDown(() async => db.close());

  Future<void> show(WidgetTester tester, RanchScope scope) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          ranchInternetProvider.overrideWith((_) => Stream.value(false)),
          ranchMapsConfiguredProvider.overrideWith((_) async => false),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: ranchLocalizationsDelegates,
          supportedLocales: ranchSupportedLocales,
          locale: const Locale('en', 'AU'),
          home: RanchHomePage(
            scope: scope,
            onScan: () => fail('unexpected scan'),
            products: homeProducts(
              scope,
              (device) => opened.add(device.deviceSn),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(String sn) => find.ancestor(
    of: find.text('Device $sn'),
    matching: find.byType(MoxtonDeviceCard),
  );
  Future<void> dismiss(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('每台设备的大小与排序按用户和牧场保存，访客无管理入口', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, a);
    final small = tester.getSize(card('A1')).width;
    await tester.longPress(find.text('Device A1'));
    await tester.pumpAndSettle();
    expect(find.text('Device settings'), findsNothing);
    expect(find.text('Move to zone'), findsNothing);
    await tester.tap(find.text('Large'));
    await tester.pumpAndSettle();
    expect(tester.getSize(card('A1')).width, greaterThan(small));
    expect(tester.getSize(card('A2')).width, small);
    expect(opened, isEmpty);
    await tester.tap(find.byTooltip('Card options for Device A1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reorder devices'));
    await tester.pumpAndSettle();
    await tester.timedDrag(
      find.byIcon(Icons.drag_handle).first,
      const Offset(0, 124),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await dismiss(tester);
    for (final scope in [b, c]) {
      await show(tester, scope);
      expect(tester.getSize(card('A1')).width, small);
      expect(
        tester.getTopLeft(card('A1')).dx,
        lessThan(tester.getTopLeft(card('A2')).dx),
      );
    }
    await show(tester, a);
    expect(tester.getSize(card('A1')).width, greaterThan(small));
    expect(
      tester.getTopLeft(card('A2')).dy,
      lessThan(tester.getTopLeft(card('A1')).dy),
    );
    await dismiss(tester);
  });

  testWidgets('数羊仪与耳标打印机打开各自页面，不触发测毛仪连接', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, a);
    for (final (sn, title) in [('C1', 'Live preview'), ('P1', 'Print jobs')]) {
      await tester.tap(find.text('Device $sn'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      if (sn == 'C1') {
        await tester.tap(find.text('Device history'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('unavailable while disconnected'),
          findsOneWidget,
        );
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Device A2'));
    await tester.pumpAndSettle();
    expect(opened, ['A2']);
    await dismiss(tester);
  });
}
