import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

void main() {
  const a = RanchScope(userId: 'alice', ranchId: 'north');
  const b = RanchScope(userId: 'bob', ranchId: 'north');
  const c = RanchScope(userId: 'alice', ranchId: 'south');
  const photo = 'verified/fixed-assets/a1/p1';
  late Directory root;
  late CloudHttpClient client;
  late PrivatePhotoCache cache;
  final requests = <Uri>[];
  var status = 200;
  Completer<void>? pause;
  PrivatePhotoCache makeCache() => PrivatePhotoCache(
    directory: () async => root,
    maxBytes: 6,
    media: SignedMediaTransport(
      transport: MockClient((request) async {
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.url.queryParameters['signature'], 'ephemeral');
        await pause?.future;
        return http.Response.bytes([1, 2], 200);
      }),
    ),
  );
  setUp(() {
    requests.clear();
    status = 200;
    pause = null;
    root = Directory.systemTemp.createTempSync('ranch-photos-');
    client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          jsonEncode({
            'download_url':
                'https://oss.example.test/image?signature=ephemeral',
          }),
          status,
        );
      }),
    );
    cache = makeCache();
  });
  tearDown(() async {
    cache.dispose();
    client.close();
    await root.delete(recursive: true);
  });

  Future<File?> getPhoto(
    RanchScope scope, {
    PhotoVariant variant = PhotoVariant.thumb,
    bool online = true,
    String key = photo,
  }) => cache.resolve(
    scope: scope,
    objectKey: key,
    variant: variant,
    client: client,
    online: online,
  );

  test('缩略图与原图分别换链，合并并发请求，跨账号和牧场禁止复用', () async {
    final files = await Future.wait([getPhoto(a), getPhoto(a)]);
    expect(files.first!.path, files.last!.path);
    expect(await getPhoto(b, online: false), isNull);
    expect(await getPhoto(c, online: false), isNull);
    expect(
      await getPhoto(a, variant: PhotoVariant.original, online: false),
      isNull,
    );
    final original = await getPhoto(a, variant: PhotoVariant.original);
    expect(original!.path, isNot(files.first!.path));
    expect(
      requests.map((url) => url.path),
      everyElement('/api/v1/ranches/north/fixed-assets/a1/photos/p1/download'),
    );
    expect(requests.map((url) => url.query), [
      'variant=thumb',
      'variant=original',
    ]);
    cache.dispose();
    cache = makeCache();
    expect((await getPhoto(a, online: false))!.path, files.first!.path);
    expect(requests, hasLength(2));
    for (final file in root.listSync().whereType<File>()) {
      expect(file.path, isNot(contains('ephemeral')));
      expect(file.readAsBytesSync(), [1, 2]);
    }
  });

  test('LRU 命中更新顺序，403 按账号和牧场清理', () async {
    await getPhoto(a);
    await getPhoto(b);
    await getPhoto(c);
    await getPhoto(a);
    await getPhoto(a, variant: PhotoVariant.original);
    expect(await getPhoto(b, online: false), isNull);
    expect(await getPhoto(a, online: false), isNotNull);
    status = 403;
    expect(await getPhoto(a, key: 'verified/fixed-assets/a1/p2'), isNull);
    expect(await getPhoto(a, online: false), isNull);
    expect(
      await getPhoto(a, variant: PhotoVariant.original, online: false),
      isNull,
    );
    expect(await getPhoto(c, online: false), isNotNull);
  });

  test('退出清空同一账号的所有牧场，未完成的下载不能重新写回', () async {
    await getPhoto(a);
    await getPhoto(b);
    await getPhoto(c);
    pause = Completer<void>();
    final pending = getPhoto(a, variant: PhotoVariant.original);
    while (requests.length < 4) {
      await Future<void>.delayed(Duration.zero);
    }
    await cache.clear(a.userId);
    pause!.complete();
    expect(await pending, isNull);
    expect(await getPhoto(a, online: false), isNull);
    expect(await getPhoto(c, online: false), isNull);
    expect(await getPhoto(b, online: false), isNotNull);
    expect(root.listSync(), hasLength(1));
  });

  test('任务与收据路径按业务校验，拒绝越权和异常对象键', () async {
    expect(
      privatePhotoPath(a, 'verified/tasks/t1/p1', PhotoVariant.original),
      '/ranches/north/tasks/t1/photos/p1/download?variant=original',
    );
    expect(
      privatePhotoPath(
        a,
        'verified/finance/north/p1',
        PhotoVariant.thumb,
        transactionId: 'tx',
      ),
      '/ranches/north/finance/transactions/tx/receipts/p1/download?variant=thumb',
    );
    expect(
      privatePhotoPath(
        c,
        'verified/finance/north/p1',
        PhotoVariant.thumb,
        transactionId: 'tx',
      ),
      isNull,
    );
    for (final key in [
      'verified/fixed-assets/../p1',
      'verified/tasks/t1/a?key=1',
      'https://oss.test/p1',
      'staging/p1',
    ]) {
      expect(await getPhoto(a, key: key), isNull);
    }
    expect(requests, isEmpty);
  });

  test('关闭并重新打开 SQLite 后保留完整快照，仅持久化对象键', () async {
    final file = File('${root.path}/assets.sqlite');
    var db = RanchDatabase.open(file);
    const snapshot = AssetSnapshot(
      [
        {
          'id': 'a1',
          'photos': [
            {'object_key': photo, 'download_url': 'https://signed'},
            'https://signed',
          ],
        },
      ],
      [
        {'name': 'Merino'},
      ],
      [
        {'name': 'North'},
      ],
      [],
    );
    await db.saveAssets(a, snapshot);
    await db.close();
    db = RanchDatabase.open(file);
    try {
      final restored = (await db.readAssets(a))!;
      expect(restored.assets.single['photos'], [photo]);
      expect(restored.flocks.single['name'], 'Merino');
      expect(restored.zones.single['name'], 'North');
      expect(await db.readAssets(b), isNull);
      expect(await db.readAssets(c), isNull);
      await db.clearAssets(a.userId, ranchId: a.ranchId);
      expect(await db.readAssets(a), isNull);
    } finally {
      await db.close();
    }
  });
}
