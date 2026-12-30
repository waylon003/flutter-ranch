import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  const scope = RanchScope(userId: 'user-assets', ranchId: 'ranch-assets');

  late RanchDatabase db;

  setUp(() => db = RanchDatabase.memory());
  tearDown(() async => db.close());

  Widget buildPage({
    required CloudHttpClient client,
    Locale locale = const Locale('zh', 'CN'),
    Widget? home,
  }) => ProviderScope(
    overrides: [
      ranchDatabaseProvider.overrideWithValue(db),
      cloudHttpClientProvider.overrideWithValue(client),
      activeRanchScopeProvider.overrideWithValue(scope),
      activeRanchMembershipProvider.overrideWithValue(
        const RanchMembership(
          ranch: {'id': 'ranch-assets', 'name': 'Glenwood'},
          role: RanchRole.owner,
          effectivePerms: {
            'asset': {'level': 'admin'},
            'finance': {'level': 'admin', 'sensitive': true},
            'task': {'level': 'admin', 'scope': 'all'},
          },
        ),
      ),
    ],
    child: MaterialApp(
      theme: moxtonTheme(),
      locale: locale,
      supportedLocales: ranchSupportedLocales,
      localizationsDelegates: ranchLocalizationsDelegates,
      home: home ?? const FixedAssetsPage(scope: scope),
    ),
  );

  testWidgets('固定资产与畜群滚动时保留页签，两类卡片分隔且不再加载行情', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var marketRequests = 0;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/market/livestock-indicators')) marketRequests++;
        final assets = path.endsWith('/fixed-assets');
        return http.Response(
          jsonEncode([
            if (assets || path.endsWith('/flocks'))
              for (var i = 0; i < 12; i++)
                {
                  'id': 'id-$i',
                  'name': assets ? 'Shed $i' : 'Merino $i',
                  if (assets) 'asset_group': 'BUILDING',
                  if (!assets) 'species': 'SHEEP',
                  if (!assets) 'quantity': 60,
                },
          ]),
          200,
        );
      }),
    );
    addTearDown(client.close);
    await tester.pumpWidget(buildPage(client: client));
    await tester.pumpAndSettle();
    final tabs = find.byType(SegmentedButton<String>);
    final original = tester.getRect(tabs);
    expect(
      tester.getSize(find.byKey(const ValueKey('asset-cover-id-0'))),
      const Size.square(56),
    );
    expect(find.byKey(const ValueKey('asset-row-id-0')), findsOneWidget);
    for (final prefix in ['Shed', 'Merino']) {
      final first = find.widgetWithText(MoxtonCard, '$prefix 0');
      final second = find.widgetWithText(MoxtonCard, '$prefix 1');
      expect(
        tester.getTopLeft(second).dy - tester.getBottomLeft(first).dy,
        MoxtonSpacing.tight,
      );
      expect(
        tester.widget<MoxtonCard>(first).backgroundColor,
        MoxtonColors.surface,
      );
      expect(tester.widget<MoxtonCard>(first).borderColor, MoxtonColors.border);
      expect(tester.widget<MoxtonCard>(first).borderRadius, MoxtonRadius.card);
      expect(find.byType(MoxtonFlatSection), findsNothing);
      final before = tester.getTopLeft(first).dy;
      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(first).dy, lessThan(before));
      expect(tester.getRect(tabs), original);
      if (prefix == 'Shed') {
        await tester.tap(find.descendant(of: tabs, matching: find.text('畜群')));
        await tester.pumpAndSettle();
      }
    }
    await tester.fling(find.byType(ListView), const Offset(0, -600), 3000);
    await tester.pumpAndSettle();
    expect(find.byType(MlaMarketSection), findsNothing);
    expect(marketRequests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('固定资产页修复资产数、子类型与计量方式文案，删除走深色底抽屉，施用入口位于畜群次级按钮', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var deleteCalls = 0;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/report-issue')) {
          return http.Response('{"code":"VERSION_CONFLICT"}', 409);
        }
        if (request.method == 'DELETE' && path.contains('/fixed-assets/a1')) {
          deleteCalls++;
          return http.Response('{}', 200);
        }
        if (path.endsWith('/fixed-assets')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'a1',
                'name': 'North Shed',
                'asset_group': 'BUILDING',
                'identifier': 'SHED-01',
                'status': 'ACTIVE',
                'meter_type': 'NONE',
                'version': 1,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/flocks')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'f1',
                'name': 'Merino Ewes',
                'number': 'FLK-1',
                'species': 'SHEEP',
                'quantity': 120,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/zones')) {
          return http.Response(
            jsonEncode([
              {'id': 'z1', 'name': 'North Paddock'},
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(buildPage(client: client));
    await tester.pumpAndSettle();

    // 1. 副标题展示准确的资产数量文案，而非误用的现场照片文案。
    expect(find.text('共 1 项资产'), findsOneWidget);
    expect(find.textContaining('现场照片'), findsNothing);

    // 2. 固定资产分段内仅 1 个高亮 FilledButton（新增固定资产），施用按钮不在资产页打架。
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('记录施用'), findsNothing);

    // 3. 打开新建资产独立全屏页（非底抽屉）：子类型标签为「子类型 / 型号」，计量方式无裸英文枚举。
    await tester.tap(find.text('新增固定资产'));
    await tester.pumpAndSettle();
    expect(find.byType(FixedAssetFormPage), findsOneWidget);
    expect(find.byType(MoxtonSheetStackSurface), findsNothing);
    expect(find.text('基本信息'), findsOneWidget);
    expect(find.text('位置与状态'), findsOneWidget);
    expect(find.text('计量与成本'), findsOneWidget);
    expect(find.text('资产照片'), findsOneWidget);
    expect(find.text('子类型 / 型号'), findsOneWidget);
    expect(find.text('计量方式'), findsOneWidget);
    expect(find.text('NONE'), findsNothing);
    expect(find.text('无'), findsOneWidget);

    final meterField = find.widgetWithText(MoxtonSelectField<String>, '计量方式');
    await tester.ensureVisible(meterField);
    await tester.tap(meterField);
    await tester.pumpAndSettle();
    expect(find.text('公里 (km)'), findsOneWidget);
    expect(find.text('小时 (h)'), findsOneWidget);
    expect(find.text('KM'), findsNothing);
    expect(find.text('HOURS'), findsNothing);
    await tester.tap(find.text('公里 (km)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('报修'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '围栏损坏');
    await tester.tap(find.widgetWithText(FilledButton, '报修'));
    await tester.pumpAndSettle();
    expect(find.text('记录版本已变化，请刷新后核对'), findsOneWidget);
    expect((await db.fieldMutationHistory(scope)).single.status, 'failed');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    // 4. 删除资产走深色底部抽屉（MoxtonSheetStackSurface），不用原生 AlertDialog。
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(MoxtonSheetStackSurface), findsOneWidget);
    expect(find.text('确定删除该固定资产吗？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(deleteCalls, 1);

    // 5. 切到畜群分段后展示动态统计标题、次级 OutlinedButton「记录施用」，移除行尾重复橙色「异动记录」按钮。
    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('畜群'),
      ),
    );
    await tester.pumpAndSettle();
    final applyBtn = find.byKey(const ValueKey('inventory-apply-entry-btn'));
    expect(applyBtn, findsOneWidget);
    expect(find.text('记录施用'), findsOneWidget);
    expect(find.text('共 1 群 · 120 头'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MoxtonSectionTitle),
        matching: find.text('畜群'),
      ),
      findsNothing,
    );
    expect(find.text('异动记录'), findsNothing);
    expect(find.byIcon(Icons.history), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('畜群页在存在休药期畜群时展示完整统计摘要，点击整行可查看异动记录', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var movementCalls = 0;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/flocks')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'f1',
                'name': 'Merino Ewes',
                'number': 'FLK-1',
                'species': 'SHEEP',
                'quantity': 120,
                'in_withholding': true,
                'withholding_until': '2027-01-15',
              },
              {
                'id': 'f2',
                'name': 'Angus Steers',
                'number': 'FLK-2',
                'species': 'CATTLE',
                'quantity': 80,
                'in_withholding': false,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/movements')) {
          movementCalls++;
          return http.Response('[]', 200);
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      buildPage(
        client: client,
        home: FixedAssetsPage(scope: scope, onOpenReports: () {}),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(SegmentedButton<String>),
        matching: find.text('畜群'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('共 2 群 · 200 头 · 1 群休药期'), findsOneWidget);
    expect(find.text('报告'), findsOneWidget);
    expect(find.byTooltip('测毛与硬件报告'), findsOneWidget);
    expect(find.text('异动记录'), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));

    // 点击畜群整行仍能打开异动记录抽屉。
    await tester.tap(find.text('Merino Ewes'));
    await tester.pumpAndSettle();
    expect(movementCalls, 1);
    await tester.tap(find.text('登记异动'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登记异动').last);
    await tester.pumpAndSettle();
    expect(movementCalls, 2);
    expect(find.text('已提交并同步'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('固定资产页错误态使用 RanchStateView 并支持点击重试，财务页展示口径胶囊按钮', (tester) async {
    var shouldFail = true;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (shouldFail) return http.Response('{"code":"loadError"}', 500);
        if (request.url.path.endsWith('/finance/plans')) {
          return http.Response(
            jsonEncode([
              {'id': 'p1', 'name': 'FY26'},
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('/operating-bva')) {
          return http.Response(
            jsonEncode({
              'budget': {'INCOME': 100},
              'actual': {'INCOME': 80},
              'months': [],
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(buildPage(client: client));
    await tester.pumpAndSettle();
    expect(find.byType(RanchStateView), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('共 0 项资产'), findsOneWidget);

    // 财务页顶栏口径胶囊按钮：默认「全部口径」，点击切为「仅现金」。
    await tester.pumpWidget(
      buildPage(
        client: client,
        home: const FinancePage(scope: scope),
      ),
    );
    await tester.pumpAndSettle();
    final pill = find.byKey(const ValueKey('finance-cash-basis-pill'));
    expect(pill, findsOneWidget);
    expect(find.text('全部口径'), findsOneWidget);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('现金口径'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('牧场日程页去除重复 FAB、天气条与常驻滑动提示，仅保留唯一新建入口', (tester) async {
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((_) async => http.Response('[]', 200)),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      buildPage(
        client: client,
        home: const RanchCalendarPage(scope: scope),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(find.byType(MoxtonWeatherPillBar), findsNothing);
    expect(find.text('左右滑动切换月视图与按日卡片'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  // 最小合法 1x1 PNG 字节，供 Image.file 在无头测试下即时解码而不阻塞。
  const tinyPngBytes = <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1F,
    0x15,
    0xC4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0A,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9C,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0D,
    0x0A,
    0x2D,
    0xB4,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ];

  testWidgets('新建固定资产独立页支持拍照/相册选图与删图，保存按 POST -> 上传 -> PATCH 更新 photos', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final temp = Directory.systemTemp.createTempSync('asset-form-create-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final camFile = File('${temp.path}/cam.png')
      ..writeAsBytesSync(tinyPngBytes);
    final galFile = File('${temp.path}/gal.png')
      ..writeAsBytesSync(tinyPngBytes);

    final calls = <String>[];
    Map<String, dynamic>? patchBody;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.method == 'POST' &&
            request.url.path.endsWith('/fixed-assets')) {
          return http.Response(
            jsonEncode({'id': 'asset-new', 'version': 1, 'photos': []}),
            201,
          );
        }
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/fixed-assets/asset-new')) {
          patchBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 'asset-new',
              'version': 2,
              'photos': patchBody!['photos'],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);

    final uploadedPaths = <String>[];
    bool? popResult;
    await tester.pumpWidget(
      buildPage(
        client: client,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  popResult = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute<bool>(
                      builder: (_) => FixedAssetFormPage(
                        scope: scope,
                        zones: const [
                          {'id': 'z1', 'name': 'North Paddock'},
                        ],
                        canSeeCost: true,
                        photoPicker: (s, source) async =>
                            source == ImageSource.camera
                            ? camFile.path
                            : galFile.path,
                        photoUploader:
                            ({
                              required scope,
                              required assetId,
                              required file,
                              required client,
                              required media,
                            }) async {
                              uploadedPaths.add(file.path);
                              return 'verified/fixed-assets/$assetId/upload-${uploadedPaths.length}';
                            },
                      ),
                    ),
                  );
                },
                child: const Text('OPEN_CREATE_ASSET'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('OPEN_CREATE_ASSET'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('asset-form-name-field')),
      'John Deere Tractor',
    );
    await tester.pumpAndSettle();

    // 添加两张照片（拍照 + 相册），再删除第一张，仅剩相册照片上传。
    final camBtn = find.byKey(const ValueKey('asset-photo-camera-btn'));
    await tester.ensureVisible(camBtn);
    await tester.tap(camBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final galBtn = find.byKey(const ValueKey('asset-photo-gallery-btn'));
    await tester.ensureVisible(galBtn);
    await tester.tap(galBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('asset-photo-tile-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('asset-photo-tile-1')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('asset-photo-tile-0')),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('asset-photo-tile-1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('asset-form-save-btn')));
    await tester.pumpAndSettle();

    expect(popResult, isTrue);
    expect(calls, [
      'POST /api/v1/ranches/ranch-assets/fixed-assets',
      'PATCH /api/v1/ranches/ranch-assets/fixed-assets/asset-new',
    ]);
    expect(uploadedPaths, [galFile.path]);
    expect(patchBody?['version'], 1);
    expect(patchBody?['photos'], ['verified/fixed-assets/asset-new/upload-1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('编辑固定资产保留未删旧图并与新增上传照片合并 PATCH', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final temp = Directory.systemTemp.createTempSync('asset-form-edit-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final newPhoto = File('${temp.path}/new.png')
      ..writeAsBytesSync(tinyPngBytes);

    Map<String, dynamic>? patchBody;
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/fixed-assets/a1')) {
          patchBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'id': 'a1', 'version': 4}), 200);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);

    bool? popResult;
    await tester.pumpWidget(
      buildPage(
        client: client,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  popResult = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute<bool>(
                      builder: (_) => FixedAssetFormPage(
                        scope: scope,
                        asset: const {
                          'id': 'a1',
                          'name': 'Shearing Shed',
                          'asset_group': 'BUILDING',
                          'status': 'ACTIVE',
                          'meter_type': 'NONE',
                          'version': 3,
                          'photos': [
                            'verified/fixed-assets/a1/old-1',
                            'verified/fixed-assets/a1/old-2',
                          ],
                        },
                        zones: const [],
                        canSeeCost: false,
                        photoPicker: (s, source) async => newPhoto.path,
                        photoUploader:
                            ({
                              required scope,
                              required assetId,
                              required file,
                              required client,
                              required media,
                            }) async => 'verified/fixed-assets/$assetId/new-3',
                      ),
                    ),
                  );
                },
                child: const Text('OPEN_EDIT_ASSET'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('OPEN_EDIT_ASSET'));
    await tester.pumpAndSettle();

    // 删除第 1 张旧照片，新增 1 张本地照片。
    final firstTile = find.byKey(const ValueKey('asset-photo-tile-0'));
    await tester.ensureVisible(firstTile);
    await tester.tap(
      find.descendant(of: firstTile, matching: find.byIcon(Icons.close)),
    );
    await tester.pump();

    final galBtn = find.byKey(const ValueKey('asset-photo-gallery-btn'));
    await tester.ensureVisible(galBtn);
    await tester.tap(galBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byKey(const ValueKey('asset-form-save-btn')));
    await tester.pumpAndSettle();

    expect(popResult, isTrue);
    expect(patchBody?['version'], 3);
    expect(patchBody?['photos'], [
      'verified/fixed-assets/a1/old-2',
      'verified/fixed-assets/a1/new-3',
    ]);
    expect(tester.takeException(), isNull);
  });
}
