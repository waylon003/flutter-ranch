import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

const scope = RanchScope(userId: 'alice', ranchId: 'r1');
const key = 'verified/fixed-assets/a1/p1';
const membership = RanchMembership(
  ranch: {'id': 'r1'},
  role: RanchRole.owner,
  effectivePerms: {
    'asset': {'level': 'admin'},
  },
);
const first = {
  'id': 'a1',
  'name': 'Tractor',
  'identifier': 'JD-4930',
  'zone_id': 'z1',
  'asset_group': 'PLANT',
  'meter_type': 'NONE',
  'status': 'MAINTENANCE',
  'photos': [
    {'object_key': key},
  ],
};
const snapshot = AssetSnapshot(
  [first],
  [
    {'id': 'f1', 'name': 'Merino', 'quantity': 4},
  ],
  [
    {'id': 'z1', 'name': 'North'},
  ],
  [],
);
void main() {
  late RanchDatabase db;
  late Directory root;
  late CloudHttpClient client;
  late PrivatePhotoCache cache;
  final variants = <String>[];
  var status = 200;
  var name = 'Tractor';
  var reads = 0;
  setUp(() {
    db = RanchDatabase.memory();
    root = Directory.systemTemp.createTempSync('asset-offline-');
    variants.clear();
    status = 200;
    reads = 0;
    name = 'Tractor';
    client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/download')) {
          variants.add(request.url.queryParameters['variant']!);
          return http.Response(
            '{"download_url":"https://oss.test/photo?signature=temp"}',
            200,
          );
        }
        if (path.endsWith('/fixed-assets')) {
          reads++;
          return http.Response(
            jsonEncode([
              {...first, 'name': name},
            ]),
            status,
          );
        }
        if (path.endsWith('/zones')) {
          return http.Response(jsonEncode(snapshot.zones), 200);
        }
        if (path.endsWith('/flocks')) {
          return http.Response(jsonEncode(snapshot.flocks), 200);
        }
        return http.Response('[]', 200);
      }),
    );
    cache = PrivatePhotoCache(
      directory: () async => root,
      media: SignedMediaTransport(
        transport: MockClient(
          (_) async => http.Response.bytes(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
            ),
            200,
          ),
        ),
      ),
    );
  });
  tearDown(() async {
    client.close();
    cache.dispose();
    await db.close();
    await root.delete(recursive: true);
  });
  ProviderContainer container(Stream<bool> network) => ProviderContainer(
    overrides: [
      activeRanchScopeProvider.overrideWithValue(scope),
      activeRanchMembershipProvider.overrideWithValue(membership),
      ranchDatabaseProvider.overrideWithValue(db),
      privatePhotoCacheProvider.overrideWithValue(cache),
      cloudHttpClientProvider.overrideWithValue(client),
      ranchInternetProvider.overrideWith((_) => network),
    ],
  );
  Future<void> open(WidgetTester tester, Stream<bool> network) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final providers = container(network);
    addTearDown(providers.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: providers,
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const FixedAssetsPage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> waitForImage(WidgetTester tester, Finder parent) async {
    final image = find.descendant(of: parent, matching: find.byType(RawImage));
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      if (image.evaluate().isNotEmpty &&
          tester.widget<RawImage>(image.first).image != null) {
        return;
      }
    }
    fail('未解码本地图片，已请求 $variants');
  }

  final cover = find.byKey(const ValueKey('asset-cover-a1'));
  testWidgets('重建页面和缓存服务后断网仍从磁盘解码封面，不再请求签名', (tester) async {
    await open(tester, Stream.value(true));
    await waitForImage(tester, cover);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    cache.dispose();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    cache = PrivatePhotoCache(
      directory: () async => root,
      media: SignedMediaTransport(),
    );
    await open(tester, Stream.value(false));
    await waitForImage(tester, cover);
    expect(tester.getSize(cover), const Size.square(56));
    expect(find.textContaining('JD-4930'), findsOneWidget);
    expect(find.text('North'), findsOneWidget);
    expect(find.text('维护中'), findsOneWidget);
    expect(find.textContaining('离线'), findsOneWidget);
    expect(reads, 1);
    expect(variants, ['thumb']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('列表解码 56×56 缩略图，编辑与详情按需换取原图并复用磁盘', (tester) async {
    await open(tester, Stream.value(true));
    expect(tester.getSize(cover), const Size.square(56));
    await waitForImage(tester, cover);
    expect(variants, ['thumb']);
    expect(find.textContaining('现场照片'), findsNothing);
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('asset-photo-tile-0'));
    await tester.ensureVisible(tile);
    await waitForImage(tester, tile);
    expect(variants, ['thumb', 'original']);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(cover);
    await tester.pumpAndSettle();
    await waitForImage(tester, find.byType(InteractiveViewer));
    expect(variants, ['thumb', 'original']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('离线快照保留编号、分区、状态和畜群，缺图回退，联网自动刷新', (tester) async {
    await db.saveAssets(scope, snapshot);
    final connection = StreamController<bool>()..add(false);
    addTearDown(connection.close);
    await open(tester, connection.stream);
    expect(find.text('Tractor'), findsOneWidget);
    expect(find.textContaining('JD-4930'), findsOneWidget);
    expect(find.text('North'), findsOneWidget);
    expect(find.text('维护中'), findsOneWidget);
    expect(find.textContaining('离线'), findsOneWidget);
    expect(find.byIcon(Icons.agriculture_outlined), findsOneWidget);
    expect(variants, isEmpty);
    expect(reads, 0);
    await tester.tap(find.text('畜群').first);
    await tester.pumpAndSettle();
    expect(find.text('Merino'), findsOneWidget);
    name = 'Refreshed';
    connection.add(true);
    await tester.pumpAndSettle();
    expect((await db.readAssets(scope))!.assets.first['name'], 'Refreshed');
    expect(find.textContaining('离线'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('接口异常使用本地快照，明确拒绝访问时清空快照', (tester) async {
    await db.saveAssets(scope, snapshot);
    status = 500;
    await open(tester, Stream.value(true));
    expect(find.text('Tractor'), findsOneWidget);
    expect(find.byType(RanchStateView), findsNothing);
    status = 403;
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('Tractor'), findsNothing);
    expect(await db.readAssets(scope), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('切换账号和退出均触发图片和资产快照清理', () async {
    final providers = container(Stream.value(true));
    addTearDown(providers.dispose);
    providers.read(privatePhotoLifecycleProvider);
    final auth = providers.read(ranchAuthSessionProvider.notifier);
    for (final id in ['alice', 'bob']) {
      final current = RanchScope(userId: id, ranchId: 'r1');
      auth.state = RanchAuthSession(
        userId: id,
        accessToken: 'token',
        expiresAt: DateTime(2030),
      );
      await db.saveAssets(current, snapshot);
      expect(
        await cache.resolve(
          scope: current,
          objectKey: key,
          variant: PhotoVariant.thumb,
          client: client,
          online: true,
        ),
        isNotNull,
      );
      auth.state = id == 'alice'
          ? RanchAuthSession(
              userId: 'bob',
              accessToken: 'next',
              expiresAt: DateTime(2030),
            )
          : null;
      expect(
        await cache.resolve(
          scope: current,
          objectKey: key,
          variant: PhotoVariant.thumb,
          client: client,
          online: false,
        ),
        isNull,
      );
      expect(await db.readAssets(current), isNull);
    }
  });
}
