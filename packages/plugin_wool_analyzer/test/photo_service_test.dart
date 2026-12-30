import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

const scope = RanchScope(userId: 'photo-user', ranchId: 'photo-ranch');
const recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

BoardImport photoImport() => BoardImport.fromJson(
  scope: scope,
  deviceSn: 'WA-PHOTO',
  item: {
    'batch_name': 'Photo batch',
    'delivery_state': 'MC_SYNC_PENDING',
    'availability': {'details_available': true, 'original_count': 1},
    'record': {
      'record_id': recordId,
      'batch_id': 1,
      'animal_id': '000017',
      'time': '2026-12-10 10:12:15',
      'measured_at': null,
      'mode': 0,
      'source': 0,
      'unit': 'μm',
      'stats': {
        'mean': 19.8,
        'stddev': 3.2,
        'cv': 16.16,
        'minimum': 18,
        'maximum': 22,
        'median': 20,
        'points': 1,
        'bins': List<int>.generate(31, (index) => index == 19 ? 1 : 0),
      },
      'distribution': {
        'bin_width_um': 1,
        'bins': List<int>.generate(256, (index) => index == 19 ? 1 : 0),
      },
      'complete': true,
      'requested': 1,
      'captured': 1,
      'analyzed': 1,
      'light': null,
      'comparison_id': '',
      'comparison_round': 0,
      'retest_group': null,
      'retest_number': 0,
    },
  },
);

