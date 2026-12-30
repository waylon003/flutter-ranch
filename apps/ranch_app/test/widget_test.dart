import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/main.dart';

void main() {
  late RanchDatabase database;
  setUp(() => database = RanchDatabase.memory());
  tearDown(() => database.close());

  testWidgets(
    'route guard uses sign-in unless the explicit debug bootstrap is on',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ranchSecureTokenStoreProvider.overrideWithValue(
              RanchSecureTokenStore(storage: _TestStorage()),
            ),
            appRanchDatabaseProvider.overrideWith((ref) => database),
            ranchDatabaseProvider.overrideWith((ref) => database),
            woolDatabaseProvider.overrideWith((ref) => database),
          ],
          child: const MainApp(),
        ),
      );
      await tester.pumpAndSettle();

      if (allowDevRanchBootstrap) {
        expect(find.text('ranch'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);
        await tester.tap(find.text('Profile'));
        await tester.pumpAndSettle();
        expect(find.text('Local development account'), findsOneWidget);
      } else {
        expect(find.text('Sign in to Moxton'), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
    },
  );

  testWidgets('host exposes three tabs and preserves branch navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRanchDatabaseProvider.overrideWith((ref) => database),
          ranchDatabaseProvider.overrideWith((ref) => database),
          woolDatabaseProvider.overrideWith((ref) => database),
          ranchAuthSessionProvider.overrideWith(
            (ref) => RanchAuthSession(
              userId: 'account',
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((ref) => 'ranch'),
        ],
        child: const MainApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.text('Farm'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Reports'), findsNothing);
    expect(find.text('ranch'), findsOneWidget);

    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(find.text('Farm calendar'), findsOneWidget);
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(0);
    await tester.pumpAndSettle();
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    expect(find.text('Farm calendar'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
  });

  testWidgets('profile switches app language between Chinese and English', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appRanchDatabaseProvider.overrideWith((ref) => database),
          ranchDatabaseProvider.overrideWith((ref) => database),
          woolDatabaseProvider.overrideWith((ref) => database),
          ranchAuthSessionProvider.overrideWith(
            (ref) => RanchAuthSession(
              userId: 'account',
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((ref) => 'ranch'),
        ],
        child: const MainApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile-language-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简体中文 · Chinese'));
    await tester.pumpAndSettle();
    expect(find.text('我的'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('profile-language-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('英语 · English (AU)'));
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
  });
}

class _TestStorage implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }

  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }
}
