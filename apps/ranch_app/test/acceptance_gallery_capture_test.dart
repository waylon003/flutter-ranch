import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const _captureEnabled = bool.fromEnvironment('CAPTURE_ACCEPTANCE_GALLERY');
const _fontFamily = 'MoxtonGalleryFont';
const _scope = RanchScope(userId: 'gallery-owner', ranchId: 'glenwood-station');
const _recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

ThemeData _galleryTheme() {
  final base = moxtonTheme();
  ButtonStyle withFont(ButtonStyle style) {
    final ts = style.textStyle?.resolve({});
    if (ts == null) return style;
    return style.copyWith(
      textStyle: WidgetStatePropertyAll(ts.copyWith(fontFamily: _fontFamily)),
    );
  }

  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: _fontFamily),
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontFamily: _fontFamily,
      ),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      labelStyle: base.textTheme.bodyMedium?.copyWith(fontFamily: _fontFamily),
      hintStyle: const TextStyle(
        color: MoxtonColors.textMuted,
        fontFamily: _fontFamily,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: withFont(base.filledButtonTheme.style!),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: withFont(base.outlinedButtonTheme.style!),
    ),
    textButtonTheme: TextButtonThemeData(
      style: withFont(base.textButtonTheme.style!),
    ),
  );
}

