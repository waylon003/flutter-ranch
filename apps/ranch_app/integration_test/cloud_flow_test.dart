import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/main.dart' as app;
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real account restores ranch, imports board, ACKs, uploads and downloads verified photos',
    (tester) async {
      const email = String.fromEnvironment('E2E_EMAIL'),
          password = String.fromEnvironment('E2E_PASSWORD');
      const code = String.fromEnvironment('E2E_BOARD_CODE'),
          ranchId = String.fromEnvironment('E2E_RANCH_ID');
      const proof = String.fromEnvironment('E2E_CLAIM_PROOF');
      expect(email, isNotEmpty, reason: '使用本机未入库 app-defines.json 运行此测试');
      expect(proof, isNotEmpty, reason: '运行前生成5分钟有效的独立设备所有权证明');
      await const FlutterSecureStorage().deleteAll();
      app.main();
      Future<void> until(bool Function() condition) async {
        final deadline = DateTime.now().add(const Duration(seconds: 45));
        while (!condition()) {
          if (DateTime.now().isAfter(deadline)) fail('等待真实链路状态超时');
          await tester.pump(const Duration(milliseconds: 200));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      await until(() => find.byType(RanchSignInPage).evaluate().isNotEmpty);
      var strings = RanchStrings.of(
        tester.element(find.byType(RanchSignInPage)),
      );
      await tester.ensureVisible(find.text(strings.text('usePassword')));
      await tester.tap(find.text(strings.text('usePassword')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), email);
      await tester.enterText(find.byType(TextFormField).at(1), password);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      final signIn = find.widgetWithText(FilledButton, strings.text('signIn'));
      await until(() => tester.widget<FilledButton>(signIn).onPressed != null);
      await tester.ensureVisible(signIn);
      await tester.tap(signIn);
      await until(() => find.byType(NavigationBar).evaluate().isNotEmpty);
      final context = tester.element(find.byType(NavigationBar));
      final container = ProviderScope.containerOf(context);
      final scope = container.read(app.appRanchScopeProvider);
      expect(scope.ranchId, ranchId);
      expect(container.read(activeRanchRoleProvider), RanchRole.owner);
      final target = parseWoolConnectionCode(code)!;
      final session = await container
          .read(woolConnectionServiceProvider)
          .connect(target, DeviceConnectContext(scope: scope, role: 'owner'));
      container.read(woolActiveSessionProvider.notifier).state = session;
      if (proof.isNotEmpty) {
        await container
            .read(woolCloudSyncProvider)
            .submitClaim(
              scope,
              sn: session.identity.deviceSn,
              name: 'AVD analyzer',
              proof: proof,
            );
      }
      final imported = await container
          .read(woolSyncServiceProvider)
          .synchronize(session, includeDelivered: true);
      expect(imported.imported + imported.duplicates, 5);
      final db = container.read(app.appRanchDatabaseProvider);
      expect(await db.pendingAcks(scope, session.identity.deviceSn), isEmpty);
      await db.resumeCloudTasks(scope);
      await container.read(woolCloudSyncProvider).run(scope);
      await container.read(woolCloudReportsProvider)!.refresh(scope);
      final records = await container
          .read(woolCloudReportsProvider)!
          .merged(scope);
      expect(records, hasLength(5));
      expect(records.every((r) => r.receivedAt != null), isTrue);
      final record = records.first;
      final photos = container.read(woolPhotoServiceProvider);
      await photos.manifest(session, record.recordId);
      await photos.download(
        session,
        recordId: record.recordId,
        photoIndex: 0,
        variant: 'original',
      );
      await container
          .read(woolCloudPhotoProvider)
          .uploadCached(scope, confirmCellular: (bytes) async => true);
      final restored = await container
          .read(woolCloudPhotoProvider)
          .download(
            scope,
            recordId: record.recordId,
            photoIndex: 0,
            variant: 'original',
          );
      expect(await restored.length(), greaterThan(0));
      expect(
        (await db.listPhotos(
          scope,
          record.recordId,
        )).where((p) => p.variant == 'original').single.uploadState,
        'uploaded',
      );
      await tester.tap(
        find.byType(NavigationBar).evaluate().isEmpty
            ? find.text('Reports')
            : find.byIcon(Icons.bar_chart_outlined),
      );
      await tester.pumpAndSettle();
      await binding.convertFlutterSurfaceToImage();
      await tester.pump();
      await binding.takeScreenshot('4b2-cloud-reports');
      binding.reportData = {
        ...?binding.reportData,
        'records': records.length,
        'ackPending': 0,
        'photoVerified': true,
        'claimConfirmed': proof.isNotEmpty,
        'ranch': ranchId,
      };
      await session.close();
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
