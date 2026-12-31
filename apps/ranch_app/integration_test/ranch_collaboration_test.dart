import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const scope = RanchScope(userId: 'qa', ranchId: 'farm');
const template = {
  'id': 'feed',
  'name': 'Winter feed',
  'title': 'Supplementary feeding',
  'task_category': 'LIVESTOCK',
  'activity_code': 'FEEDING',
  'default_target_type': 'FLOCK',
  'default_qty_unit': 'kg',
  'weather_sensitive': true,
  'notes': 'Check feed',
  'ranch_id': 'farm',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('中英文大字号下核对牧场成员、模板与地图恢复', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    var empty = false, failed = true;
    final client = CloudHttpClient(
      Uri.parse('https://example.invalid'),
      credentials: const CloudCredential('qa'),
      transport: MockClient((request) async {
        final path = request.url.path;
        http.Response ok(Object value) => http.Response.bytes(
          utf8.encode(jsonEncode(value)),
          200,
          headers: {'content-type': 'application/json'},
        );
        if (path.endsWith('/members')) {
          return ok(
            empty
                ? []
                : [
                    {
                      'id': 'one',
                      'user_id': 'qa',
                      'role': 'owner',
                      'display_name': 'Alex Morgan',
                      'status': 'active',
                      'identifier_hint': 'al***@example.org',
                      'effective_perms': defaultRanchPermissions(
                        RanchRole.owner,
                      ),
                    },
                    {
                      'id': 'two',
                      'role': 'operator',
                      'display_name': '',
                      'identifier_hint': 'fr***@example.org',
                      'status': 'invited',
                      'invitation_expires_at': DateTime.now()
                          .add(const Duration(days: 5))
                          .toUtc()
                          .toIso8601String(),
                      'invitation_code': 'ABC12345',
                      'effective_perms': defaultRanchPermissions(
                        RanchRole.operator,
                      ),
                    },
                  ],
          );
        }
        if (path.endsWith('/task-templates')) return ok([template]);
        if (path.endsWith('/zones')) {
          return ok([
            {
              'ranch_id': 'farm',
              'id': 'north',
              'name': 'North',
              'version': 1,
              'updated_at': '2026-12-31T01:00:00Z',
              'boundary_geojson': {
                'type': 'Polygon',
                'coordinates': [
                  [
                    [150, -30],
                    [150.02, -30],
                    [150.02, -30.02],
                    [150, -30.02],
                    [150, -30],
                  ],
                ],
              },
            },
          ]);
        }
        if (path.endsWith('/map-summary')) {
          return failed
              ? http.Response('{}', 503)
              : ok({'zones': [], 'devices': [], 'recent_transfers': []});
        }
        return ok([]);
      }),
    );
    addTearDown(client.close);
    Future<void> mount(
      Widget page,
      String language, {
      bool online = true,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ranchDatabaseProvider.overrideWithValue(db),
            cloudHttpClientProvider.overrideWithValue(client),
            ranchInternetProvider.overrideWith((_) => Stream.value(online)),
            ranchMapsConfiguredProvider.overrideWith((_) async => false),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: 'qa',
                accessToken: 'test',
                expiresAt: DateTime.now().add(const Duration(hours: 1)),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => 'farm'),
            ranchMembershipsProvider.overrideWith(
              (_) => [
                RanchMembership(
                  ranch: const {'id': 'farm', 'name': 'North'},
                  role: RanchRole.owner,
                  effectivePerms: defaultRanchPermissions(RanchRole.owner),
                ),
              ],
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: moxtonTheme(),
            locale: Locale(language),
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

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      debugPrint('RANCH_QA $name');
      if (const bool.fromEnvironment('RANCH_SCREENSHOTS')) {
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }

    for (final language in ['zh', 'en']) {
      await mount(const RanchMembersPage(scope: scope), language);
      await shot('members-$language');
      expect(find.text('ABC12345'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('member-invite')));
      await shot('invite-$language');
      if (language == 'en') {
        await tester.tap(find.text('Advanced permissions'));
        await shot('permissions-en');
      }
      await mount(
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: IconButton(
                icon: const Icon(Icons.add),
                onPressed: () => showFarmTaskFormSheet(
                  context,
                  scope: scope,
                  initialTargetType: 'ZONE',
                  initialTargetId: 'north',
                  initialTargetLabel: 'North',
                ),
              ),
            ),
          ),
        ),
        language,
        online: language == 'zh',
      );
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-template-custom-feed')));
      await shot('templates-$language');
      if (language == 'zh') {
        await tester.tap(find.byKey(const ValueKey('task-template-manage')));
        await shot('manage-zh');
      }
    }
    empty = true;
    await mount(const RanchMembersPage(scope: scope), 'en');
    await shot('members-empty');
    await mount(const RanchMapWorkspacePage(scope: scope), 'en');
    await shot('map-error');
    failed = false;
    await tester.tap(find.text('Retry'));
    await shot('map-recovered');
    expect(find.text('Retry'), findsNothing);
    await mount(const RanchMapWorkspacePage(scope: scope), 'zh', online: false);
    await shot('map-offline');
    await mount(
      Scaffold(
        body: SafeArea(
          child: Consumer(
            builder: (context, ref, _) => RanchMapCard(
              scope: scope,
              zones:
                  ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ??
                  const [],
            ),
          ),
        ),
      ),
      'zh',
    );
    await shot('home-zh');
    await tester.pumpWidget(const SizedBox());
  });
}
