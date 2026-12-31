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
        expect(
          find.byKey(const ValueKey('inventory-quick-add-btn')),
          findsNothing,
        );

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
        final qtyField = find.byKey(const ValueKey('inventory-quantity-field'));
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

  for (final role in const [RanchRole.operator, RanchRole.viewer]) {
    testWidgets('无库存创建权限角色 (${role.name}) 隐藏农资快速新增入口', (tester) async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((_) async => http.Response('[]', 200)),
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ranchDatabaseProvider.overrideWithValue(database),
            cloudHttpClientProvider.overrideWithValue(client),
            activeRanchMembershipProvider.overrideWithValue(
              RanchMembership(
                ranch: const {'id': 'ranch-a', 'name': 'Demo Ranch'},
                role: role,
                effectivePerms: defaultRanchPermissions(role),
              ),
            ),
          ],
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: const Locale('zh', 'CN'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            home: const InventoryApplicationPage(
              scope: scope,
              inventories: [],
              flocks: [
                {'id': 'flock-1', 'name': 'Merino Ewes'},
              ],
              zones: [
                {'id': 'zone-1', 'name': 'North Paddock'},
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('inventory-quick-add-btn')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      '管理员在线快速补录农资成功：严格按规范字段提交、更新本地缓存 cloud:inventories、自动选中并触发 WHP 确认流且保留目标/用量/备注 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final database = RanchDatabase.memory();
        addTearDown(database.close);
        final createdPosts = <Map<String, dynamic>>[];
        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('access'),
          transport: MockClient((request) async {
            if (request.method == 'POST' &&
                request.url.path.endsWith('/inventories')) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              createdPosts.add(body);
              return http.Response(
                jsonEncode({
                  'id': 'inv-new-1',
                  'ranch_id': scope.ranchId,
                  ...body,
                  'is_active': true,
                }),
                201,
              );
            }
            if (request.method == 'POST' &&
                request.url.path.endsWith('/apply')) {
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
              ranchInternetProvider.overrideWith((_) => Stream.value(true)),
              activeRanchMembershipProvider.overrideWithValue(
                RanchMembership(
                  ranch: const {'id': 'ranch-a', 'name': 'Demo Ranch'},
                  role: RanchRole.owner,
                  effectivePerms: defaultRanchPermissions(RanchRole.owner),
                ),
              ),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: const InventoryApplicationPage(
                scope: scope,
                inventories: [
                  {
                    'id': 'inv-old',
                    'name': 'Old Hay',
                    'category': 'FEED',
                    'unit': 'kg',
                    'remaining_qty': 100,
                    'meat_whp_days': 0,
                    'esi_days': 0,
                    'is_active': true,
                  },
                ],
                flocks: [
                  {'id': 'flock-1', 'name': 'Merino Ewes'},
                ],
                zones: [
                  {'id': 'zone-1', 'name': 'North Paddock'},
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(InventoryApplicationPage)),
        );

        // 先在主页面选好目标畜群、填写用量与备注。
        final targetSelect = find.byKey(
          const ValueKey('inventory-target-select'),
        );
        await tester.ensureVisible(targetSelect);
        await tester.tap(targetSelect);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Merino Ewes').last);
        await tester.pumpAndSettle();

        final qtyField = find.byKey(const ValueKey('inventory-quantity-field'));
        await tester.ensureVisible(qtyField);
        await tester.enterText(qtyField, '3.5');

        final notesTrigger = find.byKey(
          const ValueKey('inventory-notes-trigger'),
        );
        await tester.ensureVisible(notesTrigger);
        await tester.tap(notesTrigger);
        await tester.pumpAndSettle();

        final notesField = find.byKey(const ValueKey('inventory-notes-field'));
        await tester.ensureVisible(notesField);
        await tester.enterText(notesField, 'Pre-shearing drench');
        await tester.pumpAndSettle();

        // 点击农资选择器旁的「+ 快速新增」入口。
        final quickAddBtn = find.byKey(
          const ValueKey('inventory-quick-add-btn'),
        );
        expect(quickAddBtn, findsOneWidget);
        expect(tester.getSize(quickAddBtn).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(quickAddBtn);
        await tester.tap(quickAddBtn);
        await tester.pumpAndSettle();

        // 填写全部规范字段并选择有效期。
        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-name')),
          'Cydectin Oral',
        );
        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-unit')),
          'L',
        );
        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-remaining')),
          '20',
        );
        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-batch')),
          'BATCH-2026-09',
        );
        final expiryBtn = find.byKey(const ValueKey('quick-inv-expiry'));
        await tester.ensureVisible(expiryBtn);
        await tester.tap(expiryBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text(locale.languageCode == 'zh' ? '确定' : 'OK'));
        await tester.pumpAndSettle();

        final whpField = find.byKey(const ValueKey('quick-inv-whp'));
        await tester.ensureVisible(whpField);
        await tester.enterText(whpField, '10');
        final esiField = find.byKey(const ValueKey('quick-inv-esi'));
        await tester.ensureVisible(esiField);
        await tester.enterText(esiField, '14');
        final costField = find.byKey(const ValueKey('quick-inv-cost'));
        await tester.ensureVisible(costField);
        await tester.enterText(costField, '42.5');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('quick-inv-submit-btn')));
        await tester.pumpAndSettle();

        // 校验 POST /ranches/:id/inventories 请求字段严格规范。
        expect(createdPosts, hasLength(1));
        final posted = createdPosts.single;
        expect(posted['category'], 'LIVESTOCK_TREATMENT');
        expect(posted['name'], 'Cydectin Oral');
        expect(posted['batch_no'], 'BATCH-2026-09');
        expect(posted['expiry_date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
        expect(posted['unit'], 'L');
        expect(posted['remaining_qty'], 20);
        expect(posted['meat_whp_days'], 10);
        expect(posted['esi_days'], 14);
        expect(posted['cost_per_unit'], 42.5);

        // 校验本地缓存 cloud:inventories 已同步更新（含新旧农资）。
        final cached = await database.readCloudCache(
          scope,
          'cloud:inventories',
        );
        expect(cached, isA<List>());
        final cachedIds = (cached as List).map((e) => (e as Map)['id']).toSet();
        expect(cachedIds, containsAll(['inv-new-1', 'inv-old']));

        // 校验主页面自动选中新药品，触发余量与 WHP/ESI 展示，且未丢失已选目标、用量和备注。
        expect(find.text('Cydectin Oral'), findsOneWidget);
        expect(
          find.text('${strings.text('inventoryRemaining')}: 20 L'),
          findsOneWidget,
        );
        expect(
          find.text(
            strings.text('inventoryWithholding', {'days': 10, 'esi': 14}),
          ),
          findsOneWidget,
        );
        expect(find.text('Merino Ewes'), findsOneWidget);
        expect(tester.widget<TextField>(qtyField).controller?.text, '3.5');
        expect(
          tester.widget<TextField>(notesField).controller?.text,
          'Pre-shearing drench',
        );

        // 进入二次核对确认流，验证 WHP 警告卡与提交 payload。
        final reviewBtn = find.widgetWithText(
          FilledButton,
          strings.text('inventoryReviewApply'),
        );
        await tester.ensureVisible(reviewBtn);
        await tester.tap(reviewBtn);
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.warning_amber_rounded), findsWidgets);
        expect(find.text('Pre-shearing drench'), findsOneWidget);

        final confirmBtn = find.widgetWithText(
          FilledButton,
          strings.text('inventoryConfirmApply'),
        );
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        final history = await database.fieldMutationHistory(scope);
        expect(history, hasLength(1));
        expect(history.single.targetId, 'inv-new-1');
        final payload =
            jsonDecode(history.single.payloadJson) as Map<String, dynamic>;
        expect(payload['target_id'], 'flock-1');
        expect(payload['quantity_used'], 3.5);
        expect(payload['notes'], 'Pre-shearing drench');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('快速补录支持 PADDOCK_INPUT 分类并自动切换分类回选', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = RanchDatabase.memory();
    addTearDown(database.close);
    final posts = <Map<String, dynamic>>[];
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/inventories')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          posts.add(body);
          return http.Response(
            jsonEncode({'id': 'inv-paddock-1', ...body, 'is_active': true}),
            201,
          );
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
          ranchInternetProvider.overrideWith((_) => Stream.value(true)),
          activeRanchMembershipProvider.overrideWithValue(
            RanchMembership(
              ranch: const {'id': 'ranch-a', 'name': 'Demo Ranch'},
              role: RanchRole.admin,
              effectivePerms: defaultRanchPermissions(RanchRole.admin),
            ),
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const InventoryApplicationPage(
            scope: scope,
            inventories: [],
            flocks: [],
            zones: [
              {'id': 'zone-1', 'name': 'East Flat'},
            ],
            initialTargetType: 'ZONE',
            initialTargetId: 'zone-1',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('inventory-quick-add-btn')));
    await tester.pumpAndSettle();

    final unit = find.byKey(const ValueKey('quick-inv-unit'));
    String currentUnit() => tester.widget<TextFormField>(unit).controller!.text;
    Future<void> select(String key) async {
      final chip = find.byKey(ValueKey('quick-inv-$key'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    expect(currentUnit(), 'mL');
    await select('cat-FEED');
    expect(currentUnit(), 'kg');
    final size = tester.getSize(find.byKey(const ValueKey('quick-inv-unit-t')));
    expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    await select('unit-bale');
    await select('cat-LIVESTOCK_TREATMENT');
    expect(currentUnit(), 'bale');
    await tester.enterText(unit, 'custom');
    await select('cat-PADDOCK_INPUT');
    expect(currentUnit(), 'custom');
    await tester.enterText(unit, '');
    await select('cat-FEED');
    expect(currentUnit(), 'kg');
    await select('cat-PADDOCK_INPUT');
    expect(currentUnit(), 'L');
    await select('unit-kg');
    expect(currentUnit(), 'kg');
    await tester.enterText(
      find.byKey(const ValueKey('quick-inv-name')),
      'Superphosphate',
    );
    await tester.enterText(
      find.byKey(const ValueKey('quick-inv-remaining')),
      '500',
    );
    await tester.tap(find.byKey(const ValueKey('quick-inv-submit-btn')));
    await tester.pumpAndSettle();

    expect(posts.single['category'], 'PADDOCK_INPUT');
    expect(find.text('Superphosphate'), findsOneWidget);
    expect(find.text('East Flat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final simulateOffline in const [true, false]) {
    testWidgets(
      '离线及请求失败时弹出清晰错误、不伪造成功、不写脏缓存且关闭后保留原页面状态 (${simulateOffline ? "offline" : "network_error"})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final database = RanchDatabase.memory();
        addTearDown(database.close);
        await database.putCloudCache(scope, 'cloud:inventories', [
          {'id': 'existing-1', 'name': 'Existing Drench'},
        ]);
        var postCount = 0;
        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('access'),
          transport: MockClient((request) async {
            if (request.method == 'POST' &&
                request.url.path.endsWith('/inventories')) {
              postCount++;
              throw http.ClientException('network down');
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
              ranchInternetProvider.overrideWith(
                (_) => Stream.value(!simulateOffline),
              ),
              activeRanchMembershipProvider.overrideWithValue(
                RanchMembership(
                  ranch: const {'id': 'ranch-a', 'name': 'Demo Ranch'},
                  role: RanchRole.owner,
                  effectivePerms: defaultRanchPermissions(RanchRole.owner),
                ),
              ),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: const Locale('zh', 'CN'),
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              home: const InventoryApplicationPage(
                scope: scope,
                inventories: [
                  {
                    'id': 'existing-1',
                    'name': 'Existing Drench',
                    'category': 'LIVESTOCK_TREATMENT',
                    'unit': 'L',
                    'remaining_qty': 5,
                    'meat_whp_days': 7,
                    'esi_days': 7,
                    'is_active': true,
                  },
                ],
                flocks: [
                  {'id': 'flock-1', 'name': 'Merino Ewes'},
                ],
                zones: [],
                initialTargetType: 'FLOCK',
                initialTargetId: 'flock-1',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(InventoryApplicationPage)),
        );
        final qtyField = find.byKey(const ValueKey('inventory-quantity-field'));
        final notesTrigger = find.byKey(
          const ValueKey('inventory-notes-trigger'),
        );
        await tester.ensureVisible(qtyField);
        await tester.enterText(qtyField, '1.5');
        await tester.ensureVisible(notesTrigger);
        await tester.tap(notesTrigger);
        await tester.pumpAndSettle();
        final notesField = find.byKey(const ValueKey('inventory-notes-field'));
        await tester.ensureVisible(notesField);
        await tester.enterText(notesField, 'Keep this note');
        await tester.pumpAndSettle();

        final quickAddBtn = find.byKey(
          const ValueKey('inventory-quick-add-btn'),
        );
        await tester.ensureVisible(quickAddBtn);
        await tester.tap(quickAddBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-name')),
          'Ghost Medicine',
        );
        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-unit')),
          'L',
        );
        await tester.enterText(
          find.byKey(const ValueKey('quick-inv-remaining')),
          '10',
        );
        await tester.tap(find.byKey(const ValueKey('quick-inv-submit-btn')));
        await tester.pumpAndSettle();

        // 弹窗保持打开并给出清晰报错，不伪造成功。
        expect(
          find.byKey(const ValueKey('quick-inv-submit-btn')),
          findsOneWidget,
        );
        if (simulateOffline) {
          expect(postCount, 0);
          expect(
            find.text(strings.text('inventoryQuickOfflineNotice')),
            findsWidgets,
          );
        } else {
          expect(postCount, 1);
          expect(
            find.text(strings.text('inventoryQuickSaveError')),
            findsOneWidget,
          );
        }

        // 校验缓存未被污染。
        final cached =
            await database.readCloudCache(scope, 'cloud:inventories') as List;
        expect(cached, hasLength(1));
        expect((cached.single as Map)['id'], 'existing-1');

        // 关闭快速补录弹窗后，原页面目标畜群、用量和备注完整保留，且未选中失败项。
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Ghost Medicine'), findsNothing);
        expect(find.text('Merino Ewes'), findsOneWidget);
        expect(tester.widget<TextField>(qtyField).controller?.text, '1.5');
        expect(
          tester.widget<TextField>(notesField).controller?.text,
          'Keep this note',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
