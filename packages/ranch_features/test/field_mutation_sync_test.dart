import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/src/field_mutation_sync.dart';
import 'package:ranch_features/src/finance_page.dart';
import 'package:ranch_features/src/field_photo.dart';
import 'package:ranch_features/src/ranch_database_provider.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _TestFinanceStrings extends LocalizationsDelegate<RanchStrings> {
  const _TestFinanceStrings();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';
  @override
  Future<RanchStrings> load(Locale locale) async => const RanchStrings({
    'financeTitle': 'Finance',
    'financeCashOnly': 'Cash only',
    'financeThisMonth': 'This month',
    'financeIncome': 'Income',
    'financeDirectCost': 'Direct costs',
    'financeOverhead': 'Overheads',
    'financeFiscalYear': 'Financial year',
    'financeFiscalYearNet': 'Financial year operating net',
    'financeOperatingNet': 'Operating net',
    'financeExcludesStock': 'Operating results exclude stock valuation.',
    'financeNoPlan': 'No budget plan is available.',
    'financeAddTransaction': 'Add transaction',
  });
  @override
  bool shouldReload(_TestFinanceStrings old) => false;
}

void main() {
  test(
    'fixed asset photo upload returns a photos-compatible private media key',
    () async {
      final temp = await Directory.systemTemp.createTemp('asset-photo-');
      addTearDown(() => temp.delete(recursive: true));
      final photo = File('${temp.path}/asset.png');
      await photo.writeAsBytes([1, 2, 3, 4]);
      final paths = <String>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/photo-uploads')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['content_type'], 'image/png');
            return http.Response(
              jsonEncode({
                'upload_id': 'upload-a',
                'upload_url': 'https://storage.example.test/staging',
                'method': 'PUT',
                'headers': {'Content-Type': 'image/png'},
                'completion_token': 'token-a',
              }),
              201,
            );
          }
          expect(
            request.url.path,
            '/api/v1/ranches/ranch-a/fixed-assets/asset-a/photo-uploads/upload-a/complete',
          );
          return http.Response(
            jsonEncode({
              'photo_id': 'upload-a',
              'object_key': 'verified/fixed-assets/asset-a/upload-a',
            }),
            200,
          );
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((request) async {
          expect(request.url.host, 'storage.example.test');
          expect(request.headers.containsKey('authorization'), false);
          return http.Response('', 200);
        }),
      );
      addTearDown(media.close);
      final key = await uploadFixedAssetPhoto(
        scope: const RanchScope(userId: 'user-a', ranchId: 'ranch-a'),
        assetId: 'asset-a',
        file: photo,
        client: client,
        media: media,
      );
      expect(key, 'verified/fixed-assets/asset-a/upload-a');
      expect(paths, [
        '/api/v1/ranches/ranch-a/fixed-assets/asset-a/photo-uploads',
        '/api/v1/ranches/ranch-a/fixed-assets/asset-a/photo-uploads/upload-a/complete',
      ]);
    },
  );
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');

  for (final offline in [false, true]) {
    test('同步在途时合并新提交，等待重跑且网络失败不自旋 (offline=$offline)', () async {
      final db = RanchDatabase.memory();
      addTearDown(db.close);
      final started = Completer<void>();
      final release = Completer<void>();
      final sent = <String>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          sent.add(jsonDecode(request.body)['client_uuid']);
          if (sent.length == 1) {
            started.complete();
            await release.future;
            if (offline) throw http.ClientException('offline');
          }
          return http.Response('{}', 201);
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport();
      addTearDown(media.close);
      final sync = RanchFieldMutationSync(db, client, media);
      Future<void> enqueue(String id) => db.queueFieldMutation(
        scope,
        mutationId: id,
        kind: 'livestock_movement',
        targetId: 'flock',
        clientUuid: id,
        payload: {'client_uuid': id},
      );
      await enqueue('background');
      final background = sync.sync(scope);
      await started.future;
      await enqueue('first');
      final first = sync.sync(scope);
      await enqueue('second');
      final second = sync.sync(scope);
      var returned = false;
      final waiting = first.then((_) => returned = true);
      await Future<void>.delayed(Duration.zero);
      final early = returned;
      release.complete();
      await Future.wait([
        waiting,
        second,
        background,
      ]).timeout(const Duration(seconds: 3));
      expect(early, isFalse);
      if (offline) {
        expect(sent, ['background']);
        expect((await db.pendingFieldMutations(scope)).map((r) => r.attempts), [
          1,
          0,
          0,
        ]);
        await sync.sync(scope);
      }
      expect(sent, [
        if (offline) 'background',
        'background',
        'first',
        'second',
      ]);
      expect(await db.pendingFieldMutations(scope), isEmpty);
    });
  }

  test('同一轮财务提交按本条回查，重试中断不重复发送，跨牧场同 ID 隔离', () async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    const other = RanchScope(userId: 'user-a', ranchId: 'ranch-b');
    for (final ranch in [scope, other]) {
      await db.queueFieldMutation(
        ranch,
        mutationId: 'first',
        kind: 'finance_transaction',
        targetId: 'first',
        clientUuid: 'first',
        payload: {'client_uuid': 'first'},
      );
    }
    final sent = <String>[];
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((req) async {
        final id = jsonDecode(req.body)['client_uuid'] as String;
        sent.add(id);
        return id == 'first'
            ? http.Response('{"code":"VERSION_CONFLICT"}', 409)
            : http.Response('{}', 503);
      }),
    );
    addTearDown(client.close);
    final media = SignedMediaTransport();
    addTearDown(media.close);
    final result = await RanchFieldMutationSync(db, client, media).submit(
      scope,
      kind: 'finance_transaction',
      targetId: 'second',
      clientUuid: 'second',
      payload: {'client_uuid': 'second'},
    );
    expect(sent, ['first', 'second']);
    expect(result?.clientUuid, 'second');
    expect(result?.status, 'pending');
    expect(result?.attempts, 1);
    expect((await db.fieldMutation(scope, 'first'))?.status, 'failed');
    expect((await db.fieldMutation(other, 'first'))?.status, 'pending');
  });

  test('offline flock movement replays through scoped v2 endpoint', () async {
    final database = RanchDatabase.memory();
    addTearDown(database.close);
    final requests = <http.Request>[];
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);
    final media = SignedMediaTransport(
      transport: MockClient((_) async => http.Response('', 200)),
    );
    addTearDown(media.close);
    await database.queueFieldMutation(
      scope,
      mutationId: 'mutation-a',
      kind: 'livestock_movement',
      targetId: 'flock-a',
      clientUuid: 'stable-client-uuid',
      payload: const {
        'client_uuid': 'stable-client-uuid',
        'event_type': 'BIRTH',
        'headcount_delta': 3,
      },
    );
    await RanchFieldMutationSync(database, client, media).sync(scope);
    expect(
      requests.single.url.path,
      '/api/v1/ranches/ranch-a/flocks/flock-a/movements',
    );
    expect(
      jsonDecode(requests.single.body)['client_uuid'],
      'stable-client-uuid',
    );
    expect(
      (await database.fieldMutationHistory(scope)).single.status,
      'synced',
    );
  });

  test(
    'camera movement actions and task count replay with stable idempotency data',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final requests = <http.Request>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(media.close);
      const actions = ['TRANSFER', 'COUNT_ADJUST', 'SALE', 'PURCHASE'];
      for (var i = 0; i < actions.length; i++) {
        final uuid = 'camera-client-$i';
        await database.queueFieldMutation(
          scope,
          mutationId: 'camera-mutation-$i',
          kind: 'livestock_movement',
          targetId: 'flock-a',
          clientUuid: uuid,
          payload: {
            'client_uuid': uuid,
            'event_type': actions[i],
            'source_ref_type': 'CAMERA_SESSION',
            'source_ref_id': 'camera-a',
            'source_ref_key': 'session-$i',
            if (actions[i] == 'TRANSFER') ...{
              'from_zone_id': 'zone-a',
              'to_zone_id': 'zone-b',
            },
          },
        );
      }
      await database.queueFieldMutation(
        scope,
        mutationId: 'camera-task-mutation',
        kind: 'livestock_movement',
        targetId: 'task-a',
        clientUuid: 'camera-task-client',
        payload: const {
          'operation': 'apply_camera_count',
          'source_ref_id': 'camera-a',
          'source_ref_key': 'session-task',
        },
      );
      await RanchFieldMutationSync(database, client, media).sync(scope);
      expect(requests, hasLength(5));
      for (var i = 0; i < actions.length; i++) {
        expect(
          requests[i].url.path,
          '/api/v1/ranches/ranch-a/flocks/flock-a/movements',
        );
        expect(jsonDecode(requests[i].body)['event_type'], actions[i]);
        expect(jsonDecode(requests[i].body)['client_uuid'], 'camera-client-$i');
      }
      expect(
        requests.last.url.path,
        '/api/v1/ranches/ranch-a/tasks/task-a/apply-camera-count',
      );
      expect(
        (await database.fieldMutationHistory(
          scope,
        )).every((row) => row.status == 'synced'),
        isTrue,
      );
    },
  );

  test('queued asset issue uploads the private photo before reporting', () async {
    final database = RanchDatabase.memory();
    addTearDown(database.close);
    final temp = await Directory.systemTemp.createTemp('ranch-field-photo-');
    addTearDown(() => temp.delete(recursive: true));
    final photo = File('${temp.path}/fault.jpg');
    await photo.writeAsBytes([1, 2, 3, 4, 5]);
    final calls = <String>[];
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        calls.add(request.url.path);
        if (request.url.path.endsWith('/photo-uploads')) {
          return http.Response(
            jsonEncode({
              'upload_id': 'photo-upload-id',
              'upload_url': 'https://storage.example.test/staging',
              'method': 'PUT',
              'headers': {'Content-Type': 'image/jpeg'},
              'completion_token': 'signed-completion-token',
            }),
            201,
          );
        }
        if (request.url.path.endsWith('/complete')) {
          return http.Response(
            jsonEncode({
              'photo_id': 'photo-id',
              'object_key': 'verified/fixed-assets/asset-a/photo-id',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/report-issue')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['client_uuid'], 'stable-issue-id');
          expect(body['photos'], ['verified/fixed-assets/asset-a/photo-id']);
          return http.Response('{}', 200);
        }
        fail('Unexpected request ${request.url.path}');
      }),
    );
    addTearDown(client.close);
    final media = SignedMediaTransport(
      transport: MockClient((request) async {
        expect(request.url.host, 'storage.example.test');
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.bodyBytes, [1, 2, 3, 4, 5]);
        return http.Response('', 200);
      }),
    );
    addTearDown(media.close);
    await database.queueFieldMutation(
      scope,
      mutationId: 'issue-queue-id',
      kind: 'fixed_asset_issue',
      targetId: 'asset-a',
      clientUuid: 'stable-issue-id',
      payload: const {
        'version': 1,
        'client_uuid': 'stable-issue-id',
        'notes': 'Flat tyre',
      },
      photoPaths: [photo.path],
    );
    await RanchFieldMutationSync(database, client, media).sync(scope);
    expect(calls, [
      '/api/v1/ranches/ranch-a/fixed-assets/asset-a/photo-uploads',
      '/api/v1/ranches/ranch-a/fixed-assets/asset-a/photo-uploads/photo-upload-id/complete',
      '/api/v1/ranches/ranch-a/fixed-assets/asset-a/report-issue',
    ]);
    expect(
      (await database.fieldMutationHistory(scope)).single.status,
      'synced',
    );
    expect(await photo.exists(), isFalse);
  });

  test(
    'offline finance entry replays once with its stable client UUID',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final bodies = <Map<String, dynamic>>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          expect(
            request.url.path,
            '/api/v1/ranches/ranch-a/finance/transactions',
          );
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('{}', 201);
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(media.close);
      const clientUuid = 'stable-finance-client-uuid';
      await database.queueFieldMutation(
        scope,
        mutationId: 'finance-queue-a',
        kind: 'finance_transaction',
        targetId: clientUuid,
        clientUuid: clientUuid,
        payload: const {
          'client_uuid': clientUuid,
          'tx_date': '2026-12-24',
          'direction': 'OUT',
          'amount': 23.5,
          'account_id': 'account-a',
          'receipt_photos': <String>[],
        },
      );
      final sync = RanchFieldMutationSync(database, client, media);
      await sync.sync(scope);
      await sync.sync(scope);
      expect(bodies, hasLength(1));
      expect(bodies.single['client_uuid'], clientUuid);
      expect(
        (await database.fieldMutationHistory(scope)).single.status,
        'synced',
      );
    },
  );

  test(
    'finance receipt uploads, completes, then attaches before transaction',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final temp = await Directory.systemTemp.createTemp('finance-receipt-');
      addTearDown(() => temp.delete(recursive: true));
      final photo = File('${temp.path}/invoice.jpg');
      await photo.writeAsBytes([1, 3, 5, 7]);
      final calls = <String>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          calls.add(request.url.path);
          if (request.url.path.endsWith('/receipts/sign-upload')) {
            return http.Response(
              jsonEncode({
                'upload_id': 'receipt-a',
                'upload_url': 'https://storage.example.test/put',
                'method': 'PUT',
                'headers': {'Content-Type': 'image/jpeg'},
                'expires_at': '2026-12-24T00:00:00Z',
                'completion_token': 'completion-token-a',
              }),
              201,
            );
          }
          if (request.url.path.endsWith('/receipts/receipt-a/complete')) {
            expect(
              jsonDecode(request.body)['completion_token'],
              'completion-token-a',
            );
            return http.Response(
              jsonEncode({
                'photo_id': 'receipt-a',
                'object_key': 'verified/finance/ranch-a/receipt-a',
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/finance/transactions')) {
            expect(jsonDecode(request.body)['receipt_photos'], [
              'verified/finance/ranch-a/receipt-a',
            ]);
            return http.Response('{}', 201);
          }
          fail('Unexpected ${request.url.path}');
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((request) async {
          expect(request.url.host, 'storage.example.test');
          expect(request.bodyBytes, [1, 3, 5, 7]);
          calls.add('/object-put');
          return http.Response('', 200);
        }),
      );
      addTearDown(media.close);
      await database.queueFieldMutation(
        scope,
        mutationId: 'finance-photo-queue',
        kind: 'finance_transaction',
        targetId: 'stable-photo-tx',
        clientUuid: 'stable-photo-tx',
        payload: const {
          'client_uuid': 'stable-photo-tx',
          'tx_date': '2026-12-24',
          'direction': 'OUT',
          'amount': 4,
          'account_id': 'account-a',
          'receipt_photos': <String>[],
        },
        photoPaths: [photo.path],
      );
      await RanchFieldMutationSync(database, client, media).sync(scope);
      expect(calls, [
        '/api/v1/ranches/ranch-a/finance/receipts/sign-upload',
        '/object-put',
        '/api/v1/ranches/ranch-a/finance/receipts/receipt-a/complete',
        '/api/v1/ranches/ranch-a/finance/transactions',
      ]);
      expect(
        (await database.fieldMutationHistory(scope)).single.status,
        'synced',
      );
      expect(await photo.exists(), isFalse);
    },
  );

  test('sensitive false redacts labour and all operating net values', () {
    final report = redactFinanceReport({
      'operating_net': 200,
      'budget': {'INCOME': 300, 'LABOUR': 40},
      'actual': {'LABOUR': 30},
      'months': [
        {
          'operating_net': 20,
          'budget': {'LABOUR': 4},
          'actual': {'LABOUR': 3},
        },
      ],
    }, sensitive: false);
    expect(report, isNot(contains('operating_net')));
    expect(report['budget'], {'INCOME': 300});
    expect(report['actual'], isEmpty);
    expect(report['months'], [
      {'budget': <String, dynamic>{}, 'actual': <String, dynamic>{}},
    ]);
  });

  test('read finance permission cannot write', () {
    expect(canWriteFinance({'level': 'read'}), isFalse);
    expect(canWriteFinance({'level': 'operate'}), isTrue);
  });

  testWidgets('read-only budget card renders progress without write action', (
    tester,
  ) async {
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        if (request.url.path.endsWith('/finance/plans')) {
          return http.Response(
            jsonEncode([
              {'id': 'plan-a', 'name': 'Current year'},
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('/operating-bva')) {
          return http.Response(
            jsonEncode({
              'excludes_stock_valuation': true,
              'budget': {'INCOME': 1200},
              'actual': {'INCOME': 600},
              'months': [
                {
                  'month_date': '2026-12-01',
                  'budget': {'INCOME': 100},
                  'actual': {'INCOME': 50},
                },
              ],
            }),
            200,
          );
        }
        fail('Unexpected ${request.url}');
      }),
    );
    addTearDown(client.close);
    const membership = RanchMembership(
      ranch: {'id': 'ranch-a', 'name': 'Ranch'},
      role: RanchRole.viewer,
      effectivePerms: {
        'finance': {'level': 'read', 'sensitive': false},
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWith(
            (ref) => throw StateError('not used in read-only test'),
          ),
          cloudHttpClientProvider.overrideWithValue(client),
          activeRanchMembershipProvider.overrideWith((ref) => membership),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          localizationsDelegates: const [_TestFinanceStrings()],
          supportedLocales: const [Locale('en')],
          home: FinancePage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This month'), findsOneWidget);
    expect(find.text('Financial year'), findsOneWidget);
    expect(find.textContaining('50.00 / 100.00'), findsOneWidget);
    expect(find.text('Add transaction'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('finance:read 缺失时整个财务页保持隐藏脱敏', (tester) async {
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((_) async => fail('Should not fetch without read')),
    );
    addTearDown(client.close);
    const membership = RanchMembership(
      ranch: {'id': 'ranch-a', 'name': 'Ranch'},
      role: RanchRole.viewer,
      effectivePerms: {
        'finance': {'level': 'none', 'sensitive': false},
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWith(
            (ref) => throw StateError('not used'),
          ),
          cloudHttpClientProvider.overrideWithValue(client),
          activeRanchMembershipProvider.overrideWith((ref) => membership),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const FinancePage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonMonthlySwipeCard), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      'Shots 1066 & 1760: 月度预算卡横滑切月 + 现场快速记账支出/收入胶囊联动科目且保留金额 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = RanchDatabase.memory();
        addTearDown(db.close);
        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('access'),
          transport: MockClient((request) async {
            if (request.url.path.endsWith('/finance/plans')) {
              return http.Response(
                jsonEncode([
                  {'id': 'plan-a', 'name': 'FY26-27'},
                ]),
                200,
              );
            }
            if (request.url.path.endsWith('/finance/accounts')) {
              return http.Response(
                jsonEncode([
                  {'id': 'acc-fuel', 'name': 'Fuel', 'section': 'DIRECT_COST'},
                  {
                    'id': 'acc-feed',
                    'name': 'Fodder',
                    'section': 'DIRECT_COST',
                  },
                  {'id': 'acc-labour', 'name': 'Wages', 'section': 'LABOUR'},
                  {'id': 'acc-wool', 'name': 'Wool Sales', 'section': 'INCOME'},
                ]),
                200,
              );
            }
            if (request.url.path.endsWith('/enterprises')) {
              return http.Response(
                jsonEncode([
                  {'id': 'ent-sheep', 'name': 'Merino'},
                ]),
                200,
              );
            }
            if (request.url.path.endsWith('/operating-bva')) {
              return http.Response(
                jsonEncode({
                  'excludes_stock_valuation': true,
                  'operating_net': 9999,
                  'budget': {
                    'INCOME': 3000,
                    'DIRECT_COST': 1000,
                    'LABOUR': 500,
                  },
                  'actual': {'INCOME': 2500, 'DIRECT_COST': 800, 'LABOUR': 400},
                  'months': [
                    {
                      'month_date': '2026-11-01',
                      'operating_net': 400,
                      'budget': {
                        'INCOME': 1000,
                        'DIRECT_COST': 500,
                        'LABOUR': 250,
                      },
                      'actual': {
                        'INCOME': 900,
                        'DIRECT_COST': 450,
                        'LABOUR': 200,
                      },
                    },
                    {
                      'month_date': '2026-12-01',
                      'operating_net': 600,
                      'budget': {
                        'INCOME': 2000,
                        'DIRECT_COST': 500,
                        'LABOUR': 250,
                      },
                      'actual': {
                        'INCOME': 1600,
                        'DIRECT_COST': 650,
                        'LABOUR': 200,
                      },
                    },
                  ],
                }),
                200,
              );
            }
            if (request.url.path.endsWith('/finance/transactions')) {
              return http.Response('{}', 201);
            }
            return http.Response('[]', 200);
          }),
        );
        addTearDown(client.close);

        const membership = RanchMembership(
          ranch: {'id': 'ranch-a', 'name': 'Ranch'},
          role: RanchRole.operator,
          effectivePerms: {
            'finance': {'level': 'operate', 'sensitive': false},
          },
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchDatabaseProvider.overrideWithValue(db),
              cloudHttpClientProvider.overrideWithValue(client),
              activeRanchMembershipProvider.overrideWith((ref) => membership),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: locale.languageCode == 'en',
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const FinancePage(scope: scope),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(FinancePage)),
        );
        // sensitive=false 时绝不展示人工科目或经营净收支。
        expect(find.text(strings.text('financeLabour')), findsNothing);
        expect(find.text(strings.text('financeOperatingNet')), findsNothing);

        // 初始停留在 2026-12，点击上一月或右滑切到 2026-11。
        final decLabel = locale.languageCode == 'zh' ? '2026-12' : '12/2026';
        final novLabel = locale.languageCode == 'zh' ? '2026-11' : '11/2026';
        expect(find.text(decLabel), findsOneWidget);

        await tester.drag(
          find.byType(MoxtonMonthlySwipeCard),
          const Offset(130, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text(novLabel), findsOneWidget);

        // 点击「记一笔」打开单手记账抽屉（Shots 1760）。
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        expect(find.byType(MoxtonDirectionPillToggle), findsOneWidget);
        expect(find.byType(MoxtonCategoryStripPicker), findsOneWidget);
        // LABOUR 科目保持脱敏不可见。
        expect(find.text('Wages'), findsNothing);
        expect(find.text('Fuel'), findsOneWidget);

        // 输入金额后切换「收入」胶囊，保留已填金额并联动切换到收入科目。
        await tester.enterText(find.byType(TextField).first, '88.50');
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(MoxtonDirectionPillToggle),
            matching: find.text(strings.text('financeIncome')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('88.50'), findsOneWidget);
        expect(find.text('Wool Sales'), findsOneWidget);
        expect(find.text('Fuel'), findsNothing);

        // 提交入队并同步完成。
        final saveBtn = find.widgetWithText(FilledButton, strings.text('save'));
        expect(tester.getSize(saveBtn).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        final history = await db.fieldMutationHistory(scope);
        expect(history, hasLength(1));
        expect(find.text(strings.text('fieldMutationSynced')), findsOneWidget);
        final payload = jsonDecode(history.single.payloadJson);
        expect(payload['direction'], 'IN');
        expect(payload['amount'], 88.5);
        expect(payload['account_id'], 'acc-wool');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
