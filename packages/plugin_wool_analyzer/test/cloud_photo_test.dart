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
  test(
    'cellular upload shows exact cached byte size and cancellation sends nothing',
    () async {
      final db = RanchDatabase.memory();
      const scope = RanchScope(userId: 'account', ranchId: 'ranch');
      const id = 'cc576615-e1f9-4ffd-b2ae-16d9fb624bcb';
      final bytes = [1, 2, 3], digest = sha256.convert([1, 2, 3]).toString();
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
      await db.close();
    },
  );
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