Future<void> _loadGalleryFonts() async {
  final fontCandidates = [
    '../../packages/plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
    'packages/plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
  ];
  for (final path in fontCandidates) {
    final file = File(path);
    if (await file.exists()) {
      final loader = FontLoader(_fontFamily)
        ..addFont(file.readAsBytes().then((b) => ByteData.sublistView(b)));
      await loader.load();
      break;
    }
  }
  final sdkRoot =
      Platform.environment['FLUTTER_ROOT'] ?? r'E:\flutter-sdk\flutter';
  final iconFile = File(
    '$sdkRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  );
  if (await iconFile.exists()) {
    await (FontLoader(
          'MaterialIcons',
        )..addFont(iconFile.readAsBytes().then((b) => ByteData.sublistView(b))))
        .load();
  }
}

Map<String, dynamic> _weatherPayload(String todayIso) => {
  'available': true,
  'current': {
    'temperature_c': 22.4,
    'feels_like_c': 21.8,
    'humidity_percent': 62,
    'wind_speed_kph': 18,
    'condition_code': 'PARTLY_CLOUDY',
    'description': 'Partly Cloudy',
  },
  'forecast': [
    {
      'date': todayIso,
      'high_c': 25.0,
      'low_c': 13.0,
      'precipitation_probability': 20,
      'rain_mm': 0.4,
      'rain_warning': false,
    },
    {
      'date': _isoOffset(1),
      'high_c': 21.5,
      'low_c': 12.0,
      'precipitation_probability': 78,
      'rain_mm': 14.2,
      'rain_warning': true,
    },
    {
      'date': _isoOffset(2),
      'high_c': 19.0,
      'low_c': 10.5,
      'precipitation_probability': 65,
      'rain_mm': 8.6,
      'rain_warning': true,
    },
    {
      'date': _isoOffset(3),
      'high_c': 24.0,
      'low_c': 11.5,
      'precipitation_probability': 15,
      'rain_mm': 0.0,
      'rain_warning': false,
    },
    {
      'date': _isoOffset(4),
      'high_c': 26.5,
      'low_c': 13.0,
      'precipitation_probability': 10,
      'rain_mm': 0.0,
      'rain_warning': false,
    },
  ],
};

Map<String, dynamic> _marketPayload() => {
  'available': true,
  'source': 'Meat & Livestock Australia (MLA)',
  'indicators': [
    {
      'code': 'TRADE_LAMB',
      'name': 'Trade Lamb',
      'species': 'SHEEP',
      'price_c_kg_cwt': 742.5,
      'change_c_kg_cwt': 12.4,
      'date': _isoOffset(-1),
    },
    {
      'code': 'HEAVY_LAMB',
      'name': 'Heavy Lamb',
      'species': 'SHEEP',
      'price_c_kg_cwt': 768.0,
      'change_c_kg_cwt': 8.2,
      'date': _isoOffset(-1),
    },
    {
      'code': 'MUTTON',
      'name': 'Mutton',
      'species': 'SHEEP',
      'price_c_kg_cwt': 415.0,
      'change_c_kg_cwt': -6.5,
      'date': _isoOffset(-1),
    },
    {
      'code': 'EYCI',
      'name': 'EYCI / Young Cattle',
      'species': 'CATTLE',
      'price_c_kg_cwt': 658.3,
      'change_c_kg_cwt': 4.1,
      'date': _isoOffset(-1),
    },
  ],
};

http.Response _jsonResponse(Object data, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

String _isoOffset(int deltaDays) {
  final dt = DateTime.now().add(Duration(days: deltaDays));
  return '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manifestEntries = <Map<String, Object>>[];
  final artifactsRoot = Directory('../web_admin/e2e/artifacts');
  final shotsDir = Directory('../web_admin/e2e/artifacts/screenshots/flutter');

  setUpAll(() async {
    await _loadGalleryFonts();
    if (_captureEnabled) {
      shotsDir.createSync(recursive: true);
    }
  });

  tearDownAll(() async {
    if (_captureEnabled && manifestEntries.isNotEmpty) {
      artifactsRoot.createSync(recursive: true);
      final manifestFile = File('${artifactsRoot.path}/flutter-manifest.json');
      await manifestFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'generated_at': DateTime.now().toUtc().toIso8601String(),
          'viewport': '390x844 (2x dark theme)',
          'shots': manifestEntries,
        }),
      );
    }
  });

  Future<void> captureBoundary(
    WidgetTester tester,
    GlobalKey boundaryKey, {
    required String id,
    required String title,
    required String shotTag,
    required String locale,
    required String description,
    required List<String> assertions,
  }) async {
    expect(tester.takeException(), isNull, reason: 'Unexpected error on $id');
    if (!_captureEnabled) return;
    await tester.runAsync(() async {
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '${shotsDir.path}/$id.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    manifestEntries.add({
      'role': 'flutter',
      'id': id,
      'shotTag': shotTag,
      'title': title,
      'locale': locale,
      'route': '390×844 · Moxton Dark',
      'image': 'screenshots/flutter/$id.png',
      'description': description,
      'assertions': assertions,
    });
  }

  Future<GlobalKey> mountPhone(
    WidgetTester tester, {
    required Widget home,
    required List<Override> overrides,
    Locale locale = const Locale('zh', 'CN'),
    bool disableAnimations = true,
  }) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(390 * 2.0, 844 * 2.0);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _galleryTheme(),
            locale: locale,
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: disableAnimations,
                padding: const EdgeInsets.only(top: 24, bottom: 16),
              ),
              child: child!,
            ),
            home: home,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return boundaryKey;
  }

  testWidgets('Flutter 01 · Shots 0910 设备连接半屏浮层', (tester) async {
    const device = MoxtonConnectionDevice(
      id: 'sc-018',
      name: '东门智能数羊仪 SC-018',
      subtitle: 'SN: SC-018 · Glenwood Station',
      icon: Icons.filter_center_focus_outlined,
      rssi: -54,
      transportLabel: 'BLE · Wi-Fi',
    );
    final key = await mountPhone(
      tester,
      overrides: const [],
      home: Scaffold(
        appBar: AppBar(title: const Text('Glenwood Station')),
        body: Stack(
          children: [
            const Padding(
              padding: MoxtonSpacing.pageSides,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: MoxtonSpacing.regular),
                  MoxtonCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('北部草场 · North Creek Paddock'),
                        SizedBox(height: MoxtonSpacing.iconGap),
                        Text('已绑定 2 台牧场仪器，正在直连同步数据'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned.fill(
              child: ColoredBox(
                color: MoxtonColors.sheetBarrier.withValues(alpha: 0.72),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    child: MoxtonDeviceConnectionSurface(
                      elevatedContainer: true,
                      state: const MoxtonConnectionSheetState(
                        phase: MoxtonConnectionPhase.connecting,
                        title: '连接牧场设备',
                        statusText: '正在接入设备热点并同步计数记录…',
                        helperText: '请保持手机靠近数羊仪 2 米内',
                        devices: [device],
                        selectedDeviceId: 'sc-018',
                        progress: 0.72,
                        primaryActionLabel: '取消连接',
                        secondaryActionLabel: '改用扫码配网',
                      ),
                      onPrimaryAction: () {},
                      onSecondaryAction: () {},
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await captureBoundary(
      tester,
      key,
      id: 'flutter-01-device-connect-0910',
      shotTag: 'Shots 0910',
      title: '设备连接半屏浮层（0910）',
      locale: 'zh-CN',
      description: '深炭黑二级抬升表面呈现已发现设备卡、信号强度 -54 dBm 等宽读数与底部品牌橙进度脉冲条（72%）。',
      assertions: [
        '深炭黑四阶分层清晰，品牌橙克制聚焦于进度脉冲与主状态',
        '390×844 竖屏下 0 RenderFlex overflow，按钮触控高度 ≥ 48dp',
      ],
    );
  });

  testWidgets('Flutter 02 · Shots 0888 测毛精密直方图与指标头', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final bins31 = List<int>.filled(31, 0);
    const bell = [2, 6, 14, 24, 38, 46, 40, 28, 19, 12, 7, 4];
    for (var i = 0; i < bell.length; i++) {
      bins31[14 + i] = bell[i];
    }
    final bins256 = List<int>.filled(256, 0);
    for (var i = 0; i < 31; i++) {
      bins256[i] = bins31[i];
    }
    await db.persistBoardImport(
      BoardImport(
        scope: _scope,
        deviceSn: 'WA-028',
        batchName: '2026 秋季美利奴母羊复检',
        recordId: _recordId,
        sourceBatchId: 28,
        animalId: 'AU-00004218',
        record: {
          'record_id': _recordId,
          'batch_id': 28,
          'animal_id': 'AU-00004218',
          'time': '2026-12-24 10:05:00',
          'measured_at': null,
          'mode': 0,
          'source': 0,
          'unit': 'μm',
          'stats': {
            'mean': 19.8,
            'stddev': 3.2,
            'cv': 16.16,
            'minimum': 14,
            'maximum': 25,
            'median': 19.6,
            'points': 240,
            'bins': bins31,
          },
          'distribution': {'bin_width_um': 1, 'bins': bins256},
          'complete': true,
          'requested': 240,
          'captured': 240,
          'analyzed': 240,
          'light': 88,
          'comparison_id': '',
          'comparison_round': 0,
          'retest_group': null,
          'retest_number': 0,
        },
        availability: const {'details_available': false, 'original_count': 0},
      ),
    );
    final key = await mountPhone(
      tester,
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        woolDatabaseProvider.overrideWithValue(db),
      ],
      home: const WoolRecordPage(recordId: _recordId, scope: _scope),
    );
    await captureBoundary(
      tester,
      key,
      id: 'flutter-02-wool-chart-0888',
      shotTag: 'Shots 0888',
      title: '测毛详情与精密仪器直方图（0888）',
      locale: 'zh-CN',
      description:
          '展示 19.8 μm 等宽主指标、CV 16.16% 与 fl_chart 微圆角品牌橙直方图，无四周硬框，极淡水平参考线。',
      assertions: [
        '主指标与单位 μm 字号分离，所有数字严格开启 tabularFigures',
        '坐标轴刻度稀疏清晰无字叠字，支持擦洗查看分箱纤维根数',
      ],
    );
  });

  testWidgets('Flutter 03 · Shots 0423 数羊仪 4 动作快速弹层', (tester) async {
    var selectedAction = 'TRANSFER';
    final key = await mountPhone(
      tester,
      overrides: const [],
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          appBar: AppBar(title: const Text('东门数羊仪 · SC-018')),
          body: MoxtonQuickActionsSheet<String>(
            title: '应用本次计数结果',
            metricValue: '128',
            metricUnit: '头',
            selectedAction: selectedAction,
            onSelectAction: (val) => setState(() => selectedAction = val),
            actions: const [
              MoxtonQuickActionItem(
                value: 'TRANSFER',
                label: '羊群转场',
                subtitle: '更新草场归属',
                icon: Icons.swap_horiz_rounded,
              ),
              MoxtonQuickActionItem(
                value: 'COUNT_ADJUST',
                label: '盘点校准',
                subtitle: '校准实时头数',
                icon: Icons.fact_check_outlined,
              ),
              MoxtonQuickActionItem(
                value: 'TRADE',
                label: '买卖登记',
                subtitle: '出售或购入',
                icon: Icons.point_of_sale_outlined,
              ),
              MoxtonQuickActionItem(
                value: 'TASK',
                label: '回填任务',
                subtitle: '计入任务实际量',
                icon: Icons.task_alt_rounded,
              ),
            ],
            detailBuilder: (context, action) => MoxtonCard(
              backgroundColor: MoxtonColors.surface,
              padding: const EdgeInsets.all(MoxtonSpacing.tight),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('目标羊群：Merino Breeding Ewes（当前 420 头）'),
                  SizedBox(height: MoxtonSpacing.iconGap),
                  Text('目标草场：Home Ridge Flats → North Creek Paddock'),
                ],
              ),
            ),
            primaryLabel: '确认转场（128 头）',
            onPrimaryPressed: () {},
            onDismiss: () {},
          ),
        ),
      ),
    );
    await captureBoundary(
      tester,
      key,
      id: 'flutter-03-sheep-counter-0423',
      shotTag: 'Shots 0423',
      title: '数羊仪 4 动作快捷弹层（0423）',
      locale: 'zh-CN',
      description:
          '数羊会话完成（128 头）后拉起 4 动作半屏弹层：羊群转场 / 盘点校准 / 买卖登记 / 回填任务，支持干脆收起为悬浮胶囊。',
      assertions: [
        '4 动作块单选态品牌橙描边清晰，底部唯一品牌橙主 CTA 高度 ≥ 48dp',
        '390×844 竖屏下弹层信息密度适中，无裁切无溢出',
      ],
    );
  });

  testWidgets('Flutter 04 · Shots 0381 牧场任务右滑快打', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        return _jsonResponse([
          {
            'id': 'task-1',
            'ranch_id': _scope.ranchId,
            'assignee_user_id': _scope.userId,
            'status': 'TODO',
            'version': 1,
            'title': '北区水槽浮球检修与围栏巡查',
            'planned_date': _isoOffset(0),
            'planned_qty': 4,
            'qty_unit': 'km',
            'notes': '重点检查 North Creek 东北角水阀',
          },
          {
            'id': 'task-2',
            'ranch_id': _scope.ranchId,
            'assignee_user_id': _scope.userId,
            'status': 'IN_PROGRESS',
            'version': 2,
            'title': 'Prime Trade Lambs 称重与驱虫复核',
            'planned_date': _isoOffset(1),
            'planned_qty': 260,
            'qty_unit': '头',
            'notes': '同步核对停药期标签',
          },
        ]);
      }),
    );
    addTearDown(client.close);

    final key = await mountPhone(
      tester,
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        activeRanchScopeProvider.overrideWithValue(_scope),
        activeRanchMembershipProvider.overrideWithValue(
          const RanchMembership(
            ranch: {'id': 'glenwood-station', 'name': 'Glenwood Station'},
            role: RanchRole.operator,
            effectivePerms: {
              'task': {'level': 'operate', 'scope': 'assigned_only'},
              'asset': {'level': 'operate'},
            },
          ),
        ),
      ],
      home: const FarmTasksPage(scope: _scope),
    );
    await captureBoundary(
      tester,
      key,
      id: 'flutter-04-task-swipe-0381',
      shotTag: 'Shots 0381',
      title: '牧场任务右滑快打列表（0381）',
      locale: 'zh-CN',
      description: '现场员工 assigned_only 任务列表，展示右滑开始/快速完工引导胶囊与戴手套备用按钮，兼容离线缓存同步。',
      assertions: [
        '任务卡同时支持右滑快速打卡与底部按钮明细填报，触控区 ≥ 48dp',
        'assigned_only 仅呈现当前员工指派任务，零溢出',
      ],
    );
  });

  testWidgets('Flutter 05 & 06 · Shots 1066/1760 财务预算卡 + MLA 行情 + 快捷记账弹层', (
    tester,
  ) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final now = DateTime.now();
    final currMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
    final prevMonthDate = DateTime(now.year, now.month - 1, 1);
    final prevMonth =
        '${prevMonthDate.year}-${prevMonthDate.month.toString().padLeft(2, '0')}-01';

    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/market/livestock-indicators')) {
          return http.Response(jsonEncode(_marketPayload()), 200);
        }
        if (path.endsWith('/finance/plans')) {
          return http.Response(
            jsonEncode([
              {'id': 'plan-1', 'name': 'FY2026-27 Glenwood Operating Budget'},
            ]),
            200,
          );
        }
        if (path.endsWith('/finance/accounts')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'acc-inc',
                'code': '41010',
                'name': 'Sheep Sales',
                'section': 'INCOME',
              },
              {
                'id': 'acc-dir',
                'code': '51041',
                'name': 'Drench & Vet',
                'section': 'DIRECT_COST',
              },
              {
                'id': 'acc-ovh',
                'code': '61020',
                'name': 'Fuel & Oil',
                'section': 'OVERHEAD',
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/enterprises')) {
          return http.Response(
            jsonEncode([
              {'id': 'ent-1', 'name': 'Merino Wool & Prime Lamb'},
            ]),
            200,
          );
        }
        if (path.endsWith('/operating-bva')) {
          return http.Response(
            jsonEncode({
              'budget': {
                'INCOME': 84000,
                'DIRECT_COST': 11560,
                'LABOUR': 19200,
                'OVERHEAD': 6800,
              },
              'actual': {
                'INCOME': 77200,
                'DIRECT_COST': 9840,
                'LABOUR': 17600,
                'OVERHEAD': 5950,
              },
              'operating_net': 43810,
              'months': [
                {
                  'month_date': prevMonth,
                  'budget': {
                    'INCOME': 42000,
                    'DIRECT_COST': 5780,
                    'LABOUR': 9600,
                    'OVERHEAD': 3400,
                  },
                  'actual': {
                    'INCOME': 38600,
                    'DIRECT_COST': 5560,
                    'LABOUR': 8800,
                    'OVERHEAD': 2950,
                  },
                  'operating_net': 21290,
                },
                {
                  'month_date': currMonth,
                  'budget': {
                    'INCOME': 42000,
                    'DIRECT_COST': 5780,
                    'LABOUR': 9600,
                    'OVERHEAD': 3400,
                  },
                  'actual': {
                    'INCOME': 38600,
                    'DIRECT_COST': 4280,
                    'LABOUR': 8800,
                    'OVERHEAD': 3000,
                  },
                  'operating_net': 22520,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    final key = await mountPhone(
      tester,
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        activeRanchScopeProvider.overrideWithValue(_scope),
        activeRanchMembershipProvider.overrideWithValue(
          const RanchMembership(
            ranch: {'id': 'glenwood-station', 'name': 'Glenwood Station'},
            role: RanchRole.owner,
            effectivePerms: {
              'finance': {'level': 'admin', 'sensitive': true},
            },
          ),
        ),
      ],
      home: const FinancePage(scope: _scope),
    );
    await tester.scrollUntilVisible(
      find.byType(MoxtonMarketIndicatorCard),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonMarketIndicatorCard), findsOneWidget);
    await captureBoundary(
      tester,
      key,
      id: 'flutter-05-finance-budget-1066-mla',
      shotTag: 'Shots 1066 + MLA',
      title: '财务月度预算横滑卡与 MLA 澳洲行情卡（1066）',
      locale: 'zh-CN',
      description:
          '展示可横滑月度 BvA 预算进度卡（含收入/直接成本/人工/间接费用与结余提示）及下方紧凑澳洲 MLA 4 指标行情卡（c/kg cwt）。',
      assertions: [
        'MoxtonMarketIndicatorCard 展示 Trade Lamb / Heavy Lamb / Mutton / EYCI 与涨跌及 MLA 署名',
        '所有金额与指标数字等宽对齐（tabularFigures），深炭黑层级分明',
      ],
    );

    // Open Quick Finance Entry Bottom Sheet (Shots 1760)
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '248.50');
    await tester.pumpAndSettle();
    await captureBoundary(
      tester,
      key,
      id: 'flutter-06-finance-entry-1760',
      shotTag: 'Shots 1760',
      title: '财务快捷记账弹层（1760 支出/收入双向切换）',
      locale: 'zh-CN',
      description: '底部弹层展示支出/收入胶囊切换、语义化等宽金额输入（248.50）与科目横向胶囊快选，支持离线队列同步。',
      assertions: ['支出/收入切换保留已填金额并联动过滤对应科目列表', '所有交互控件触控高度 ≥ 48dp，底部安全区适配完整'],
    );
  });

  testWidgets('Flutter 07 & 08 · Shots 0090 牧场日程 + 顶部天气胶囊 + en-AU 7日预报弹层', (
    tester,
  ) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final todayIso = _isoOffset(0);
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        if (request.url.path.endsWith('/weather')) {
          return _jsonResponse(_weatherPayload(todayIso));
        }
        return _jsonResponse([
          {
            'type': 'TASK',
            'date': todayIso,
            'item': {'title': '北区水槽浮球检修与围栏巡查', 'notes': 'North Creek 东北角水阀'},
          },
          {
            'type': 'RAINFALL',
            'date': todayIso,
            'item': {'title': '主站雨量筒观测', 'rainfall_mm': 14.5},
          },
          {
            'type': 'MOVEMENT',
            'date': _isoOffset(-1),
            'item': {'event_type': 'TRANSFER', 'notes': 'Merino Ewes 转入北部草场'},
          },
        ]);
      }),
    );
    addTearDown(client.close);

    final overrides = [
      ranchDatabaseProvider.overrideWithValue(db),
      cloudHttpClientProvider.overrideWithValue(client),
      activeRanchScopeProvider.overrideWithValue(_scope),
      activeRanchMembershipProvider.overrideWithValue(
        const RanchMembership(
          ranch: {'id': 'glenwood-station', 'name': 'Glenwood Station'},
          role: RanchRole.owner,
          effectivePerms: {
            'task': {'level': 'admin', 'scope': 'all'},
            'asset': {'level': 'admin'},
          },
        ),
      ),
    ];

    final keyZh = await mountPhone(
      tester,
      overrides: overrides,
      locale: const Locale('zh', 'CN'),
      home: const RanchCalendarPage(scope: _scope),
    );
    expect(find.byType(MoxtonCalendarDayBlock), findsNWidgets(2));
    await captureBoundary(
      tester,
      keyZh,
      id: 'flutter-07-calendar-weather-0090',
      shotTag: 'Shots 0090 · 日程',
      title: '牧场日程轴与紧凑视图切换（0090）',
      locale: 'zh-CN',
      description: '顶部精简为日程轴/月视图切换与事件类型胶囊，释放列表可视区，下方展示按日分组的日程卡片块。',
      assertions: [
        '精简顶部堆叠并移除重复新建 FAB，仅保留顶栏清晰入口',
        '日程轴按日分组展示任务、14.5 mm 降雨与羊群转场记录',
      ],
    );

    // Mount en-AU weather pill section and tap to open 7-day forecast sheet
    final keyEn = await mountPhone(
      tester,
      overrides: overrides,
      locale: const Locale('en', 'AU'),
      home: Scaffold(
        appBar: AppBar(title: const Text('Weather')),
        body: const Padding(
          padding: MoxtonSpacing.pageSides,
          child: RanchWeatherPillSection(scope: _scope),
        ),
      ),
    );
    await tester.tap(find.byType(MoxtonWeatherPillBar));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonWeatherForecastSheetContent), findsOneWidget);
    await captureBoundary(
      tester,
      keyEn,
      id: 'flutter-08-calendar-weather-sheet-en-au',
      shotTag: 'Shots 0090 · en-AU',
      title: '牧场天气 7 日预报弹层（en-AU DD/MM/YYYY）',
      locale: 'en-AU',
      description: '点击天气胶囊弹出 7 日预报明细表：展示体感/湿度/风速、降雨预警横幅以及 DD/MM/YYYY 澳洲日期格式。',
      assertions: ['澳洲日期格式（DD/MM/YYYY）与英文长文案零溢出', '降雨预警行采用克制琥珀色描边与标签提示'],
    );
  });

  testWidgets('Flutter 09 & 10 · Shots 1402 农资施用红标 W 确认 + 畜群页 MLA 行情卡', (
    tester,
  ) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/market/livestock-indicators')) {
          return http.Response(jsonEncode(_marketPayload()), 200);
        }
        if (path.endsWith('/inventories')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'med-1',
                'name': 'Cydectin Oral Drench',
                'category': 'LIVESTOCK_TREATMENT',
                'remaining_qty': 25.0,
                'unit': 'L',
                'meat_whp_days': 7,
                'esi_days': 14,
                'is_active': true,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/fixed-assets')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'asset-1',
                'name': 'Toyota Hilux Farm Ute',
                'asset_group': 'VEHICLE',
                'identifier': 'NSW-882-AG',
                'status': 'ACTIVE',
                'zone_id': 'z-1',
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
                'id': 'flock-1',
                'name': 'Merino Breeding Ewes',
                'number': 'FLK-2026-01',
                'species': 'SHEEP',
                'quantity': 425,
                'enterprise_id': 'ent-1',
                'in_withholding': true,
                'withholding_until': _isoOffset(14),
              },
              {
                'id': 'flock-2',
                'name': 'Angus Steers',
                'number': 'FLK-2026-03',
                'species': 'CATTLE',
                'quantity': 95,
                'enterprise_id': 'ent-2',
                'in_withholding': false,
              },
            ]),
            200,
          );
        }
        if (path.endsWith('/zones')) {
          return http.Response(
            jsonEncode([
              {'id': 'z-1', 'name': 'North Creek Paddock'},
            ]),
            200,
          );
        }
        if (path.endsWith('/enterprises')) {
          return http.Response(
            jsonEncode([
              {'id': 'ent-1', 'name': 'Merino Wool & Prime Lamb'},
              {'id': 'ent-2', 'name': 'Angus Beef Herd'},
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(client.close);

    final key = await mountPhone(
      tester,
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        activeRanchScopeProvider.overrideWithValue(_scope),
        activeRanchMembershipProvider.overrideWithValue(
          const RanchMembership(
            ranch: {'id': 'glenwood-station', 'name': 'Glenwood Station'},
            role: RanchRole.owner,
            effectivePerms: {
              'asset': {'level': 'admin'},
              'finance': {'level': 'admin', 'sensitive': true},
            },
          ),
        ),
      ],
      home: const FixedAssetsPage(scope: _scope),
    );

    // First capture Livestock tab with MLA indicator card + Red W badge
    final strings = RanchStrings.of(
      tester.element(find.byType(FixedAssetsPage)),
    );
    await tester.tap(find.text(strings.text('livestock')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byType(MoxtonMarketIndicatorCard),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonMarketIndicatorCard), findsOneWidget);
    await captureBoundary(
      tester,
      key,
      id: 'flutter-10-livestock-mla-whp',
      shotTag: 'Livestock + MLA',
      title: '畜群管理页 + 澳洲 MLA 行情卡 + 红标 W 徽标',
      locale: 'zh-CN',
      description:
          '畜群页顶部挂载澳洲 MLA 4 指标行情卡，下方展示 Merino Breeding Ewes 的红标 W 停药期截止徽标与存栏信息。',
      assertions: [
        'MLA 行情卡在畜群页紧凑排布，离线或 available=false 时静默隐藏',
        '红标 W 停药期徽标采用语义红 + 图标 + 截止日期文字提示',
      ],
    );

    // Open Inventory Application Sheet directly from Livestock tab -> morph to confirm stage (Shots 1402)
    final applyBtn = find.byKey(const ValueKey('inventory-apply-entry-btn'));
    await tester.ensureVisible(applyBtn);
    await tester.tap(applyBtn);
    await tester.pumpAndSettle();

    // Select medicine, target flock, enter dosage 3.5 -> click review to enter confirm stage with red W badge
    final sheetDropdowns = find.descendant(
      of: find.byType(MoxtonValueConfirmMorph),
      matching: find.byType(MoxtonSelectField<String>),
    );
    await tester.ensureVisible(sheetDropdowns.at(0));
    await tester.tap(sheetDropdowns.at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Cydectin Oral Drench').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(sheetDropdowns.at(1));
    await tester.tap(sheetDropdowns.at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Merino Breeding Ewes').last);
    await tester.pumpAndSettle();

    final qtyField = find.descendant(
      of: find.byType(MoxtonValueConfirmMorph),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(qtyField);
    await tester.enterText(qtyField, '3.5');
    await tester.pumpAndSettle();
    final reviewBtn = find.text(strings.text('inventoryReviewApply'));
    await tester.ensureVisible(reviewBtn);
    await tester.tap(reviewBtn);
    await tester.pumpAndSettle();

    await captureBoundary(
      tester,
      key,
      id: 'flutter-09-inventory-whp-1402',
      shotTag: 'Shots 1402',
      title: '农资施用剂量变形与红标 W 二次确认（1402）',
      locale: 'zh-CN',
      description:
          '录入剂量 3.5 L 后平滑变形至二次确认态，保留共享剂量锚点与醒目红标 W（7 天 WHP / 14 天 ESI）合规高亮。',
      assertions: [
        '红标 W 停药期截止日期与预计余量（21.5 L）同时可见，支持返回修改不丢数值',
        '确认主按钮采用语义红 + 清晰文字确认，杜绝误提交',
      ],
    );
  });

  testWidgets('Flutter 11 · Shots 1605 离线同步队列胶囊与步进明细抽屉', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    await db.queueFieldMutation(
      _scope,
      mutationId: 'm-synced',
      kind: 'finance_transaction',
      targetId: 'tx-1',
      clientUuid: 'uuid-1',
      payload: const {
        'direction': 'OUT',
        'amount': 128.5,
        'receipt_photos': ['p1'],
      },
      photoPaths: const ['/tmp/r1.jpg'],
    );
    await db.finishFieldMutation(_scope, 'm-synced', status: 'synced');

    await db.queueFieldMutation(
      _scope,
      mutationId: 'm-active',
      kind: 'fixed_asset_issue',
      targetId: 'asset-1',
      clientUuid: 'uuid-2',
      payload: const {
        'notes': 'North Creek 水泵密封圈渗漏',
        'photos': ['verified/p1'],
      },
      photoPaths: const ['/tmp/p1.jpg', '/tmp/p2.jpg'],
    );

    await db.queueFieldMutation(
      _scope,
      mutationId: 'm-409',
      kind: 'livestock_movement',
      targetId: 'inv-1',
      clientUuid: 'uuid-3',
      payload: const {'operation': 'inventory_apply', 'quantity_used': 500},
    );
    await db.finishFieldMutation(
      _scope,
      'm-409',
      status: 'failed',
      errorCode: 'INSUFFICIENT_STOCK',
    );

    await db.queueFieldMutation(
      _scope,
      mutationId: 'm-net',
      kind: 'farm_note',
      targetId: 'new',
      clientUuid: 'uuid-4',
      payload: const {
        'note_date': '2026-12-25',
        'note_type': 'NOTE',
        'title': '南区蓄水池水位偏低',
      },
    );
    await db.recordFieldRetry(_scope, 'm-net', 'FIELD_SYNC_RETRY');

    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((_) async => throw http.ClientException('offline')),
    );
    addTearDown(client.close);

    final key = await mountPhone(
      tester,
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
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
              ranch: {'id': 'glenwood-station', 'name': 'Glenwood Station'},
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
      home: Scaffold(
        appBar: AppBar(title: const Text('Glenwood Station')),
        body: const Stack(
          children: [
            Center(child: Text('离线弱网现场作业')),
            PositionedDirectional(
              start: MoxtonSpacing.page,
              bottom: MoxtonSpacing.tight,
              child: RanchSyncQueuePill(
                scope: _scope,
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.byType(MoxtonSyncQueuePill));
    await tester.pumpAndSettle();
    await captureBoundary(
      tester,
      key,
      id: 'flutter-11-sync-queue-1605',
      shotTag: 'Shots 1605',
      title: '离线同步队列胶囊与步进明细抽屉（1605）',
      locale: 'zh-CN',
      description:
          '底部常驻胶囊展开步进式同步队列：已完成项删除线变暗、进行中项展示照片 1/2 进度、409 库存冲突保留本地证据并展示原因、网络失败项支持单条/全部重试。',
      assertions: [
        '4 类队列状态（已同步/正在推进/409 冲突/等待重试）清晰分层',
        '保留冲突记录与重试按钮，触控高度 ≥ 48dp',
      ],
    );
  });
}
