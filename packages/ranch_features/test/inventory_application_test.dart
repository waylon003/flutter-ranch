import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_features/src/inventory_application_sheet.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');

  test('inventory model accepts redacted costs and keeps WHP and ESI days', () {
    final redacted = FarmInventory.fromJson({
      'id': 'feed-a',
      'name': 'Hay',
      'category': 'FEED',
      'remaining_qty': 42.5,
      'unit': 'kg',
      'meat_whp_days': 0,
      'esi_days': 2,
    });
    expect(redacted.costPerUnit, isNull);
    expect(redacted.isFeed, isTrue);
    expect(redacted.esiDays, 2);
    final visible = FarmInventory.fromJson({
      'id': 'medicine-a',
      'name': 'Drench',
      'category': 'LIVESTOCK_TREATMENT',
      'remaining_qty': 8,
      'unit': 'L',
      'cost_per_unit': 50,
      'meat_whp_days': 14,
      'esi_days': 21,
    });
    expect(visible.costPerUnit, 50);
    expect(visible.meatWhpDays, 14);
  });

  test(
    'offline inventory application replays stable client UUID once',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final requests = <http.Request>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 201);
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(media.close);
      const uuid = 'stable-inventory-client-uuid';
      await database.queueFieldMutation(
        scope,
        mutationId: 'inventory-queue-a',
        kind: 'livestock_movement',
        targetId: 'inventory-a',
        clientUuid: uuid,
        payload: const {
          'operation': 'inventory_apply',
          'client_uuid': uuid,
          'target_type': 'FLOCK',
          'target_id': 'flock-a',
          'applied_date': '2026-12-24',
          'quantity_used': 2.5,
        },
      );
      final sync = RanchFieldMutationSync(database, client, media);
      await sync.sync(scope);
      await sync.sync(scope);
      expect(requests, hasLength(1));
      expect(
        requests.single.url.path,
        '/api/v1/ranches/ranch-a/inventories/inventory-a/apply',
      );
      expect(jsonDecode(requests.single.body)['client_uuid'], uuid);
      expect(
        (await database.fieldMutationHistory(scope)).single.status,
        'synced',
      );
    },
  );

  test(
    '409 insufficient stock is stored as a visible queue conflict reason',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient(
          (_) async =>
              http.Response(jsonEncode({'code': 'INSUFFICIENT_STOCK'}), 409),
        ),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(media.close);
      await database.queueFieldMutation(
        scope,
        mutationId: 'inventory-conflict-a',
        kind: 'livestock_movement',
        targetId: 'inventory-a',
        clientUuid: 'inventory-conflict-client',
        payload: const {
          'operation': 'inventory_apply',
          'client_uuid': 'inventory-conflict-client',
          'target_type': 'ZONE',
          'target_id': 'zone-a',
          'applied_date': '2026-12-24',
          'quantity_used': 200,
        },
      );
      await RanchFieldMutationSync(database, client, media).sync(scope);
      final row = (await database.fieldMutationHistory(scope)).single;
      expect(row.status, 'failed');
      expect(row.errorCode, 'INSUFFICIENT_STOCK');
    },
  );

  for (final (locale, status, message, toast) in const [
    (Locale('zh', 'CN'), 'synced', '已提交并同步', MoxtonToastType.success),
    (Locale('en', 'AU'), 'synced', 'Saved and synced', MoxtonToastType.success),
    (Locale('zh', 'CN'), 'pending', '已暂存本地，联网后自动同步', MoxtonToastType.info),
    (
      Locale('en', 'AU'),
      'pending',
      'Saved locally; will sync when online',
      MoxtonToastType.info,
    ),
    (Locale('zh', 'CN'), 'failed', '库存不足。请检查这条待处理施用记录。', MoxtonToastType.error),
  ]) {
    testWidgets(
      'Shots 1402: M7-C 施药剂量确认支持录入↔确认共享锚点变形、校验保活、返回保留剂量与红标 W 停药期高亮 (${locale.languageCode} $status)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final database = RanchDatabase.memory();
        addTearDown(database.close);
        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('access'),
          transport: MockClient((request) async {
            if (request.url.path.endsWith('/inventories')) {
              return http.Response(
                jsonEncode([
                  {
                    'id': 'med-1',
                    'name': 'Ivermectin Drench',
                    'category': 'LIVESTOCK_TREATMENT',
                    'remaining_qty': 10.0,
                    'unit': 'L',
                    'cost_per_unit': 50.0,
                    'meat_whp_days': 14,
                    'esi_days': 21,
                    'is_active': true,
                  },
                ]),
                200,
              );
            }
            if (request.url.path.endsWith('/flocks')) {
              return http.Response(
                jsonEncode([
                  {'id': 'flock-1', 'name': 'Merino Ewes'},
                ]),
                200,
              );
            }
            if (request.url.path.endsWith('/zones')) {
              return http.Response('[]', 200);
            }
            if (request.url.path.endsWith('/apply')) {
              if (status == 'pending') throw http.ClientException('offline');
              if (status == 'failed') {
                return http.Response('{"code":"INSUFFICIENT_STOCK"}', 409);
              }
              return http.Response('{}', 201);
            }
            return http.Response('[]', 200);
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchDatabaseProvider.overrideWithValue(database),
              cloudHttpClientProvider.overrideWithValue(client),
              activeRanchMembershipProvider.overrideWithValue(
                const RanchMembership(
                  ranch: {'id': 'ranch-a', 'name': 'Demo Ranch'},
                  role: RanchRole.operator,
                  effectivePerms: {
                    'asset': {'level': 'operate'},
                    'finance': {'level': 'read', 'sensitive': false},
                  },
                ),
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
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => Center(
                    child: FilledButton(
                      onPressed: () =>
                          showInventoryApplicationSheet(context, ref, scope),
                      child: const Text('OPEN_DOSING'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OPEN_DOSING'));
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(MoxtonValueConfirmMorph)),
        );
        expect(find.byType(MoxtonValueConfirmMorph), findsOneWidget);

        // 未选药品直接点下一步，展示内联校验提示。
        final reviewBtn = find.widgetWithText(
          FilledButton,
          strings.text('inventoryReviewApply'),
        );
        expect(tester.getSize(reviewBtn).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(reviewBtn);
        await tester.tap(reviewBtn);
        await tester.pumpAndSettle();
        expect(find.text(strings.text('inventorySelectItem')), findsOneWidget);

        // 选择药品与羊群，并验证 sensitive=false 隐藏单位成本。
        final itemDropdown = find.byType(MoxtonSelectField<String>).first;
        await tester.ensureVisible(itemDropdown);
        await tester.tap(itemDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ivermectin Drench').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('50.0'), findsNothing);

        final targetDropdown = find.byType(MoxtonSelectField<String>).at(1);
        await tester.ensureVisible(targetDropdown);
        await tester.tap(targetDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Merino Ewes').last);
        await tester.pumpAndSettle();

        // 输入非法剂量 0 触发校验提示，再改为有效剂量 2.5 进入确认态。
        final qtyField = find.byType(TextField);
        await tester.ensureVisible(qtyField);
        await tester.enterText(qtyField, '0');
        await tester.pumpAndSettle();
        await tester.ensureVisible(reviewBtn);
        await tester.tap(reviewBtn);
        await tester.pumpAndSettle();
        expect(
          find.text(strings.text('inventoryInvalidQuantity')),
          findsOneWidget,
        );

        await tester.ensureVisible(qtyField);
        await tester.enterText(qtyField, '2.5');
        await tester.pumpAndSettle();
        await tester.ensureVisible(reviewBtn);
        await tester.tap(reviewBtn);
        await tester.pumpAndSettle();

        // 确认态展示红标 W 停药期高亮和 48dp 返回修改/确认按钮。
        expect(
          find.text(strings.text('inventoryConfirmApply')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.warning_amber_rounded), findsWidgets);

        // 返回修改态保留已填剂量 2.5。
        final backBtn = find.text(strings.text('morphBackToEdit'));
        await tester.ensureVisible(backBtn);
        await tester.tap(backBtn);
        await tester.pumpAndSettle();
        expect(find.text('2.5'), findsOneWidget);

        // 再次切到确认态并提交入队。
        await tester.ensureVisible(reviewBtn);
        await tester.tap(reviewBtn);
        await tester.pumpAndSettle();
        final confirmBtn = find.widgetWithText(
          FilledButton,
          strings.text('inventoryConfirmApply'),
        );
        expect(tester.getSize(confirmBtn).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        final history = await database.fieldMutationHistory(scope);
        expect(history, hasLength(1));
        expect(history.single.status, status);
        expect(find.text(message), findsOneWidget);
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Icon),
          ),
        );
        expect(icon.icon, toast.icon);
        expect(icon.color, toast.color);
        expect(find.textContaining('离线队列'), findsNothing);
        if (status != 'synced') {
          expect(find.text(strings.text('fieldMutationSynced')), findsNothing);
        }
        expect(jsonDecode(history.single.payloadJson)['quantity_used'], 2.5);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
