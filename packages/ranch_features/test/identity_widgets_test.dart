import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _Storage implements RanchKeyValueStorage {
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

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester,
    Widget page,
    MockClient transport,
  ) async {
    final cloud = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: transport,
    );
    final container = ProviderContainer(
      overrides: [
        cloudHttpClientProvider.overrideWithValue(cloud),
        ranchSecureTokenStoreProvider.overrideWithValue(
          RanchSecureTokenStore(storage: _Storage()),
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      cloud.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('en', 'AU'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: page,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets(
    'sign in requires legal consent, normalizes Australian number and enters real account',
    (tester) async {
      final seen = <http.Request>[];
      final container = await mount(
        tester,
        const RanchSignInPage(),
        MockClient((request) async {
          seen.add(request);
          final body = switch (request.url.path) {
            '/api/v1/system/legal' => {
              'version': 'legal-v1',
              'privacy_markdown': 'privacy',
              'terms_markdown': 'terms',
            },
            '/api/v1/auth/challenges' => {
              'challenge_id': 'challenge',
              'expires_in': 300,
              'retry_after': 30,
            },
            '/api/v1/auth/sessions' => {
              'access_token': 'access',
              'refresh_token': 'refresh',
              'expires_in': 3600,
              'recent_login_token': null,
              'recent_login_expires_at': null,
              'user': {
                'id': 'account',
                'display_name': 'A',
                'locale': 'en-AU',
                'active_ranch_id': null,
              },
            },
            '/api/v1/me' => {
              'id': 'account',
              'display_name': 'A',
              'locale': 'en-AU',
              'active_ranch_id': null,
            },
            '/api/v1/ranches' => <Object>[],
            _ => throw StateError(request.url.toString()),
          };
          return http.Response(jsonEncode(body), 200);
        }),
      );
      await tester.tap(find.text('Use code'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField).at(0), '0412 345 678');
      await reveal(tester, find.text('Get code'));
      await tester.tap(find.text('Get code'));
      await tester.pumpAndSettle();
      final challenge = seen.firstWhere(
        (r) => r.url.path.endsWith('/challenges'),
      );
      expect(jsonDecode(challenge.body)['identifier'], {
        'kind': 'phone',
        'value': '+61412345678',
      });
      expect(find.text('Resend in 30s'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), '123456');
      await reveal(tester, find.byType(CheckboxListTile));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(container.read(ranchAuthSessionProvider)?.userId, 'account');
      expect(container.read(activeRanchIdProvider), isNull);
      final login = seen.firstWhere((r) => r.url.path.endsWith('/sessions'));
      expect(jsonDecode(login.body)['accepted_legal_version'], 'legal-v1');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'failed password login retains inputs and shows a recoverable error',
    (tester) async {
      await mount(
        tester,
        const RanchSignInPage(),
        MockClient((request) async {
          if (request.url.path.endsWith('/legal')) {
            return http.Response(
              jsonEncode({
                'version': 'v1',
                'privacy_markdown': '',
                'terms_markdown': '',
              }),
              200,
            );
          }
          return http.Response(
            '{"code":"INVALID_CREDENTIALS","request_id":"request-1"}',
            401,
          );
        }),
      );
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'person@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'my-secret');
      await reveal(tester, find.byType(CheckboxListTile));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('person@example.com'), findsOneWidget);
      expect(find.text('my-secret'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 1000));
      await tester.pumpAndSettle();
      expect(find.textContaining('request-1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'no ranch onboarding offers create and pending invitation acceptance',
    (tester) async {
      final container = await mount(
        tester,
        const RanchSelectionPage(),
        MockClient((request) async {
          if (request.url.path.endsWith('/me')) {
            return http.Response(
              '{"id":"account","active_ranch_id":null}',
              200,
            );
          }
          if (request.url.path.endsWith('/ranch-invitations')) {
            return http.Response(
              '[{"id":"invite","ranch_name":"Invited Ranch","role":"operator","expires_at":"2027-01-01"}]',
              200,
            );
          }
          return http.Response('[]', 200);
        }),
      );
      // 首次未登录按真实授权失败，随后注入测试会话并手动刷新。
      container
          .read(ranchAuthSessionProvider.notifier)
          .state = RanchAuthSession(
        userId: 'account',
        accessToken: 'token',
        expiresAt: DateTime.utc(2100),
      );
      await reveal(tester, find.text('Refresh'));
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('No ranch yet'), findsOneWidget);
      expect(find.text('Create ranch'), findsOneWidget);
      expect(find.text('Invited Ranch'), findsOneWidget);
      expect(find.text('Accept invitation'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'ranch form preserves IANA zones and searches state-specific localities',
    (tester) async {
      http.Request? localityRequest;
      await mount(
        tester,
        const RanchEditPage(),
        MockClient((request) async {
          localityRequest = request;
          return http.Response(
            '[{"state_code":"NSW","name":"Armidale","postcode":"2350"}]',
            200,
          );
        }),
      );
      expect(find.text('Australia/Sydney'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), 'Armi');
      await reveal(tester, find.text('Search localities'));
      await tester.tap(find.text('Search localities'));
      await tester.pumpAndSettle();
      expect(localityRequest?.url.queryParameters['state_code'], 'NSW');
      expect(localityRequest?.url.queryParameters['q'], 'Armi');
      expect(find.text('Armidale 2350'), findsOneWidget);
      await tester.tap(find.text('Armidale 2350'));
      await tester.pumpAndSettle();
      expect(find.text('Armidale'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'ranch form address autocomplete fills state, locality, timezone and coordinates',
    (tester) async {
      Map<String, dynamic>? savedBody;
      await mount(
        tester,
        const RanchEditPage(),
        MockClient((request) async {
          if (request.url.path.endsWith('/system/address-autocomplete')) {
            return http.Response(
              jsonEncode({
                'configured': true,
                'suggestions': [
                  {
                    'place_id': 'ChIJArmidale1',
                    'description': 'Armidale NSW 2350, Australia',
                    'main_text': 'Armidale',
                    'secondary_text': 'NSW 2350, Australia',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/system/address-details')) {
            return http.Response(
              jsonEncode({
                'place_id': 'ChIJArmidale1',
                'formatted_address':
                    '123 Beardy St, Armidale NSW 2350, Australia',
                'address_line1': '123 Beardy St',
                'locality': 'Armidale',
                'state_code': 'QLD',
                'postcode': '4350',
                'country_code': 'AU',
                'latitude': -27.5598,
                'longitude': 151.9507,
                'time_zone': 'Australia/Brisbane',
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/ranches') &&
              request.method == 'POST') {
            savedBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'ranch': {'id': 'ranch-new', ...savedBody!},
                'role': 'owner',
              }),
              201,
            );
          }
          return http.Response('[]', 200);
        }),
      );
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'Highland Station',
      );
      await reveal(tester, find.byType(TextFormField).at(2));
      await tester.enterText(find.byType(TextFormField).at(2), 'Armidale');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('NSW 2350, Australia'), findsOneWidget);
      await tester.tap(find.text('NSW 2350, Australia'));
      await tester.pumpAndSettle();
      expect(find.text('Australia/Brisbane'), findsOneWidget);
      expect(find.textContaining('-27.5598, 151.9507'), findsOneWidget);
      await reveal(tester, find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(savedBody?['state_code'], 'QLD');
      expect(savedBody?['locality'], 'Armidale');
      expect(savedBody?['time_zone'], 'Australia/Brisbane');
      expect(savedBody?['latitude'], -27.5598);
      expect(savedBody?['longitude'], 151.9507);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final size in [const Size(360, 800), const Size(800, 900)]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('sign in fits ${size.width} dp at text scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await mount(
          tester,
          MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: const RanchSignInPage(),
          ),
          MockClient(
            (_) async => http.Response(
              jsonEncode({
                'version': 'v1',
                'privacy_markdown': 'Privacy',
                'terms_markdown': 'Terms',
              }),
              200,
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('WRITE_IDENTITY_VISUALS')) {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byType(RepaintBoundary).first,
            );
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final directory = Directory('build/identity_qa')
              ..createSync(recursive: true);
            File(
              '${directory.path}/signin-${size.width.toInt()}-$scale.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        await reveal(tester, find.text('Sign in'));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
