import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _PreviewIdentity extends RanchIdentityController {
  _PreviewIdentity(super.ref);
  @override
  Future<List<String>> socialProviders() async => const ['google', 'apple'];
  @override
  Future<bool> socialAvailable() async => true;
  @override
  Future<Map<String, dynamic>> legal(String locale) async => {'version': 'qa'};
  @override
  Future<void> signIn({
    required String input,
    required String secret,
    required String legalVersion,
    String? challengeId,
    bool password = false,
    String? expectedUserId,
  }) async => throw const RanchFailure(
    FailureKind.unauthorized,
    code: 'INVALID_CREDENTIALS',
  );
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('邮箱登录与创建账号的中英文页面', (tester) async {
    Future<void> mount(bool english) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ranchIdentityControllerProvider.overrideWith(_PreviewIdentity.new),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: moxtonTheme(),
            localizationsDelegates: ranchLocalizationsDelegates,
            supportedLocales: ranchSupportedLocales,
            locale: english
                ? const Locale('en', 'AU')
                : const Locale('zh', 'CN'),
            builder: (c, w) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: TextScaler.linear(english ? 1.3 : 1)),
              child: w!,
            ),
            home: const RanchSignInPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> shot(String name) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await tester.pump();
      await binding.takeScreenshot(name);
      debugPrint('QAIMAGE $name');
      await Future<void>.delayed(const Duration(seconds: 1));
    }

    await mount(false);
    await binding.convertFlutterSurfaceToImage();
    await shot('authEmpty');
    await tester.enterText(
      find.byType(TextFormField).first,
      'owner@example.test',
    );
    await tester.enterText(find.byType(TextFormField).last, 'example-password');
    await shot('authReady');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await shot('authError');
    await mount(true);
    await shot('authPair');
    expect(find.text('Continue with Apple'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
    await tester.tap(find.text('Create account'));
    await shot('authCreate');
    expect(find.byType(CheckboxListTile), findsOneWidget);
  });
}
