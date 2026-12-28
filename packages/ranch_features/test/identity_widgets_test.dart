import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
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
  testWidgets('启动页只显示居中的品牌标志', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        supportedLocales: ranchSupportedLocales,
        localizationsDelegates: ranchLocalizationsDelegates,
        home: const RanchSplashPage(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final logo = find.byType(MoxtonBrandMark);
    expect(logo, findsOneWidget);
    expect(find.byType(Text), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.getCenter(logo), tester.getCenter(find.byType(Scaffold)));
  });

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

  testWidgets('email registration requires consent and sets a password', (
    tester,
  ) async {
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
              'active_ranch_id': 'ranch',
            },
          },
          '/api/v1/me' => {
            'id': 'account',
            'display_name': 'A',
            'locale': 'en-AU',
            'active_ranch_id': null,
          },
          '/api/v1/ranches' => [
            {
              'ranch': {
                'id': 'ranch',
                'name': 'My Ranch',
                'time_zone': 'Australia/Sydney',
              },
              'role': 'owner',
            },
          ],
          _ => throw StateError(request.url.toString()),
        };
        return http.Response(jsonEncode(body), 200);
      }),
    );
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Create account'),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Owner@example.test',
    );
    await reveal(tester, find.text('Get code'));
    await tester.tap(find.text('Get code'));
    await tester.pumpAndSettle();
    final challenge = seen.firstWhere(
      (r) => r.url.path.endsWith('/challenges'),
    );
    expect(jsonDecode(challenge.body)['identifier'], {
      'kind': 'email',
      'value': 'owner@example.test',
    });
    expect(find.text('Resend in 30s'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), '123456');
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'moxton-test-2026',
    );
    await reveal(tester, find.byType(CheckboxListTile));
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Invitation code'));
    await tester.enterText(find.byType(TextFormField).last, 'A1B2C3D4');
    await reveal(tester, find.widgetWithText(FilledButton, 'Create account'));
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();
    expect(container.read(ranchAuthSessionProvider)?.userId, 'account');
    expect(container.read(activeRanchIdProvider), 'ranch');
    final login = seen.firstWhere((r) => r.url.path.endsWith('/sessions'));
    expect(jsonDecode(login.body)['method'], 'register');
    expect(jsonDecode(login.body)['password'], 'moxton-test-2026');
    expect(jsonDecode(login.body)['accepted_legal_version'], 'legal-v1');
    expect(jsonDecode(login.body)['invitation_code'], 'A1B2C3D4');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'first social sign-in submits once for automatic ranch creation',
    (tester) async {
      final seen = <http.Request>[];
      final ticket = List.filled(43, 't').join();
      final proof = List.filled(43, 'p').join();
      const authChannel = MethodChannel('flutter_web_auth_2');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        authChannel,
        (_) async => 'com.moxton.ranch.auth://callback#ticket=$ticket',
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          authChannel,
          null,
        ),
      );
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
            '/api/v1/auth/social' => {
              'enabled': true,
              'providers': ['google'],
            },
            '/api/v1/auth/social/start' => {
              'url': 'https://accounts.example.test/authorize',
              'proof': proof,
            },
            '/api/v1/auth/social/sessions' => {
              'access_token': 'access',
              'refresh_token': 'refresh',
              'expires_in': 3600,
              'recent_login_token': null,
              'recent_login_expires_at': null,
              'user': {
                'id': 'account',
                'display_name': 'A',
                'locale': 'en-AU',
                'active_ranch_id': 'ranch',
              },
            },
            '/api/v1/me' => {
              'id': 'account',
              'display_name': 'A',
              'locale': 'en-AU',
              'active_ranch_id': 'ranch',
            },
            '/api/v1/ranches' => [
              {
                'ranch': {
                  'id': 'ranch',
                  'name': 'My Ranch',
                  'time_zone': 'Australia/Sydney',
                },
                'role': 'owner',
              },
            ],
            _ => throw StateError(request.url.toString()),
          };
          return http.Response(jsonEncode(body), 200);
        }),
      );
      await reveal(tester, find.text('I have an invitation code'));
      await tester.tap(find.text('I have an invitation code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, 'A1B2C3D4');
      await reveal(tester, find.text('Continue with Google'));
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      expect(container.read(activeRanchIdProvider), 'ranch');
      final request = seen.singleWhere(
        (request) => request.url.path.endsWith('/auth/social/sessions'),
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['action'], 'login');
      expect(body['invitation_code'], 'A1B2C3D4');
      expect(body['identity'], {'ticket': ticket, 'proof': proof});
      expect(find.text('Create account'), findsNothing);
      expect(find.text('Link an existing account'), findsNothing);
    },
  );
  testWidgets(
    'social email conflict switches directly to original-account verification',
    (tester) async {
      final seen = <http.Request>[];
      final ticket = List.filled(43, 'c').join();
      final proof = List.filled(43, 'q').join();
      const authChannel = MethodChannel('flutter_web_auth_2');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        authChannel,
        (_) async => 'com.moxton.ranch.auth://callback#ticket=$ticket',
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          authChannel,
          null,
        ),
      );
      await mount(
        tester,
        const RanchSignInPage(),
        MockClient((request) async {
          seen.add(request);
          if (request.url.path.endsWith('/auth/social/sessions')) {
            return http.Response('{"code":"ACCOUNT_EXISTS"}', 409);
          }
          if (request.url.path.endsWith('/auth/sessions')) {
            return http.Response('{"code":"INVALID_CREDENTIALS"}', 401);
          }
          final body = switch (request.url.path) {
            '/api/v1/system/legal' => {
              'version': 'legal-v1',
              'privacy_markdown': 'privacy',
              'terms_markdown': 'terms',
            },
            '/api/v1/auth/social' => {
              'enabled': true,
              'providers': ['google'],
            },
            '/api/v1/auth/social/start' => {
              'url': 'https://accounts.example.test/authorize',
              'proof': proof,
            },
            _ => throw StateError(request.url.toString()),
          };
          return http.Response(jsonEncode(body), 200);
        }),
      );
      await reveal(tester, find.text('Continue with Google'));
      await tester.tap(find.text('Continue with Google'));
      await tester.pumpAndSettle();
      expect(
        find.text('Verify your existing email account to link this sign-in'),
        findsOneWidget,
      );
      expect(
        find.text(
          'A ranch account already uses this email. Sign in with its password or an email code to link this identity.',
        ),
        findsOneWidget,
      );
      expect(find.text('Create account'), findsNothing);
      expect(find.text('Link an existing account'), findsNothing);
      await tester.enterText(
        find.byType(TextFormField).first,
        'owner@example.test',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'owner-password',
      );
      await reveal(tester, find.text('Verify and link'));
      await tester.tap(find.text('Verify and link'));
      await tester.pumpAndSettle();
      final request = seen.singleWhere(
        (request) => request.url.path.endsWith('/auth/sessions'),
      );
      expect(
        (jsonDecode(request.body) as Map<String, dynamic>)['link_identity'],
        {'ticket': ticket, 'proof': proof},
      );
    },
  );
  testWidgets(
    'an unuploaded original photo blocks sign out before any request',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const scope = RanchScope(userId: 'account', ranchId: 'ranch');
      const id = '8e23c140-3cd1-4b6a-ab76-212f1af95328';
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      await database.persistBoardImport(
        BoardImport.fromJson(
          scope: scope,
          deviceSn: 'WA-007',
          item: {
            'batch_name': 'Batch',
            'delivery_state': 'MC_SYNC_PENDING',
            'availability': {'details_available': false, 'original_count': 1},
            'record': {
              'record_id': id,
              'batch_id': 7,
              'animal_id': '000017',
              'time': '2026-12-10 10:12:15',
              'measured_at': null,
              'mode': 0,
              'source': 0,
              'unit': 'μm',
              'stats': {
                'mean': 19.8,
                'stddev': 3.2,
                'cv': 16.16,
                'minimum': 18,
                'maximum': 22,
                'median': 20,
                'points': 1,
                'bins': List.generate(31, (index) => index == 19 ? 1 : 0),
              },
              'distribution': {
                'bin_width_um': 2,
                'bins': List.generate(256, (index) => index == 9 ? 1 : 0),
              },
              'complete': true,
              'requested': 1,
              'captured': 1,
              'analyzed': 1,
              'light': null,
              'comparison_id': '',
              'comparison_round': 0,
              'retest_group': null,
              'retest_number': 0,
            },
          },
        ),
      );
      await database.saveBoardPhotoManifest(scope, id, [
        {
          'photo_index': 0,
          'variant': 'original',
          'available': true,
          'sha256': 'c' * 64,
          'byte_size': 24,
        },
      ]);
      await database.markPhotoCached(
        scope: scope,
        recordId: id,
        photoIndex: 0,
        variant: 'original',
        path: 'original.jpg',
        byteSize: 24,
        sha256: 'c' * 64,
      );
      var requestCount = 0;
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('token'),
        transport: MockClient((_) async {
          requestCount++;
          return http.Response('{}', 200);
        }),
      );
      final container = ProviderContainer(
        overrides: [
          cloudHttpClientProvider.overrideWithValue(cloud),
          ranchSecureTokenStoreProvider.overrideWithValue(
            RanchSecureTokenStore(storage: _Storage()),
          ),
          ranchDatabaseProvider.overrideWithValue(database),
        ],
      );
      addTearDown(() {
        container.dispose();
        cloud.close();
      });
      container
          .read(ranchAuthSessionProvider.notifier)
          .state = RanchAuthSession(
        userId: scope.userId,
        accessToken: 'token',
        expiresAt: DateTime.utc(2100),
      );
      container.read(ranchUserProvider.notifier).state = {
        'id': scope.userId,
        'display_name': 'Account',
      };
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: const Locale('en', 'AU'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const RanchAccountPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Sign out'));
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(RegExp(r'\{(records|originals|bytes)\}')),
        findsNothing,
      );
      expect(
        find.textContaining('Records 1 · Original photos 1 (24 bytes)'),
        findsOneWidget,
      );
      expect(find.text('Records 1 · Original photos 1'), findsOneWidget);
      expect(requestCount, 0);

      await database.markCloudSynced(scope, id);
      final checkAgain = find.text('Check backup again');
      await reveal(tester, checkAgain);
      await tester.tap(checkAgain);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Records 0 · Original photos 1 (24 bytes)'),
        findsOneWidget,
      );
      expect(find.textContaining('Records 1 ·'), findsNothing);
      expect(requestCount, 0);

      final review = find.text('Review sync status for ranch');
      await reveal(tester, review);
      await tester.tap(review);
      await tester.pumpAndSettle();
      expect(find.byType(RanchCloudQueuePage), findsOneWidget);
      expect(find.text('In cloud'), findsNothing);
      expect(find.text('Original photos pending'), findsOneWidget);
      expect(find.text('No sync tasks to review'), findsNothing);
      await database.markCloudPhoto(scope, id, 0, 'original');
      await tester.pumpAndSettle();
      expect(find.text('No sync tasks to review'), findsOneWidget);
      expect(find.text('Original photos pending'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Review sync queues'), findsNothing);
      final signOut = find.widgetWithText(OutlinedButton, 'Sign out');
      await reveal(tester, signOut);
      await tester.tap(signOut);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('Local data stays isolated'), findsOneWidget);
      expect(find.text('Review sync queues'), findsNothing);
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(requestCount, 0);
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
            return http.Response('{}', 503);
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
      expect(find.byType(CheckboxListTile), findsNothing);
      await reveal(tester, find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('person@example.com'), findsOneWidget);
      expect(find.text('my-secret'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 1000));
      await tester.pumpAndSettle();
      expect(find.textContaining('request-1'), findsNothing);
      expect(find.textContaining('Request ID'), findsNothing);
      expect(find.byIcon(Icons.copy_outlined), findsNothing);
      expect(find.textContaining('Check your account'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), 'corrected');
      await tester.pumpAndSettle();
      expect(find.textContaining('Check your account'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('业务错误不带编号，系统故障只展示前八位并复制完整诊断码', (tester) async {
    const id = '01234567-abcdef';
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await mount(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) {
            for (final kind in FailureKind.values) {
              final failure = RanchFailure(kind, requestId: id);
              final notice = identityFailure(context, failure);
              expect(
                notice.showDiagnostic,
                kind == FailureKind.server || kind == FailureKind.unknown,
              );
              expect(
                identityFailureText(context, failure),
                isNot(contains(id)),
              );
            }
            return MoxtonErrorBanner(
              notice: identityFailure(
                context,
                const RanchFailure(FailureKind.server, requestId: id),
              ),
            );
          },
        ),
      ),
      MockClient((_) async => http.Response('', 500)),
    );
    expect(find.textContaining('01234567'), findsOneWidget);
    expect(find.textContaining(id), findsNothing);
    await tester.tap(find.byIcon(Icons.copy_outlined));
    await tester.pumpAndSettle();
    expect(copied, id);
    expect(find.text('Diagnostic code copied'), findsOneWidget);
  });
  testWidgets('反馈提交包含所选分类，修改内容立即清除失败提示', (tester) async {
    Map<String, dynamic>? payload;
    await mount(
      tester,
      const RanchFeedbackPage(),
      MockClient((req) async {
        payload = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          '{"code":"BAD_INPUT","request_id":"ignore-me"}',
          422,
        );
      }),
    );
    await tester.tap(find.text('Hardware'));
    await tester.enterText(find.byType(TextField), 'Device issue');
    await tester.pumpAndSettle();
    final submit = find.byType(MoxtonButton);
    await reveal(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(payload?['category'], 'hardware');
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Updated');
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });
  testWidgets('no ranch onboarding offers create and pending invitation acceptance', (
    tester,
  ) async {
    var joined = false;
    String? submittedCode;
    final container = await mount(
      tester,
      const RanchSelectionPage(),
      MockClient((request) async {
        if (request.url.path.endsWith('/accept-code')) {
          submittedCode =
              (jsonDecode(request.body)
                      as Map<String, dynamic>)['invitation_code']
                  as String;
          joined = true;
          return http.Response(
            '{"ranch":{"id":"ranch","name":"Invited Ranch","time_zone":"Australia/Sydney"},"role":"operator"}',
            200,
          );
        }
        if (request.url.path.endsWith('/me')) {
          return http.Response(
            jsonEncode({
              'id': 'account',
              'active_ranch_id': joined ? 'ranch' : null,
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/ranches')) {
          return http.Response(
            joined
                ? '[{"ranch":{"id":"ranch","name":"Invited Ranch","time_zone":"Australia/Sydney"},"role":"operator"}]'
                : '[]',
            200,
          );
        }
        if (request.url.path.endsWith('/ranch-invitations')) {
          return http.Response(
            joined
                ? '[]'
                : '[{"id":"invite","ranch_name":"Invited Ranch","role":"operator","expires_at":"2027-01-01"}]',
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    // 首次未登录按真实授权失败，随后注入测试会话并手动刷新。
    container.read(ranchAuthSessionProvider.notifier).state = RanchAuthSession(
      userId: 'account',
      accessToken: 'token',
      expiresAt: DateTime.utc(2100),
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('No ranch yet'), findsOneWidget);
    expect(find.text('Create ranch'), findsOneWidget);
    expect(find.text('Invited Ranch'), findsOneWidget);
    expect(find.text('Accept invitation'), findsOneWidget);
    await reveal(tester, find.text('Enter invitation code'));
    await tester.tap(find.text('Enter invitation code'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Enter the 8-character code sent to this account\'s email. The app will switch to that ranch after you join.',
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).last, 'a1b2c3d4');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join a ranch with a code').last);
    await tester.pumpAndSettle();
    expect(submittedCode, 'A1B2C3D4');
    expect(container.read(activeRanchIdProvider), 'ranch');
    expect(find.text('You joined the ranch'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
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
      final placeSearch = find.byKey(
        const ValueKey('ranch-place-search-field'),
      );
      await reveal(tester, placeSearch);
      await tester.enterText(placeSearch, 'Armidale');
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
        await tester.tap(find.text('Create account').first);
        await tester.pumpAndSettle();
        // Registration opens the optional invitation field by default.
        await reveal(tester, find.text('Hide invitation code'));
        expect(find.text('Invitation code'), findsOneWidget);
        await tester.tap(find.text('Hide invitation code'));
        await tester.pumpAndSettle();
        expect(find.text('Invitation code'), findsNothing);
        await tester.tap(find.text('I have an invitation code'));
        await tester.pumpAndSettle();
        expect(find.text('Invitation code'), findsOneWidget);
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
              '${directory.path}/register-invite-${size.width.toInt()}-$scale.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        await reveal(tester, find.text('Create account').last);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      '登录页展示第三方登录分隔线及带标准矢量 Logo 的 Google / Apple 按钮 (${locale.languageCode})',
      (tester) async {
        final cloud = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            if (request.url.path.endsWith('/auth/social')) {
              return http.Response(
                jsonEncode({
                  'enabled': true,
                  'providers': ['google', 'apple'],
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'version': 'v1',
                'privacy_markdown': 'Privacy',
                'terms_markdown': 'Terms',
              }),
              200,
            );
          }),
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
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              home: const RanchSignInPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('social-login-divider')),
          findsOneWidget,
        );
        expect(
          find.text(locale.languageCode == 'zh' ? '第三方登录' : 'Or continue with'),
          findsOneWidget,
        );
        expect(find.byType(MoxtonGoogleLogo), findsOneWidget);
        expect(find.byType(MoxtonAppleLogo), findsOneWidget);

        final googleBtn = find.byKey(const ValueKey('social-login-btn-google'));
        final appleBtn = find.byKey(const ValueKey('social-login-btn-apple'));
        expect(googleBtn, findsOneWidget);
        expect(appleBtn, findsOneWidget);
        expect(tester.getSize(googleBtn).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(appleBtn).height, greaterThanOrEqualTo(48));
        expect(
          find.text(
            locale.languageCode == 'zh'
                ? '使用 Google 登录'
                : 'Continue with Google',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            locale.languageCode == 'zh' ? '使用 Apple 登录' : 'Continue with Apple',
          ),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
