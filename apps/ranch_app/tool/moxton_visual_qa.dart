import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const _scope = RanchScope(userId: 'visual-qa', ranchId: 'visual-ranch');
const _recordId = '0bff9a1b-4ac7-4d88-91fc-859b30d1c429';
const _bins = [
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  1,
  1,
  3,
  6,
  10,
  15,
  20,
  26,
  29,
  30,
  28,
  24,
  18,
  13,
  8,
  5,
  2,
  1,
  0,
  0,
];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: MoxtonColors.surface,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  final database = RanchDatabase.memory();
  await database.customStatement(
    'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,1,?)',
    [
      _scope.userId,
      _scope.ranchId,
      'qa-north',
      '北部牧区',
      '{"type":"Polygon","coordinates":[[[133.10,-25.30],[133.14,-25.29],[133.16,-25.32],[133.12,-25.34],[133.10,-25.30]]]}',
      DateTime(2026, 12, 14).millisecondsSinceEpoch ~/ 1000,
    ],
  );
  await database.customStatement(
    'INSERT INTO local_zones (account_id,ranch_id,zone_id,name,boundary_geo_json,version,updated_at) VALUES (?,?,?,?,?,1,?)',
    [
      _scope.userId,
      _scope.ranchId,
      'qa-south',
      '南部牧区',
      '{"type":"Polygon","coordinates":[[[133.13,-25.36],[133.17,-25.34],[133.20,-25.37],[133.17,-25.40],[133.13,-25.36]]]}',
      DateTime(2026, 12, 14).millisecondsSinceEpoch ~/ 1000,
    ],
  );
  await database.persistBoardImport(
    BoardImport.fromJson(
      scope: _scope,
      deviceSn: 'WA-028',
      item: {
        'batch_name': 'Summer fleece check',
        'delivery_state': 'MC_SYNC_PENDING',
        'availability': {'details_available': false, 'original_count': 0},
        'record': {
          'record_id': _recordId,
          'batch_id': 28,
          'animal_id': 'AU-004218',
          'time': '2026-12-14 10:05:00',
          'measured_at': '2026-12-14T10:05:00+10:00',
          'mode': 0,
          'source': 0,
          'unit': 'μm',
          'stats': {
            'mean': 19.8,
            'stddev': 3.2,
            'cv': 16.16,
            'minimum': 14,
            'maximum': 24,
            'median': 20,
            'points': 240,
            'bins': _bins,
          },
          'distribution': {
            'bin_width_um': 1,
            'bins': List<int>.generate(
              256,
              (index) => index < _bins.length ? _bins[index] : 0,
            ),
          },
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
      },
    ),
  );

  final session = DeviceSession(
    id: 'visual-qa-session',
    scope: _scope,
    identity: const DeviceIdentity(
      productType: DeviceProductType.woolAnalyzer,
      deviceSn: 'WA-028',
    ),
    transport: DeviceLocalHttpClient(Uri.parse('http://10.42.0.1:8080')),
  );

  runApp(
    ProviderScope(
      overrides: [
        ranchMembershipsProvider.overrideWith(
          (_) => [
            RanchMembership(
              ranch: {
                'id': _scope.ranchId,
                'name': 'My Ranch',
                'time_zone': 'Australia/Sydney',
              },
              role: RanchRole.owner,
            ),
          ],
        ),
        activeRanchIdProvider.overrideWith((_) => _scope.ranchId),
        ranchDatabaseProvider.overrideWithValue(database),
        woolDatabaseProvider.overrideWithValue(database),
      ],
      child: _VisualQaApp(database: database, scope: _scope, session: session),
    ),
  );
}

class _VisualQaApp extends StatefulWidget {
  const _VisualQaApp({
    required this.database,
    required this.scope,
    required this.session,
  });

  final RanchDatabase database;
  final RanchScope scope;
  final DeviceSession session;

  @override
  State<_VisualQaApp> createState() => _VisualQaAppState();
}

class _VisualQaAppState extends State<_VisualQaApp> {
  var _selectedIndex = 0;
  var _locale = const Locale('zh', 'CN');

  @override
  void dispose() {
    widget.session.close();
    widget.database.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: moxtonTheme(),
    locale: _locale,
    localizationsDelegates: const [
      RanchStrings.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'AU')],
    home: Builder(
      builder: (context) => Scaffold(
        body: IndexedStack(
          index: _selectedIndex,
          children: [
            RanchHomePage(
              scope: widget.scope,
              onScan: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => WoolDevicePage(session: widget.session),
                ),
              ),
            ),
            WoolReportsPage(scope: widget.scope),
            RanchProfilePage(
              scope: widget.scope,
              developmentBootstrap: false,
              onLocaleChanged: (locale) => setState(() => _locale = locale),
            ),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _selectedIndex,
          onDestinationSelected: (index) =>
              setState(() => _selectedIndex = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: '牧场',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart),
              label: '报告',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: '我的',
            ),
          ],
        ),
      ),
    ),
  );
}
