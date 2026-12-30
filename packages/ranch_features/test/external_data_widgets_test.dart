import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_features/src/ranch_day.dart';
import 'package:ranch_ui/ranch_ui.dart';

const _scope = RanchScope(userId: 'u-ext', ranchId: 'r-ext');

Widget _mount({
  required Widget child,
  required CloudHttpClient client,
  required Locale locale,
}) => ProviderScope(
  overrides: [cloudHttpClientProvider.overrideWithValue(client)],
  child: MaterialApp(
    theme: moxtonTheme(),
    locale: locale,
    supportedLocales: ranchSupportedLocales,
    localizationsDelegates: ranchLocalizationsDelegates,
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: true,
        textScaler: const TextScaler.linear(1.3),
      ),
      child: inner!,
    ),
    home: Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: MoxtonSpacing.pageSides,
          child: child,
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('牧场日期支持澳新跨年、夏令时切换和半小时时差', () {
    final midnight = DateTime.utc(2026, 12, 31, 13, 30);
    expect(ranchDay(midnight, 'Australia/Sydney'), DateTime.utc(2027));
    expect(
      ranchDay(midnight, 'Australia/Brisbane'),
      DateTime.utc(2026, 12, 31),
    );
    expect(ranchDay(midnight, 'Australia/Adelaide'), DateTime.utc(2027));
    expect(
      ranchDay(DateTime.utc(2026, 7, 1, 13, 30), 'Australia/Sydney'),
      DateTime.utc(2026, 7, 1),
    );
    expect(
      ranchDay(DateTime.utc(2026, 12, 31, 11), 'Pacific/Auckland'),
      DateTime.utc(2027),
    );
  });
  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    test('按牧场当地日历区分今天、明天和星期，纯日期不偏移 ${locale.languageCode}', () async {
      final strings = await RanchStrings.loadLocale(locale.languageCode);
      final en = locale.languageCode == 'en';
      String label(String raw) => weatherDateLabel(
        raw,
        now: DateTime.utc(2026, 12, 28, 14),
        timeZone: 'Australia/Sydney',
        strings: strings,
      );
      expect(label('2026-12-28T13:00:00Z'), en ? 'Today' : '今天');
      expect(label('2026-12-30'), en ? 'Tomorrow' : '明天');
      expect(label('2026-12-30T15:00:00Z'), en ? 'Thu 31/12' : '周四 12/31');
      expect(label('2027-01-01T00:00:00+11:00'), en ? 'Fri 01/01' : '周五 01/01');
      expect(label(''), '—');
    });

    testWidgets(
      'RanchWeatherPillSection shows temp, rain warning badge and 7-day sheet (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            expect(request.url.path, '/api/v1/ranches/r-ext/weather');
            return http.Response(
              jsonEncode({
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
                    'date': '2020-12-26T00:00:00Z',
                    'high_c': 25.0,
                    'low_c': 13.0,
                    'precipitation_probability': 75,
                    'rain_mm': 12.4,
                    'rain_warning': true,
                  },
                  {
                    'date': '2020-12-27T00:00:00Z',
                    'high_c': 27.0,
                    'low_c': 14.0,
                    'precipitation_probability': 5,
                    'rain_mm': 0.0,
                    'rain_warning': false,
                  },
                  {
                    'date': '2020-12-28',
                    'rain_mm': 0.4,
                    'precipitation_probability': 5,
                  },
                  {'date': '2020-12-29', 'high_c': 20},
                  {'date': '2020-12-30', 'rain_warning': true},
                  {'date': '2020-12-31', 'rain_mm': 0},
                  {'date': '2021-01-01', 'precipitation_probability': 40},
                  {'date': '2021-01-02', 'rain_warning': true},
                ],
              }),
              200,
            );
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          _mount(
            client: client,
            locale: locale,
            child: const RanchWeatherPillSection(scope: _scope),
          ),
        );
        await tester.pumpAndSettle();

        final pill = find.byType(MoxtonWeatherPillBar);
        expect(pill, findsOneWidget);
        // 1.3x 字号下单行紧凑天气条仍保持紧凑高度且无溢出。
        expect(tester.getSize(pill).height, lessThanOrEqualTo(48));
        expect(find.text('22°C'), findsOneWidget);

        final strings = RanchStrings.of(tester.element(pill));
        expect(find.text(strings.text('weatherRainAlert')), findsOneWidget);

        await tester.tap(pill);
        await tester.pumpAndSettle();

        final sheet = find.byType(MoxtonWeatherForecastSheetContent);
        expect(sheet, findsOneWidget);
        final en = locale.languageCode == 'en';
        final date = find.text(en ? 'Sat 26/12' : '周六 12/26');
        final rain = find.text('75% · 12.4 mm');
        final temp = find.text('13° / 25°');
        final model = tester.widget<MoxtonWeatherForecastSheetContent>(sheet);
        expect(model.days, hasLength(7));
        expect(
          model.rainBannerText,
          strings.text('weatherRainAlertBanner', {'count': 2}),
        );
        expect(model.metrics.join(), contains('62%'));
        expect(model.metrics.join(), contains('18'));
        expect(model.metrics.join(), contains('22°C'));
        expect(
          tester.getCenter(date).dy,
          closeTo(tester.getCenter(rain).dy, 1),
        );
        expect(
          tester.getCenter(rain).dy,
          closeTo(tester.getCenter(temp).dy, 1),
        );
        expect(tester.getCenter(date).dx, lessThan(tester.getCenter(rain).dx));
        expect(tester.getCenter(rain).dx, lessThan(tester.getCenter(temp).dx));
        expect(tester.widget<Text>(rain).style?.color, MoxtonColors.warning);
        expect(
          tester.widget<Text>(temp).style?.fontFeatures,
          MoxtonType.figures,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.byIcon(Icons.water_drop_outlined),
          ),
          findsNWidgets(5),
        );
        expect(find.text(en ? 'Dry' : '无雨'), findsNWidgets(2));
        expect(find.text('5% · 0.4 mm'), findsOneWidget);
        expect(find.text('—'), findsOneWidget);
        expect(find.text('40%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RanchWeatherTopAction renders compact chip with temp, rain alert and 7-day sheet (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            expect(request.url.path, '/api/v1/ranches/r-ext/weather');
            return http.Response(
              jsonEncode({
                'available': true,
                'current': {
                  'temperature_c': 13.2,
                  'condition_code': 'LIGHT_RAIN',
                  'description': 'Light Rain',
                },
                'forecast': [
                  {
                    'date': '2026-12-29T00:00:00Z',
                    'high_c': 16.0,
                    'low_c': 9.0,
                    'precipitation_probability': 80,
                    'rain_mm': 8.2,
                    'rain_warning': true,
                  },
                ],
              }),
              200,
            );
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          _mount(
            client: client,
            locale: locale,
            child: const Row(
              children: [
                Expanded(child: Text('My Ranch')),
                RanchWeatherTopAction(scope: _scope),
                IconButton(onPressed: null, icon: Icon(Icons.add)),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final chip = find.byKey(const ValueKey('home-top-weather-btn'));
        expect(chip, findsOneWidget);
        expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
        expect(find.text('13°C'), findsOneWidget);

        await tester.tap(chip);
        await tester.pumpAndSettle();

        expect(find.byType(MoxtonWeatherForecastSheetContent), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MlaMarketSection shows 4 AU indicators, c/kg cwt and MLA attribution (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final client = CloudHttpClient(
          Uri.parse('https://api.example.test'),
          credentials: const CloudCredential('token'),
          transport: MockClient((request) async {
            expect(request.url.path, '/api/v1/market/livestock-indicators');
            return http.Response(
              jsonEncode({
                'available': true,
                'source': 'Meat & Livestock Australia (MLA)',
                'indicators': [
                  {
                    'code': 'TRADE_LAMB',
                    'name': 'Trade Lamb',
                    'species': 'SHEEP',
                    'price_c_kg_cwt': 742.5,
                    'change_c_kg_cwt': 12.4,
                    'date': '2026-12-24',
                  },
                  {
                    'code': 'HEAVY_LAMB',
                    'name': 'Heavy Lamb',
                    'species': 'SHEEP',
                    'price_c_kg_cwt': 768.0,
                    'change_c_kg_cwt': 8.2,
                    'date': '2026-12-24',
                  },
                  {
                    'code': 'MUTTON',
                    'name': 'Mutton',
                    'species': 'SHEEP',
                    'price_c_kg_cwt': 415.0,
                    'change_c_kg_cwt': -6.5,
                    'date': '2026-12-24',
                  },
                  {
                    'code': 'EYCI',
                    'name': 'EYCI / Young Cattle',
                    'species': 'CATTLE',
                    'price_c_kg_cwt': 658.3,
                    'change_c_kg_cwt': 4.1,
                    'date': '2026-12-24',
                  },
                ],
              }),
              200,
            );
          }),
        );
        addTearDown(client.close);

        await tester.pumpWidget(
          _mount(
            client: client,
            locale: locale,
            child: const MlaMarketSection(scope: _scope),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MoxtonMarketIndicatorCard), findsOneWidget);
        final zh = locale.languageCode == 'zh';
        expect(find.text(zh ? '标准羔羊' : 'Trade lamb'), findsOneWidget);
        expect(find.text(zh ? '重型羔羊' : 'Heavy lamb'), findsOneWidget);
        expect(find.text(zh ? '成年羊肉' : 'Mutton'), findsOneWidget);
        expect(find.text('EYCI'), findsOneWidget);
        expect(find.text('742.5'), findsOneWidget);
        expect(find.text('+12.4'), findsOneWidget);
        expect(find.text('-6.5'), findsOneWidget);
        expect(find.text('c/kg cwt'), findsOneWidget);
        expect(
          find.textContaining('Meat & Livestock Australia (MLA)'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('离线时两个天气入口均不占位', (tester) async {
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((_) async => throw http.ClientException('offline')),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      _mount(
        client: client,
        locale: const Locale('en', 'AU'),
        child: const Column(
          children: [
            RanchWeatherTopAction(scope: _scope),
            RanchWeatherPillSection(scope: _scope),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(RanchWeatherPillSection)), Size.zero);
    expect(tester.getSize(find.byType(RanchWeatherTopAction)), Size.zero);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Silently hides weather and MLA sections when available=false or offline',
    (tester) async {
      final unavailableClient = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('token'),
        transport: MockClient((request) async {
          if (request.url.path.endsWith('/weather')) {
            return http.Response(
              jsonEncode({'available': false, 'reason': 'NOT_CONFIGURED'}),
              200,
            );
          }
          throw http.ClientException('offline');
        }),
      );
      addTearDown(unavailableClient.close);

      await tester.pumpWidget(
        _mount(
          client: unavailableClient,
          locale: const Locale('zh', 'CN'),
          child: const Column(
            children: [
              RanchWeatherPillSection(scope: _scope),
              MlaMarketSection(scope: _scope),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MoxtonWeatherPillBar), findsNothing);
      expect(find.byType(MoxtonMarketIndicatorCard), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
