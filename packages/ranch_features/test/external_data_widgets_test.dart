import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/ranch_features.dart';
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
  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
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
                    'date': '2026-12-26T00:00:00Z',
                    'high_c': 25.0,
                    'low_c': 13.0,
                    'precipitation_probability': 75,
                    'rain_mm': 12.4,
                    'rain_warning': true,
                  },
                  {
                    'date': '2026-12-27T00:00:00Z',
                    'high_c': 27.0,
                    'low_c': 14.0,
                    'precipitation_probability': 15,
                    'rain_mm': 0.0,
                    'rain_warning': false,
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

        expect(find.byType(MoxtonWeatherForecastSheetContent), findsOneWidget);
        final expectedDate = locale.languageCode == 'en'
            ? '26/12/2026'
            : '2026-12-26';
        expect(find.text(expectedDate), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RanchWeatherTopAction renders compact chip with temp, rain alert and 7-day sheet (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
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
