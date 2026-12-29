import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _MemStorage implements RanchKeyValueStorage {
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
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
  late RanchDatabase db;
  late RanchSecureTokenStore store;

  Future<void> seedZone(String id, String name) => db
      .into(db.localZones)
      .insertOnConflictUpdate(
        LocalZonesCompanion.insert(
          accountId: scope.userId,
          ranchId: scope.ranchId,
          zoneId: id,
          name: name,
          version: 1,
          updatedAt: DateTime.utc(2026, 12, 15),
        ),
      );

  setUp(() {
    db = RanchDatabase.memory();
    store = RanchSecureTokenStore(storage: _MemStorage());
  });

  tearDown(() async => db.close());

  group('SN 格式校验与产品码解析', () {
    test('isValidDeviceSn 接受合法编码并拒绝空白与非法字符', () {
      expect(isValidDeviceSn('WA-001'), isTrue);
      expect(isValidDeviceSn('SC_018.A'), isTrue);
      expect(isValidDeviceSn(''), isFalse);
      expect(isValidDeviceSn('WA 001'), isFalse);
      expect(isValidDeviceSn('-WA001'), isFalse);
      expect(isValidDeviceSn('WA@001'), isFalse);
      expect(isValidDeviceSn('A' * 129), isFalse);
    });

    test('inferDeviceProductType 按常见机型前缀推断产品类型', () {
      expect(inferDeviceProductType('WA-001'), DeviceProductType.woolAnalyzer);
      expect(inferDeviceProductType('mc_204'), DeviceProductType.woolAnalyzer);
      expect(inferDeviceProductType('SC-018'), DeviceProductType.aiCamera);
      expect(inferDeviceProductType('CAM-02'), DeviceProductType.aiCamera);
      expect(inferDeviceProductType('EP-100'), DeviceProductType.rfidPrinter);
      expect(inferDeviceProductType('RFID-09'), DeviceProductType.rfidPrinter);
      expect(inferDeviceProductType('DEV-999'), isNull);
    });

    test('parseProductQrCode 支持 JSON / URL / KV / 纯 SN 并拒绝无效文本', () {
      final jsonCode = parseProductQrCode(
        '{"sn":"WA-2026-001","product_type":"wool_analyzer"}',
      );
      expect(jsonCode?.sn, 'WA-2026-001');
      expect(jsonCode?.productType, DeviceProductType.woolAnalyzer);
      expect(jsonCode?.inferredType, isFalse);

      final jsonInferred = parseProductQrCode('{"device_sn":"SC-018"}');
      expect(jsonInferred?.sn, 'SC-018');
      expect(jsonInferred?.productType, DeviceProductType.aiCamera);
      expect(jsonInferred?.inferredType, isTrue);

      final urlCode = parseProductQrCode(
        'https://moxton.com/device?sn=EP-100&type=rfid_printer',
      );
      expect(urlCode?.sn, 'EP-100');
      expect(urlCode?.productType, DeviceProductType.rfidPrinter);
      expect(urlCode?.inferredType, isFalse);

      final kvCode = parseProductQrCode('SN:WA-088');
      expect(kvCode?.sn, 'WA-088');
      expect(kvCode?.productType, DeviceProductType.woolAnalyzer);

      final kvTyped = parseProductQrCode('SN=DEV-42;TYPE=ai_camera');
      expect(kvTyped?.sn, 'DEV-42');
      expect(kvTyped?.productType, DeviceProductType.aiCamera);
      expect(kvTyped?.inferredType, isFalse);

      final plainCode = parseProductQrCode('WA-009');
      expect(plainCode?.sn, 'WA-009');
      expect(plainCode?.productType, DeviceProductType.woolAnalyzer);
      expect(plainCode?.inferredType, isTrue);

      expect(parseProductQrCode('https://example.com/no-sn'), isNull);
      expect(parseProductQrCode('{"foo":"bar"}'), isNull);
      expect(parseProductQrCode('hello world'), isNull);
      expect(parseProductQrCode('   '), isNull);
    });
  });

  group('RanchAddDevicePage 交互与接口契约', () {
    Widget buildHarness({
      required CloudHttpClient client,
      RanchRole role = RanchRole.owner,
      Locale locale = const Locale('en', 'AU'),
      String? initialSn,
      DeviceProductType? initialProductType,
      Future<ParsedProductCode?> Function(BuildContext)? onScanProductCode,
      bool allowDevMock = false,
      double textScale = 1.0,
    }) => ProviderScope(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        ranchSecureTokenStoreProvider.overrideWithValue(store),
        cloudHttpClientProvider.overrideWithValue(client),
        ranchCloudAuthorizedProvider.overrideWith((_) => true),
        ranchAuthSessionProvider.overrideWith(
          (_) => RanchAuthSession(
            userId: scope.userId,
            accessToken: 'token',
            expiresAt: DateTime.utc(2100),
          ),
        ),
        activeRanchIdProvider.overrideWith((_) => scope.ranchId),
        ranchMembershipsProvider.overrideWith(
          (_) => [
            RanchMembership(
              ranch: {'id': scope.ranchId, 'name': 'Moxton Station'},
              role: role,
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
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: RanchAddDevicePage(
          scope: scope,
          initialSn: initialSn,
          initialProductType: initialProductType,
          onScanProductCode: onScanProductCode,
          allowDevMock: allowDevMock,
        ),
      ),
    );

    testWidgets('手动输入 SN 码并关联到指定分区，提交无 claim_proof 的 JSON 契约', (tester) async {
      await seedZone('z1', 'North paddock');
      await seedZone('z2', 'South paddock');

      Map<String, dynamic>? postBody;
      final serverDevices = <Map<String, dynamic>>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => RanchAuthSession(
          userId: scope.userId,
          accessToken: 'token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/api/v1/ranches/ranch-a/devices') {
            postBody = jsonDecode(request.body) as Map<String, dynamic>;
            final created = {
              'id': 'dev-wa-1',
              'ranch_id': scope.ranchId,
              'device_sn': postBody!['device_sn'],
              'product_type': postBody!['product_type'],
              'name': postBody!['name'],
              'zone_id': postBody!['zone_id'],
              'status': 'active',
            };
            serverDevices.add(created);
            return http.Response(jsonEncode(created), 201);
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/ranches/ranch-a/devices') {
            return http.Response(jsonEncode(serverDevices), 200);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.close);

      await tester.pumpWidget(buildHarness(client: client));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'WA-2026-01');
      await tester.pump();
      await tester.tap(find.byType(MoxtonSelectField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('North paddock').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(postBody, {
        'device_sn': 'WA-2026-01',
        'product_type': 'wool_analyzer',
        'name': 'WA-2026-01',
        'zone_id': 'z1',
      });
      expect(postBody!.containsKey('claim_proof'), isFalse);

      final cached = await findLocalDeviceBySn(
        database: db,
        scope: scope,
        sn: 'WA-2026-01',
      );
      expect(cached, isNotNull);
      expect(cached!.zoneId, 'z1');
      expect(cached.productType, 'wool_analyzer');
    });

    testWidgets('支持暂不关联分区、机型自动推断、扫码回填与 409 冲突提示', (tester) async {
      Map<String, dynamic>? postBody;
      var returnConflict = false;
      final serverDevices = <Map<String, dynamic>>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => RanchAuthSession(
          userId: scope.userId,
          accessToken: 'token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/api/v1/ranches/ranch-a/devices') {
            if (returnConflict) {
              return http.Response(
                jsonEncode({'code': 'DEVICE_CLAIM_CONFLICT'}),
                409,
              );
            }
            postBody = jsonDecode(request.body) as Map<String, dynamic>;
            final created = {
              'id': 'dev-sc-1',
              'ranch_id': scope.ranchId,
              'device_sn': postBody!['device_sn'],
              'product_type': postBody!['product_type'],
              'name': postBody!['name'],
              'zone_id': postBody!['zone_id'],
              'status': 'active',
            };
            serverDevices.add(created);
            return http.Response(jsonEncode(created), 201);
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/ranches/ranch-a/devices') {
            return http.Response(jsonEncode(serverDevices), 200);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        buildHarness(
          client: client,
          onScanProductCode: (_) async => const ParsedProductCode(
            sn: 'SC-018',
            productType: DeviceProductType.aiCamera,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 扫码回填 SN 与机型。
      await tester.tap(find.byTooltip('Scan SN'));
      await tester.pumpAndSettle();
      expect(find.text('SC-018'), findsOneWidget);

      // 409 冲突返回清晰错误提示。
      returnConflict = true;
      await tester.scrollUntilVisible(
        find.byType(FilledButton),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This serial number is already linked to another farm or device type.',
        ),
        findsOneWidget,
      );

      // 暂不关联分区 + 自定义名称成功提交。
      returnConflict = false;
      await tester.enterText(find.byType(TextField).at(1), 'South Gate');
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This serial number is already linked to another farm or device type.',
        ),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        find.byType(FilledButton),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(postBody, {
        'device_sn': 'SC-018',
        'product_type': 'ai_camera',
        'name': 'South Gate',
        'zone_id': null,
      });
    });

    test('数羊仪被服务端拒绝后不能用调试模拟绑定获得控制权', () async {
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        credentials: const CloudCredential('test'),
        transport: MockClient(
          (_) async => http.Response('{"code":"VALIDATION_ERROR"}', 400),
        ),
      );
      addTearDown(client.close);
      await expectLater(
        bindDeviceBySn(
          database: db,
          client: client,
          scope: scope,
          sn: 'SC-018',
          productType: DeviceProductType.aiCamera,
          name: 'SC-018',
          zoneId: null,
          isAuthorized: true,
          allowDevMock: true,
        ),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.validation,
          ),
        ),
      );
      expect(
        await findLocalDeviceBySn(database: db, scope: scope, sn: 'SC-018'),
        isNull,
      );
    });

    testWidgets('旧后端缺少 SN 直绑接口返回 400 时，debug 模拟模式自动降级并持久化到本地缓存', (
      tester,
    ) async {
      await seedZone('z1', 'North paddock');
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => RanchAuthSession(
          userId: scope.userId,
          accessToken: 'token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'code': 'VALIDATION_ERROR',
              'message': 'claim_proof is required',
            }),
            400,
          ),
        ),
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        buildHarness(
          client: client,
          allowDevMock: true,
          initialSn: 'EP-100',
          initialProductType: DeviceProductType.rfidPrinter,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      final cached = await findLocalDeviceBySn(
        database: db,
        scope: scope,
        sn: 'EP-100',
      );
      expect(cached, isNotNull);
      expect(cached!.productType, 'rfid_printer');
      expect(cached.zoneId, isNull);

      final record = await findCachedDeviceRecord(
        database: db,
        scope: scope,
        sn: 'EP-100',
      );
      expect(record?['id'], 'mock-ranch-a-ep-100');
      expect(isMockDeviceId(record?['id'] as String?), isTrue);

      await updateMockDeviceLocally(
        database: db,
        scope: scope,
        sn: 'EP-100',
        zoneId: 'z1',
      );
      final moved = await findLocalDeviceBySn(
        database: db,
        scope: scope,
        sn: 'EP-100',
      );
      expect(moved?.zoneId, 'z1');
    });

    testWidgets('operator 角色显示无权限提示且禁用提交按钮', (tester) async {
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => null,
        transport: MockClient((_) async => http.Response('{}', 500)),
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        buildHarness(client: client, role: RanchRole.operator),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Only farm owners or admins can add devices.'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byType(FilledButton),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);
    });

    testWidgets('设备管理页不再显示 claim_proof 输入框，直接按 SN 关联未认领设备', (tester) async {
      await seedZone('z1', 'North paddock');
      Map<String, dynamic>? postBody;
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => RanchAuthSession(
          userId: scope.userId,
          accessToken: 'token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: MockClient((request) async {
          if (request.method == 'POST') {
            postBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'id': 'dev-u-1',
                'ranch_id': scope.ranchId,
                'device_sn': 'WA-002',
                'product_type': 'wool_analyzer',
                'name': 'WA-002',
                'zone_id': null,
                'status': 'active',
              }),
              201,
            );
          }
          return http.Response(jsonEncode(const []), 200);
        }),
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ranchDatabaseProvider.overrideWithValue(db),
            ranchSecureTokenStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWithValue(client),
            ranchCloudAuthorizedProvider.overrideWith((_) => true),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: scope.userId,
                accessToken: 'token',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => scope.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => const [
                RanchMembership(
                  ranch: {'id': 'ranch-a', 'name': 'Moxton Station'},
                  role: RanchRole.owner,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: const Locale('en', 'AU'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            home: const RanchDeviceManagementPage(scope: scope, sn: 'WA-002'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Device proof code'), findsNothing);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(postBody, isNotNull);
      expect(postBody!['device_sn'], 'WA-002');
      expect(postBody!.containsKey('claim_proof'), isFalse);
    });

    testWidgets('360dp 窄屏与 1.3x 字体缩放下中英文布局均无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedZone('z1', '北区一号草场');
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => null,
        transport: MockClient((_) async => http.Response('{}', 500)),
      );
      addTearDown(client.close);

      for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
        await tester.pumpWidget(
          buildHarness(
            client: client,
            locale: locale,
            textScale: 1.3,
            onScanProductCode: (_) async => null,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('添加设备中心展示复刻手机雷达动画、双快捷入口与3款真实硬件，并在绑定后展示闭环引导', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await seedZone('z1', '北区一号草场');
      String? openedSn;
      final serverDevices = <Map<String, dynamic>>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.moxton.test'),
        session: () => RanchAuthSession(
          userId: scope.userId,
          accessToken: 'token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path == '/api/v1/ranches/ranch-a/devices') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final created = {
              'id': 'dev-hub-1',
              'ranch_id': scope.ranchId,
              'device_sn': body['device_sn'],
              'product_type': body['product_type'],
              'name': body['name'],
              'zone_id': body['zone_id'],
              'status': 'active',
            };
            serverDevices.add(created);
            return http.Response(jsonEncode(created), 201);
          }
          if (request.method == 'GET' &&
              request.url.path == '/api/v1/ranches/ranch-a/devices') {
            return http.Response(jsonEncode(serverDevices), 200);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ranchDatabaseProvider.overrideWithValue(db),
            ranchSecureTokenStoreProvider.overrideWithValue(store),
            cloudHttpClientProvider.overrideWithValue(client),
            ranchCloudAuthorizedProvider.overrideWith((_) => true),
            ranchAuthSessionProvider.overrideWith(
              (_) => RanchAuthSession(
                userId: scope.userId,
                accessToken: 'token',
                expiresAt: DateTime.utc(2100),
              ),
            ),
            activeRanchIdProvider.overrideWith((_) => scope.ranchId),
            ranchMembershipsProvider.overrideWith(
              (_) => const [
                RanchMembership(
                  ranch: {'id': 'ranch-a', 'name': '莫克斯顿牧场'},
                  role: RanchRole.owner,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            theme: moxtonTheme(),
            locale: const Locale('zh', 'CN'),
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: RanchAddDeviceHubPage(
              scope: scope,
              initialZoneId: 'z1',
              scanDuration: const Duration(milliseconds: 300),
              onScanProductCode: (_) async => const ParsedProductCode(
                sn: 'SC-088',
                productType: DeviceProductType.aiCamera,
              ),
              onOpenBoundDevice: (_, device) async {
                openedSn = device['device_sn'] as String?;
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(MoxtonPhoneRadar), findsOneWidget);
      expect(find.text('发现的设备'), findsOneWidget);
      expect(find.text('扫码添加'), findsOneWidget);
      expect(find.text('手动输入 SN'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 点击扫码添加，自动预填 SN 与数羊仪机型进入确认页。
      await tester.tap(find.text('扫码添加'));
      await tester.pumpAndSettle();
      expect(find.byType(RanchAddDevicePage), findsOneWidget);
      expect(find.text('SC-088'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('确认添加'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('确认添加'));
      await tester.pumpAndSettle();

      // 绑定成功后展示闭环引导抽屉，点「立即使用」回调打开该设备。
      expect(find.text('设备已添加'), findsOneWidget);
      expect(find.text('立即使用'), findsOneWidget);
      await tester.tap(find.text('立即使用'));
      await tester.pumpAndSettle();
      expect(openedSn, 'SC-088');
    });
  });
}
