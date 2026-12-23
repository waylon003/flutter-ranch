import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp('cloud-photo-test'),
  );
  tearDown(() => dir.delete(recursive: true));
  const scope = RanchScope(userId: 'account', ranchId: 'ranch');
  const id = 'cc576615-e1f9-4ffd-b2ae-16d9fb624bcb';
  const bytes = [1, 2, 3];
  final digest = sha256.convert(bytes).toString();

  Future<RanchDatabase> cachedPhoto() async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    final file = File('${dir.path}/cached.jpg');
    await file.writeAsBytes(bytes);
    await db.persistBoardImport(
      BoardImport(
        scope: scope,
        deviceSn: 'WA',
        batchName: 'batch',
        recordId: id,
        sourceBatchId: 1,
        animalId: '0001',
        record: {
          'stats': {'bins': List.filled(31, 0)},
          'distribution': {'bins': List.filled(256, 0), 'bin_width_um': 1},
        },
        availability: {'original_count': 1, 'details_available': true},
      ),
    );
    await db.markCloudSynced(scope, id);
    await db.saveBoardPhotoManifest(scope, id, [
      {
        'photo_index': 0,
        'variant': 'original',
        'available': true,
        'byte_size': 3,
        'sha256': digest,
      },
    ]);
    await db.markPhotoCached(
      scope: scope,
      recordId: id,
      photoIndex: 0,
      variant: 'original',
      path: file.path,
      byteSize: 3,
      sha256: digest,
    );
    return db;
  }

  test(
    'cellular upload shows exact cached byte size and cancellation sends nothing',
    () async {
      final db = await cachedPhoto();
      var requests = 0, prompts = 0;
      final service = CloudWoolPhotoService(
        database: db,
        isCellular: () async => true,
        client: CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('cloud-secret'),
          transport: MockClient((_) async {
            requests++;
            return http.Response('{}', 200);
          }),
        ),
      );
      expect(
        await service.uploadCached(
          scope,
          confirmCellular: (size) async {
            prompts++;
            expect(size, 3);
            return false;
          },
        ),
        isFalse,
      );
      expect(prompts, 1);
      expect(requests, 0);
      expect((await db.listPhotos(scope, id)).single.uploadState, 'pending');
    },
  );
  group('测毛照片签名与中断恢复', () {
    late RanchDatabase db;
    late CloudWoolPhotoService service;
    late Future<http.Response> Function(http.Request) storage;
    late int signs, transfers, confirms;
    late bool writable, expired, denied, wrongPhoto;
    late List<int> prompts;

    setUp(() async {
      db = await cachedPhoto();
      signs = transfers = confirms = 0;
      writable = true;
      expired = denied = wrongPhoto = false;
      prompts = [];
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('token'),
        transport: MockClient((r) async {
          if (r.url.path.endsWith('/complete')) {
            confirms++;
            expect(jsonDecode(r.body)['completion_token'], 'token-$signs');
            return http.Response(
              jsonEncode({
                'photo_index': wrongPhoto ? 1 : 0,
                'variant': 'original',
                'sha256': digest,
                'byte_size': bytes.length,
              }),
              200,
            );
          }
          signs++;
          if (denied) return http.Response('{"code":"FORBIDDEN"}', 403);
          return http.Response(
            jsonEncode({
              'upload_id': 'upload',
              'completion_token': 'token-$signs',
              'method': 'PUT',
              'headers': <String, String>{},
              'upload_url': 'https://object.invalid/put/$signs',
              'download_url': 'https://object.invalid/get/$signs',
              'expires_at': DateTime.utc(
                expired && signs == 1 ? 2000 : 2100,
              ).toIso8601String(),
              'byte_size': bytes.length,
              'sha256': digest,
            }),
            200,
          );
        }),
      );
      addTearDown(cloud.close);
      final objects = SignedPhotoTransport(
        transport: MockClient((r) async {
          transfers++;
          expect(r.url.pathSegments.last, '$signs');
          expect(r.headers['authorization'], isNull);
          return storage(r);
        }),
      );
      addTearDown(objects.close);
      service = CloudWoolPhotoService(
        database: db,
        client: cloud,
        objects: objects,
        supportDirectory: dir,
        isAuthorized: (_) => writable,
        isCellular: () async => true,
      );
    });
    Future<bool> upload({bool allowRepeat = true}) => service.uploadCached(
      scope,
      confirmCellular: (size) async {
        prompts.add(size);
        return prompts.length == 1 || allowRepeat;
      },
    );
    Future<File> download() => service.download(
      scope,
      recordId: id,
      photoIndex: 0,
      variant: 'original',
    );
    Future<String> state() async =>
        (await db.listPhotos(scope, id)).single.uploadState;
    Matcher failure(String code) =>
        throwsA(isA<RanchFailure>().having((e) => e.code, 'code', code));

    test('已过期的签名不发送文件，重签后使用新凭据确认', () async {
      expired = true;
      storage = (_) async => http.Response('', 200);
      expect(await upload(), isTrue);
      expect((signs, transfers, confirms), (2, 1, 1));
      expect(prompts, [3]);
      expect(await state(), 'uploaded');
    });
    test('对象存储拒绝后只重签一次，蜂窝重传需再次确认', () async {
      storage = (_) async => http.Response('', transfers == 1 ? 403 : 200);
      expect(await upload(), isTrue);
      expect((signs, transfers, confirms), (2, 2, 1));
      expect(prompts, [3, 3]);
      expect(await state(), 'uploaded');
    });
    test('取消蜂窝重传时保留待备份原图', () async {
      storage = (_) async => http.Response('', 403);
      expect(await upload(allowRepeat: false), isFalse);
      expect((signs, transfers, confirms), (1, 1, 0));
      expect(await state(), 'pending');
    });
    test('对象连续拒绝时停止，业务接口撤权不再发起重签', () async {
      storage = (_) async => http.Response('', 403);
      await expectLater(upload(), failure('OBJECT_SIGNATURE_REJECTED'));
      expect((signs, transfers, confirms), (2, 2, 0));
      denied = true;
      await expectLater(upload(), failure('FORBIDDEN'));
      expect((signs, transfers, confirms), (3, 2, 0));
      expect(await state(), 'pending');
    });
    test('传输过程中撤权后不再续签或重传', () async {
      storage = (_) async {
        writable = false;
        return http.Response('', 403);
      };
      expect(await upload(), isFalse);
      expect((signs, transfers, confirms), (1, 1, 0));
      expect(prompts, [3]);
      expect(await state(), 'pending');
    });
    test('网络中断保留原图，用户重试后才能确认', () async {
      storage = (r) async => throw http.ClientException('断开', r.url);
      await expectLater(upload(), failure('OBJECT_UPLOAD_FAILED'));
      expect((signs, transfers, confirms), (1, 1, 0));
      expect(await state(), 'pending');
      storage = (_) async => http.Response('', 200);
      expect(await upload(), isTrue);
      expect((signs, transfers, confirms), (2, 2, 1));
      expect(await state(), 'uploaded');
    });
    test('摘要和大小相同但确认序号不匹配时保留待传', () async {
      wrongPhoto = true;
      storage = (_) async => http.Response('', 200);
      await expectLater(upload(), failure('PHOTO_INTEGRITY_FAILED'));
      expect((signs, transfers, confirms), (1, 1, 1));
      expect(await state(), 'pending');
    });
    test('只读成员不能申请云端照片下载签名', () async {
      writable = false;
      storage = (_) async => http.Response.bytes(bytes, 200);
      await expectLater(download(), failure('FORBIDDEN'));
      expect((signs, transfers, confirms), (0, 0, 0));
    });
    test('可导入成员在下载签名被拒后可以重签并校验文件', () async {
      storage = (_) async => transfers == 1
          ? http.Response('', 403)
          : http.Response.bytes(bytes, 200);
      final file = await download();
      expect(await file.readAsBytes(), bytes);
      expect((signs, transfers, confirms), (2, 2, 0));
    });
    test('下载期间被移出牧场时不再重签', () async {
      storage = (_) async {
        writable = false;
        return http.Response('', 403);
      };
      await expectLater(download(), failure('FORBIDDEN'));
      expect((signs, transfers, confirms), (1, 1, 0));
    });
    test('下载完成前降为只读时不留下新文件，不覆盖已有缓存', () async {
      final original = (await db.listPhotos(scope, id)).single.localPath;
      storage = (_) async {
        writable = false;
        return http.Response.bytes(bytes, 200);
      };
      await expectLater(download(), failure('FORBIDDEN'));
      final files = await dir
          .list(recursive: true)
          .where((f) => f is File)
          .toList();
      expect(files, hasLength(1));
      final photo = (await db.listPhotos(scope, id)).single;
      expect(photo.localPath, original);
      expect(await File(photo.localPath!).readAsBytes(), bytes);
    });
  });
  test('连接在读取文件前中断时及时返回且不暴露签名网址', () async {
    final file = await File('${dir.path}/early.jpg').writeAsBytes(bytes);
    final objects = SignedPhotoTransport(
      transport: MockClient.streaming(
        (request, _) async => throw http.ClientException('断开', request.url),
      ),
    );
    addTearDown(objects.close);
    await expectLater(
      objects
          .put({
            'method': 'PUT',
            'headers': <String, String>{},
            'upload_url': 'https://object.invalid/upload?signature=secret',
          }, file)
          .timeout(const Duration(seconds: 2)),
      throwsA(
        isA<RanchFailure>().having(
          (e) => e.code,
          'code',
          'OBJECT_UPLOAD_FAILED',
        ),
      ),
    );
  });
  test(
    'signed PUT sends exact headers without CloudBearer or device session',
    () async {
      final file = File('${dir.path}/photo.jpg');
      await file.writeAsBytes([1, 2, 3]);
      final objects = SignedPhotoTransport(
        transport: MockClient((r) async {
          expect(r.method, 'PUT');
          expect(r.bodyBytes, [1, 2, 3]);
          expect(r.headers['authorization'], isNull);
          expect(r.headers['x-device-session'], isNull);
          expect(r.headers['cookie'], isNull);
          expect(r.headers['x-custom-signed'], 'literal value');
          expect(r.followRedirects, isFalse);
          return http.Response('', 200);
        }),
      );
      await objects.put({
        'method': 'PUT',
        'upload_url': 'https://s3.invalid/object?signature=secret',
        'headers': {
          'Content-Type': 'image/jpeg',
          'Content-Length': '3',
          'x-custom-signed': 'literal value',
        },
      }, file);
    },
  );
  test(
    'download validates SHA-256 and discards invalid temporary file',
    () async {
      final bytes = [1, 2, 3];
      final objects = SignedPhotoTransport(
        transport: MockClient((r) async {
          expect(r.headers['authorization'], isNull);
          return http.Response.bytes(bytes, 200);
        }),
      );
      final target = File('${dir.path}/photo.jpg');
      await expectLater(
        objects.download({
          'download_url': 'https://s3.invalid/object',
          'byte_size': 3,
          'sha256': '0' * 64,
        }, target),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'PHOTO_INTEGRITY_FAILED',
          ),
        ),
      );
      expect(await target.exists(), isFalse);
      expect(await File('${target.path}.part').exists(), isFalse);
      final photo = await objects.download({
        'download_url': 'https://s3.invalid/object',
        'byte_size': 3,
        'sha256': sha256.convert(bytes).toString(),
      }, target);
      expect(await photo.readAsBytes(), bytes);
    },
  );
}
