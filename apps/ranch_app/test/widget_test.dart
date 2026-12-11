import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_app/main.dart';

void main() {
  testWidgets('route guard requires an authenticated session', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MainApp()));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to continue'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('host exposes three tabs and preserves branch navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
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
    expect(find.text('Ranch'), findsOneWidget);
    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Ranch home'), findsOneWidget);

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(find.text('Reports home'), findsOneWidget);
    await tester.tap(find.text('Ranch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(find.text('Reports home'), findsOneWidget);
  });
}
