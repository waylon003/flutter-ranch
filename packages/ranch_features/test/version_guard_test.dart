import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  test('按数字比较三段版本与构建号，无效版本放行', () {
    for (final (local, latest, block) in [
      ('1.2.9', '1.2.10', true),
      ('1.10.0', '1.9.0', false),
      ('1.2.3+2', '1.2.3+10', true),
      ('1.2.3+10', '1.2.3+2', false),
      ('1.2.3+2', '1.2.3', false),
      ('1.2.3', '1.2.3', false),
      ('1.2.3', 'invalid', false),
      ('', '1.0.0', false),
      ('1.0.0', '2.0', false),
    ]) {
      expect(
        requiresRanchUpdate(
          installed: local,
          latest: latest,
          forceUpdate: true,
        ),
        block,
        reason: '$local / $latest',
      );
    }
  });
  for (final (latest, force, block) in [
    ('1.2.4', true, true),
    ('1.2.3+4', true, false),
    ('1.2.2', true, false),
    ('1.2.4', false, false),
    ('1.2.3+5', true, true),
    ('1.2.3', true, false),
  ]) {
    testWidgets('本机 1.2.3+4，发布 $latest 强更 $force，拦截 $block', (tester) async {
      const channel = MethodChannel('moxton.ranch/network_settings');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'installedVersion');
        return {'version': '1.2.3', 'build': '4'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        transport: MockClient((req) async {
          expect(req.url.path, '/api/v1/system/app-version');
          return http.Response(
            jsonEncode({'force_update': force, 'latest_version': latest}),
            200,
          );
        }),
      );
      addTearDown(cloud.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [cloudHttpClientProvider.overrideWithValue(cloud)],
          child: MaterialApp(
            theme: moxtonTheme(),
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            home: const RanchVersionGuard(child: Text('content')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(RanchVersionPage),
        block ? findsOneWidget : findsNothing,
      );
      expect(find.text('content'), block ? findsNothing : findsOneWidget);
    });
  }
}
