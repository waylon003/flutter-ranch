import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const _scope = RanchScope(userId: 'user-sync', ranchId: 'ranch-sync');

void main() {
  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      'Shots 1605: 全局离线同步胶囊、展开抽屉与步进队列展示进度、照片、409/网络失败原因与重试 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = RanchDatabase.memory();
        addTearDown(db.close);

        // 1. 已完成的现场记录（应显示对勾、变暗与删除线）。
        await db.queueFieldMutation(
          _scope,
          mutationId: 'm-synced',
          kind: 'finance_transaction',
          targetId: 'tx-synced',
          clientUuid: 'uuid-synced',
          payload: const {
            'direction': 'OUT',
            'amount': 45.0,
            'receipt_photos': ['verified/r1'],
          },
          photoPaths: const ['/tmp/r1.jpg'],
        );
        await db.finishFieldMutation(_scope, 'm-synced', status: 'synced');

        // 2. 进行中/待传项（含照片上传进度 1/2，焦点应落在此项）。
        await db.queueFieldMutation(
          _scope,
          mutationId: 'm-pending',
          kind: 'fixed_asset_issue',
          targetId: 'asset-1',
          clientUuid: 'uuid-pending',
          payload: const {
            'notes': 'Broken pump seal',
            'photos': ['verified/p1'],
          },
          photoPaths: const ['/tmp/p1.jpg', '/tmp/p2.jpg'],
        );

        // 3. HTTP 409 库存不足冲突项。
        await db.queueFieldMutation(
          _scope,
          mutationId: 'm-409',
          kind: 'livestock_movement',
          targetId: 'inv-1',
          clientUuid: 'uuid-409',
          payload: const {'operation': 'inventory_apply', 'quantity_used': 500},
        );
        await db.finishFieldMutation(
          _scope,
          'm-409',
          status: 'failed',
          errorCode: 'INSUFFICIENT_STOCK',
        );

        // 4. 网络超时重试项（点击重试后重新发送并同步完成）。
        await db.queueFieldMutation(
          _scope,
          mutationId: 'm-net',
          kind: 'farm_note',
          targetId: 'new',
          clientUuid: 'uuid-net',
          payload: const {
            'note_date': '2026-12-25',
            'note_type': 'NOTE',
            'title': 'Check south dam',
            'content': 'Water low',
            'rainfall_mm': null,
          },
        );
        await db.recordFieldRetry(_scope, 'm-net', 'FIELD_SYNC_RETRY');

        var retryRequests = 0;
        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            retryRequests++;
            if (request.url.path.endsWith('/notes') &&
                request.method == 'GET') {
              return http.Response('[]', 200);
            }
            if (request.url.path.endsWith('/notes') &&
                request.method == 'POST') {
              return http.Response('{}', 201);
            }
            // asset-1 仍保持网络错误，确保队列继续可见。
            throw http.ClientException('offline');
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchDatabaseProvider.overrideWithValue(db),
              cloudHttpClientProvider.overrideWithValue(client),
              ranchInternetProvider.overrideWith((_) => Stream.value(true)),
              ranchAuthSessionProvider.overrideWith(
                (_) => RanchAuthSession(
                  userId: _scope.userId,
                  accessToken: 'token',
                  expiresAt: DateTime.utc(2100),
                ),
              ),
              activeRanchIdProvider.overrideWith((_) => _scope.ranchId),
              ranchMembershipsProvider.overrideWith(
                (_) => const [
                  RanchMembership(
                    ranch: {'id': 'ranch-sync', 'name': 'Sync Ranch'},
                    role: RanchRole.owner,
                    effectivePerms: {
                      'asset': {'level': 'admin'},
                      'task': {'level': 'admin', 'scope': 'all'},
                      'finance': {'level': 'admin', 'sensitive': true},
                    },
                  ),
                ],
              ),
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
              home: const Scaffold(
                body: Center(child: RanchSyncQueuePill(scope: _scope)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pill = find.byType(MoxtonSyncQueuePill);
        expect(pill, findsOneWidget);
        expect(tester.getSize(pill).height, greaterThanOrEqualTo(48));
        expect(find.text('1/4'), findsOneWidget);

        // 点击轻量胶囊展开明细抽屉。
        await tester.tap(pill);
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(tester.element(pill));
        expect(find.byType(MoxtonSyncStepList), findsOneWidget);
        expect(find.text('Broken pump seal'), findsOneWidget);
        expect(
          find.text(
            strings.text('syncQueuePhotosProgress', {
              'uploaded': 1,
              'total': 2,
            }),
          ),
          findsOneWidget,
        );
        expect(find.text('409'), findsOneWidget);
        expect(
          find.text(strings.text('inventoryInsufficientStock')),
          findsOneWidget,
        );
        expect(find.text('NET'), findsOneWidget);
        expect(
          find.text(strings.text('syncQueueReasonNetwork')),
          findsOneWidget,
        );

        // 点击全局重试按钮触发重放，验证重试入口生效且无异常。
        final retryBtn = find.text(strings.text('cloudRetry'));
        await tester.ensureVisible(retryBtn);
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();
        expect(retryRequests, greaterThanOrEqualTo(1));

        // 从抽屉底部跳转完整队列页。
        await tester.tap(find.text(strings.text('syncQueueOpenFull')));
        await tester.pumpAndSettle();
        expect(find.byType(RanchCloudQueuePage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RanchSyncQueuePill 离线模式自动浮现（含 0 待同步与待同步态），在线空闲自动隐藏 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = RanchDatabase.memory();
        addTearDown(db.close);

        Future<void> mountPill({required bool online}) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                ranchDatabaseProvider.overrideWithValue(db),
                ranchInternetProvider.overrideWith((_) => Stream.value(online)),
              ],
              child: MaterialApp(
                theme: moxtonTheme(),
                locale: locale,
                supportedLocales: ranchSupportedLocales,
                localizationsDelegates: ranchLocalizationsDelegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    disableAnimations: true,
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: child!,
                ),
                home: const Scaffold(
                  body: Center(child: RanchSyncQueuePill(scope: _scope)),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 1. 在线且无待同步/失败项时自动隐藏。
        await mountPill(online: true);
        expect(find.byType(MoxtonSyncQueuePill), findsNothing);

        // 2. 纯离线且 0 待同步时浮现紧凑离线模式胶囊（不显示 0/0）。
        await mountPill(online: false);
        final offlinePill = find.byKey(
          const ValueKey('global-sync-queue-pill'),
        );
        expect(offlinePill, findsOneWidget);
        expect(tester.getSize(offlinePill).height, greaterThanOrEqualTo(48));
        final strings = RanchStrings.of(tester.element(offlinePill));
        expect(find.text(strings.text('syncQueuePillOffline')), findsOneWidget);
        expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
        expect(find.text('0/0'), findsNothing);

        // 3. 离线且存在待同步项时切换为「离线 · 待同步 N 项」并展示进度。
        await db.queueFieldMutation(
          _scope,
          mutationId: 'offline-m1',
          kind: 'farm_note',
          targetId: 'note-1',
          clientUuid: 'offline-uuid-1',
          payload: const {'title': 'Fence check'},
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            strings.text('syncQueuePillOfflinePending', {'pending': 1}),
          ),
          findsOneWidget,
        );
        expect(find.text('0/1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