void main() {
  test(
    'late original download cannot register after account departure has released its lock',
    () async {
      final database = RanchDatabase.memory();
      final directory = await Directory.systemTemp.createTemp('late-photo-');
      await database.persistBoardImport(photoImport());
      final ready = Completer<void>(), body = Completer<http.Response>();
      final bytes = [0xFF, 0xD8, 0xFF, 0xD9],
          digest = sha256.convert([0xFF, 0xD8, 0xFF, 0xD9]).toString();
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/manifest')) {
          return http.Response(
            jsonEncode({
              'record_id': recordId,
              'photos': [
                {
                  'photo_index': 0,
                  'variant': 'original',
                  'available': true,
                  'content_type': 'image/jpeg',
                  'byte_size': 4,
                  'sha256': digest,
                },
              ],
            }),
            200,
          );
        }
        ready.complete();
        return body.future;
      });
      final session = DeviceSession(
        id: 'late',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-PHOTO',
        ),
        transport: DeviceLocalHttpClient(
          Uri.parse('http://192.168.1.40:8080'),
          credentials: DeviceCredential(
            'device-secret',
            expiresAt: DateTime.utc(2100),
          ),
          transport: transport,
        ),
      );
      final download = WoolPhotoService(database, supportDirectory: directory)
          .download(
            session,
            recordId: recordId,
            photoIndex: 0,
            variant: 'original',
          );
      final checked = expectLater(
        download,
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'ACCOUNT_OPERATION_CANCELLED',
          ),
        ),
      );
      await ready.future;
      final release = await database.beginAccountDeparture(scope.userId);
      release();
      body.complete(
        http.Response.bytes(
          bytes,
          200,
          headers: {
            'content-type': 'image/jpeg',
            'content-length': '4',
            'x-content-sha256': digest,
          },
        ),
      );
      await checked;
      expect(
        (await database.listPhotos(scope, recordId)).single.downloadState,
        'not_cached',
      );
      expect((await database.pendingAccountBackup(scope.userId)).originals, 0);
      await session.close();
      await database.close();
      await directory.delete(recursive: true);
    },
  );
  test('photo downloader verifies bytes, Content-Length and SHA-256', () {
    final bytes = utf8.encode('deterministic photo bytes');
    final digest = sha256.convert(bytes).toString();
    expect(
      verifyPhotoBytes(
        bytes,
        expectedSize: bytes.length,
        expectedSha256: digest,
        contentLength: '${bytes.length}',
        contentSha256: digest,
      ),
      (size: bytes.length, sha256: digest),
    );
    for (final input in [
      (
        size: bytes.length + 1,
        digest: digest,
        contentLength: '${bytes.length}',
        contentDigest: digest,
      ),
      (
        size: bytes.length,
        digest: '0' * 64,
        contentLength: '${bytes.length}',
        contentDigest: digest,
      ),
      (
        size: bytes.length,
        digest: digest,
        contentLength: '${bytes.length + 1}',
        contentDigest: digest,
      ),
      (
        size: bytes.length,
        digest: digest,
        contentLength: '${bytes.length}',
        contentDigest: '0' * 64,
      ),
    ]) {
      expect(
        () => verifyPhotoBytes(
          bytes,
          expectedSize: input.size,
          expectedSha256: input.digest,
          contentLength: input.contentLength,
          contentSha256: input.contentDigest,
        ),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'PHOTO_INTEGRITY_FAILED',
          ),
        ),
      );
    }
  });

  test('maps reclaimed photos to the 410 user-facing state', () {
    const error = RanchFailure(FailureKind.notFound, code: 'PHOTO_GONE');
    expect(mapWoolPhotoFailure(error), isA<WoolPhotoGone>());
    expect(
      mapWoolPhotoFailure(
        const RanchFailure(FailureKind.notFound, code: 'PHOTO_NOT_AVAILABLE'),
      ),
      isA<WoolPhotoUnavailable>(),
    );
    expect(
      mapWoolPhotoFailure(
        const RanchFailure(FailureKind.notFound, code: 'NOT_FOUND'),
      ),
      isNull,
    );
  });

  test(
    'manifest photo downloads verify and atomically index exact bytes',
    () async {
      final database = RanchDatabase.memory();
      final directory = await Directory.systemTemp.createTemp(
        'ranch-photo-test-',
      );
      const bytes = [0xFF, 0xD8, 0xFF, 0xD9];
      final digest = sha256.convert(bytes).toString();
      await database.persistBoardImport(photoImport());
      final client = MockClient((request) async {
        if (request.url.path == '/api/photo/manifest') {
          return http.Response(
            jsonEncode({
              'record_id': recordId,
              'photos': [
                {
                  'photo_index': 0,
                  'variant': 'preview',
                  'available': true,
                  'content_type': 'image/jpeg',
                  'byte_size': bytes.length,
                  'sha256': digest,
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/api/photo') {
          return http.Response.bytes(
            bytes,
            200,
            headers: {
              'content-type': 'image/jpeg',
              'content-length': '${bytes.length}',
              'x-content-sha256': digest,
            },
          );
        }
        return http.Response('not found', 404);
      });
      final session = DeviceSession(
        id: 'photo-session',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-PHOTO',
        ),
        transport: DeviceLocalHttpClient(
          Uri.parse('http://192.168.1.40:8080'),
          credentials: DeviceCredential(
            'device-session-token',
            expiresAt: DateTime.utc(2100),
          ),
          transport: client,
        ),
      );
      try {
        final service = WoolPhotoService(database, supportDirectory: directory);
        final file = await service.download(
          session,
          recordId: recordId,
          photoIndex: 0,
          variant: 'preview',
        );
        expect(await file.readAsBytes(), bytes);
        expect(file.path.endsWith('.part'), isFalse);
        final index = await database.listPhotos(scope, recordId);
        expect(index.single.downloadState, 'cached');
        expect(index.single.byteSize, bytes.length);
        expect(index.single.sha256, digest);
      } finally {
        await session.close();
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'device cleanup 410 is shown as PHOTO_GONE without writing a file',
    () async {
      final database = RanchDatabase.memory();
      final directory = await Directory.systemTemp.createTemp(
        'ranch-photo-gone-',
      );
      final bytes = utf8.encode('photo retained only in the manifest');
      final digest = sha256.convert(bytes).toString();
      await database.persistBoardImport(photoImport());
      final client = MockClient((request) async {
        if (request.url.path == '/api/photo/manifest') {
          return http.Response(
            jsonEncode({
              'record_id': recordId,
              'photos': [
                {
                  'photo_index': 0,
                  'variant': 'preview',
                  'available': true,
                  'content_type': 'image/jpeg',
                  'byte_size': bytes.length,
                  'sha256': digest,
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/photo') {
          return http.Response(
            jsonEncode({'code': 'PHOTO_GONE', 'message': 'Removed'}),
            410,
            headers: const {'content-type': 'application/json'},
          );
        }
        return http.Response('not found', 404);
      });
      final session = DeviceSession(
        id: 'photo-gone-session',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-PHOTO',
        ),
        transport: DeviceLocalHttpClient(
          Uri.parse('http://192.168.1.40:8080'),
          credentials: DeviceCredential(
            'device-session-token',
            expiresAt: DateTime.utc(2100),
          ),
          transport: client,
        ),
      );
      try {
        await expectLater(
          WoolPhotoService(database, supportDirectory: directory).download(
            session,
            recordId: recordId,
            photoIndex: 0,
            variant: 'preview',
          ),
          throwsA(isA<WoolPhotoGone>()),
        );
        expect(await directory.list(recursive: true).toList(), isEmpty);
        expect(
          (await database.listPhotos(scope, recordId)).single.downloadState,
          'not_cached',
        );
      } finally {
        await session.close();
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test('a reclaimed photo returns an explicit PHOTO_GONE state', () async {
    const failure = RanchFailure(FailureKind.unknown, code: 'PHOTO_GONE');
    expect(mapWoolPhotoFailure(failure), isA<WoolPhotoGone>());
  });

  test('rejects a photo beyond the OpenAPI maximum size before writing it', () {
    final error = capturePhotoValidationFailure(
      List<int>.filled(1, 0),
      expectedSize: 134217729,
      expectedSha256: '0' * 64,
    );
    expect(error, isA<RanchFailure>());
    expect((error as RanchFailure).code, 'PHOTO_INTEGRITY_FAILED');
  });

  test(
    'accepts unknown manifest fields, Content-Type parameters and uppercase SHA-256',
    () async {
      final database = RanchDatabase.memory();
      final directory = await Directory.systemTemp.createTemp(
        'ranch-photo-tolerant-',
      );
      const bytes = [0xFF, 0xD8, 0xFF, 0xD9];
      final upperDigest = sha256.convert(bytes).toString().toUpperCase();
      await database.persistBoardImport(photoImport());
      final client = MockClient((request) async {
        if (request.url.path == '/api/photo/manifest') {
          return http.Response(
            jsonEncode({
              'record_id': recordId,
              'extra_manifest_field': 'ok',
              'photos': [
                {
                  'photo_index': 0,
                  'variant': 'preview',
                  'available': true,
                  'content_type': 'IMAGE/JPEG; charset=binary',
                  'byte_size': bytes.length,
                  'sha256': upperDigest,
                  'extra_photo_field': 42,
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/api/photo') {
          return http.Response.bytes(
            bytes,
            200,
            headers: {
              'content-type': 'image/jpeg; charset=binary',
              'content-length': '${bytes.length}',
              'x-content-sha256': upperDigest,
            },
          );
        }
        return http.Response('not found', 404);
      });
      final session = DeviceSession(
        id: 'photo-tolerant-session',
        scope: scope,
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-PHOTO',
        ),
        transport: DeviceLocalHttpClient(
          Uri.parse('http://192.168.1.40:8080'),
          credentials: DeviceCredential(
            'device-session-token',
            expiresAt: DateTime.utc(2100),
          ),
          transport: client,
        ),
      );
      try {
        final service = WoolPhotoService(database, supportDirectory: directory);
        final file = await service.download(
          session,
          recordId: recordId,
          photoIndex: 0,
          variant: 'preview',
        );
        expect(await file.readAsBytes(), bytes);
        final index = await database.listPhotos(scope, recordId);
        expect(index.single.downloadState, 'cached');
        expect(index.single.sha256, upperDigest.toLowerCase());
      } finally {
        await session.close();
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );
}

Object capturePhotoValidationFailure(
  List<int> bytes, {
  required int expectedSize,
  required String expectedSha256,
}) {
  try {
    verifyPhotoBytes(
      bytes,
      expectedSize: expectedSize,
      expectedSha256: expectedSha256,
      contentLength: '$expectedSize',
      contentSha256: expectedSha256,
    );
    throw StateError('Expected a photo validation failure.');
  } on RanchFailure catch (failure) {
    return failure;
  }
}
