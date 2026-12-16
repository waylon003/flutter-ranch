import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_app/device_scanner.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  const validWoolSyncQr =
      'http://192.168.1.50:8080?mode=sync&sn=WA-001&token=0123456789abcdef0123456789abcdef&net=lan';

  group('classifyScannedCode 路由分流', () {
    test('普通扫一扫优先识别测毛仪同步码，其次识别产品机身码', () {
      final wool = classifyScannedCode(validWoolSyncQr);
      expect(wool, isA<QuickScanWoolSync>());
      expect((wool! as QuickScanWoolSync).rawCode, validWoolSyncQr);

      final product = classifyScannedCode(
        '{"sn":"SC-018","product_type":"ai_camera"}',
      );
      expect(product, isA<QuickScanProduct>());
      final parsedProduct = (product! as QuickScanProduct).parsed;
      expect(parsedProduct.sn, 'SC-018');
      expect(parsedProduct.productType, DeviceProductType.aiCamera);

      final plainSn = classifyScannedCode('WA-2026-09');
      expect(plainSn, isA<QuickScanProduct>());
      final parsedPlain = (plainSn! as QuickScanProduct).parsed;
      expect(parsedPlain.sn, 'WA-2026-09');
      expect(parsedPlain.productType, DeviceProductType.woolAnalyzer);

      expect(classifyScannedCode('not a valid code!'), isNull);
    });

    test('snOnly 模式可将测毛仪同步码直接提取为 SN', () {
      final extracted = classifyScannedCode(validWoolSyncQr, snOnly: true);
      expect(extracted, isA<QuickScanProduct>());
      final parsedExtracted = (extracted! as QuickScanProduct).parsed;
      expect(parsedExtracted.sn, 'WA-001');
      expect(parsedExtracted.productType, DeviceProductType.woolAnalyzer);
    });
  });

  group('QuickScanPage 交互与窄屏排版', () {
    testWidgets('识别无效码显示错误提示，点击手动输入按钮返回手动入口', (tester) async {
      QuickScanResult? popped;
      ValueChanged<String>? emitCode;

      await tester.pumpWidget(
        MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    popped = await Navigator.of(context).push<QuickScanResult>(
                      MaterialPageRoute(
                        builder: (_) => QuickScanPage(
                          scannerBuilder: (_, onRawCode) {
                            emitCode = onRawCode;
                            return const ColoredBox(color: Colors.black);
                          },
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      emitCode!('无效文本 123');
      await tester.pump();
      expect(find.text('未识别到有效的设备 SN 码，请对准产品二维码重试'), findsOneWidget);
      expect(popped, isNull);

      await tester.tap(find.text('手动输入 SN 码'));
      await tester.pumpAndSettle();
      expect(popped, isA<QuickScanManualEntry>());
    });

    testWidgets('snOnly 模式隐藏手动入口并直接回传产品码', (tester) async {
      QuickScanResult? popped;
      ValueChanged<String>? emitCode;

      await tester.pumpWidget(
        MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('en', 'AU'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    popped = await Navigator.of(context).push<QuickScanResult>(
                      MaterialPageRoute(
                        builder: (_) => QuickScanPage(
                          snOnly: true,
                          scannerBuilder: (_, onRawCode) {
                            emitCode = onRawCode;
                            return const ColoredBox(color: Colors.black);
                          },
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Enter SN manually'), findsNothing);
      emitCode!('https://moxton.com/q?sn=WA-088');
      await tester.pumpAndSettle();
      expect(popped, isA<QuickScanProduct>());
      expect((popped! as QuickScanProduct).parsed.sn, 'WA-088');
    });

    testWidgets('360dp 1.3x 缩放下中英文扫码页无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
        await tester.pumpWidget(
          MaterialApp(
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
            home: QuickScanPage(
              scannerBuilder: (_, _) => const ColoredBox(color: Colors.black),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
