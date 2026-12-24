import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';

class WoolPhotoGone implements Exception {
  const WoolPhotoGone();
}

class WoolPhotoUnavailable implements Exception {
  const WoolPhotoUnavailable();
}

class WoolPhotoManifest {
  const WoolPhotoManifest(this.photos);
  final List<Map<String, dynamic>> photos;
}

class WoolPhotoService {
  const WoolPhotoService(this.database, {this.supportDirectory});

  final RanchDatabase database;
  final Directory? supportDirectory;

  Future<WoolPhotoManifest> manifest(
    DeviceSession session,
    String recordId,
  ) async {
    if (!_isUuid(recordId)) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_RECORD_ID',
      );
    }
    final response = await session.transport.request(
      'GET',
      '/api/photo/manifest?record_id=${Uri.encodeQueryComponent(recordId)}',
    );
    final body = _object(response.body, 'INVALID_PHOTO_MANIFEST');
    if (body['record_id'] != recordId || body['photos'] is! List) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_PHOTO_MANIFEST',
      );
    }
    final photos = <Map<String, dynamic>>[];
    final photoKeys = <String>{};
    for (final raw in body['photos'] as List) {
      if (raw is! Map<String, dynamic>) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_PHOTO_MANIFEST',
        );
      }
      final available = raw['available'];
      final variant = raw['variant'];
      final photoIndex = raw['photo_index'];
      final byteSize = raw['byte_size'];
      final sha256 = raw['sha256'];
      final contentType = _normalizeContentType(raw['content_type']);
      if (photoIndex is! int ||
          photoIndex < 0 ||
          available is! bool ||
          variant != 'preview' && variant != 'original' ||
          !photoKeys.add('$photoIndex:$variant') ||
          available &&
              ((contentType != 'image/jpeg' && contentType != 'image/png') ||
                  byteSize is! int ||
                  byteSize < 1 ||
                  sha256 is! String ||
                  !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(sha256))) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_PHOTO_MANIFEST',
        );
      }
      photos.add({
        ...raw,
        ...?(contentType == null ? null : {'content_type': contentType}),
        ...?(sha256 == null ? null : {'sha256': sha256.toLowerCase()}),
      });
    }
    await database.saveBoardPhotoManifest(session.scope, recordId, photos);
    return WoolPhotoManifest(photos);
  }

  Future<File> download(
    DeviceSession session, {
    required String recordId,
    required int photoIndex,
    required String variant,
    int? expectedWriteEpoch,
  }) async {
    final writeEpoch =
        expectedWriteEpoch ?? database.accountWriteEpoch(session.scope.userId);
    database.checkAccountWriteEpoch(session.scope.userId, writeEpoch);
    if (session.isCancelled) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'ACCOUNT_OPERATION_CANCELLED',
      );
    }
    if (!_isUuid(recordId) ||
        photoIndex < 0 ||
        variant != 'preview' && variant != 'original') {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_PHOTO_REQUEST',
      );
    }
    final cached = await database.listPhotos(session.scope, recordId);
    for (final entry in cached) {
      if (entry.photoIndex == photoIndex &&
          entry.variant == variant &&
          entry.downloadState == 'cached' &&
          entry.localPath != null &&
          await File(entry.localPath!).exists()) {
        return File(entry.localPath!);
      }
    }
    final page = await manifest(session, recordId);
    Map<String, dynamic>? photo;
    for (final item in page.photos) {
      if (item['photo_index'] == photoIndex && item['variant'] == variant) {
        photo = item;
        break;
      }
    }
    if (photo == null || photo['available'] != true) {
      throw const WoolPhotoUnavailable();
    }
    final query = Uri(
      queryParameters: {
        'record_id': recordId,
        'photo_index': '$photoIndex',
        'variant': variant,
      },
    ).query;
    late final http.Response response;
    try {
      response = await session.transport.request('GET', '/api/photo?$query');
    } on RanchFailure catch (failure) {
      final photoFailure = mapWoolPhotoFailure(failure);
      if (photoFailure != null) throw photoFailure;
      rethrow;
    }
    final expectedSize = photo['byte_size'] as int;
    if (expectedSize > 134217728) {
      throw const RanchFailure(FailureKind.validation, code: 'PHOTO_TOO_LARGE');
    }
    final expectedHash = photo['sha256'] as String;
    final verified = verifyPhotoBytes(
      response.bodyBytes,
      expectedSize: expectedSize,
      expectedSha256: expectedHash,
      contentLength: response.headers['content-length'] ?? '',
      contentSha256: response.headers['x-content-sha256'] ?? '',
    );
    if (_normalizeContentType(response.headers['content-type']) !=
        _normalizeContentType(photo['content_type'])) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'PHOTO_INTEGRITY_FAILED',
      );
    }
    final directory =
        supportDirectory ?? await getApplicationSupportDirectory();
    final relativeName =
        'wool/${base64Url.encode(utf8.encode(session.scope.userId))}/${base64Url.encode(utf8.encode(session.scope.ranchId))}/$recordId/$photoIndex-$variant-${verified.sha256.substring(0, 12)}.${_extension(response.headers['content-type'])}';
    final target = File(
      '${directory.path}${Platform.pathSeparator}${relativeName.replaceAll('/', Platform.pathSeparator)}',
    );
    await target.parent.create(recursive: true);
    final temporary = File('${target.path}.part');
    try {
      await temporary.writeAsBytes(response.bodyBytes, flush: true);
      if (await temporary.length() != expectedSize) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'PHOTO_INTEGRITY_FAILED',
        );
      }
      await temporary.rename(target.path);
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
    try {
      await database.markPhotoCached(
        scope: session.scope,
        recordId: recordId,
        photoIndex: photoIndex,
        variant: variant,
        path: target.path,
        byteSize: expectedSize,
        sha256: verified.sha256,
        expectedWriteEpoch: writeEpoch,
      );
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
    return target;
  }
}

Map<String, dynamic> _object(String body, String code) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
  } on FormatException {
    // Fall through to the shared safe protocol error.
  }
  throw RanchFailure(FailureKind.validation, code: code);
}

String? _normalizeContentType(Object? contentType) {
  if (contentType is! String) return null;
  final mediaType = contentType.split(';').first.trim().toLowerCase();
  return mediaType.isEmpty ? null : mediaType;
}

String _extension(String? contentType) =>
    _normalizeContentType(contentType) == 'image/png' ? 'png' : 'jpg';

({int size, String sha256}) verifyPhotoBytes(
  List<int> bytes, {
  required int expectedSize,
  required String expectedSha256,
  required String contentLength,
  required String contentSha256,
}) {
  final actualSha256 = sha256.convert(bytes).toString();
  final normalizedExpected = expectedSha256.trim().toLowerCase();
  final normalizedHeader = contentSha256.trim().toLowerCase();
  if (expectedSize < 1 ||
      expectedSize > 134217728 ||
      bytes.length != expectedSize ||
      contentLength.trim() != '$expectedSize' ||
      normalizedHeader != normalizedExpected ||
      actualSha256 != normalizedExpected) {
    throw const RanchFailure(
      FailureKind.validation,
      code: 'PHOTO_INTEGRITY_FAILED',
    );
  }
  return (size: expectedSize, sha256: actualSha256);
}

bool _isUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$',
).hasMatch(value);

Exception? mapWoolPhotoFailure(RanchFailure failure) {
  return switch (failure.code) {
    'PHOTO_GONE' => const WoolPhotoGone(),
    'PHOTO_NOT_AVAILABLE' => const WoolPhotoUnavailable(),
    _ => null,
  };
}
