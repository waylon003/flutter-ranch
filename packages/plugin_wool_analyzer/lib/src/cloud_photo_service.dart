import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

/// 与 CloudHttpClient 完全独立，签名头和对象 URL 均不经过认证拦截器。
class SignedPhotoTransport {
  SignedPhotoTransport({
    http.Client? transport,
    this.allowInsecureLocal = false,
  }) : _transport = transport ?? http.Client();
  final http.Client _transport;
  final bool allowInsecureLocal;

  Uri _url(String value) {
    final uri = Uri.parse(value);
    final local =
        uri.host == '127.0.0.1' ||
        uri.host == 'localhost' ||
        uri.host == '10.0.2.2';
    if (uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !uri.hasAuthority ||
        (uri.scheme != 'https' &&
            !(kDebugMode &&
                allowInsecureLocal &&
                local &&
                uri.scheme == 'http'))) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'UNSAFE_OBJECT_URL',
      );
    }
    return uri;
  }

  Future<void> put(Map<String, dynamic> signed, File file) async {
    if (signed['method'] != 'PUT') {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_UPLOAD_METHOD',
      );
    }
    final headers = (signed['headers'] as Map).cast<String, String>();
    if (headers.keys.any(
      (k) => const {
        'authorization',
        'cookie',
        'x-device-session',
      }.contains(k.toLowerCase()),
    )) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'UNSAFE_OBJECT_HEADERS',
      );
    }
    final request = http.StreamedRequest(
      'PUT',
      _url(signed['upload_url'] as String),
    )..followRedirects = false;
    request.headers.addAll(headers);
    final fileSize = await file.length();
    final signedLength = headers.entries
        .where((entry) => entry.key.toLowerCase() == 'content-length')
        .firstOrNull
        ?.value;
    if (signedLength != null && signedLength != '$fileSize') {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'SIGNED_LENGTH_MISMATCH',
      );
    }
    request.contentLength = fileSize;
    final responseFuture = _transport.send(request);
    await request.sink.addStream(file.openRead());
    await request.sink.close();
    final response = await responseFuture;
    await response.stream.drain<void>();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RanchFailure(
        response.statusCode >= 300 && response.statusCode < 400
            ? FailureKind.redirect
            : FailureKind.network,
        code: 'OBJECT_UPLOAD_FAILED',
      );
    }
  }

  Future<File> download(Map<String, dynamic> signed, File target) async {
    final expectedSize = signed['byte_size'] as int;
    final expectedHash = signed['sha256'] as String;
    if (expectedSize < 1 ||
        expectedSize > 134217728 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'PHOTO_INTEGRITY_FAILED',
      );
    }
    final response = await _transport.send(
      http.Request('GET', _url(signed['download_url'] as String))
        ..followRedirects = false,
    );
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw const RanchFailure(
        FailureKind.network,
        code: 'OBJECT_DOWNLOAD_FAILED',
      );
    }
    await target.parent.create(recursive: true);
    final temp = File('${target.path}.part');
    final sink = temp.openWrite();
    var count = 0;
    try {
      await for (final chunk in response.stream) {
        count += chunk.length;
        if (count > expectedSize) {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'PHOTO_INTEGRITY_FAILED',
          );
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      final digest = await sha256.bind(temp.openRead()).first;
      if (count != expectedSize || digest.toString() != expectedHash) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'PHOTO_INTEGRITY_FAILED',
        );
      }
      return await temp.rename(target.path);
    } catch (_) {
      await sink.close();
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  void close() => _transport.close();
}

class CloudWoolPhotoService {
  CloudWoolPhotoService({
    required this.database,
    required this.client,
    SignedPhotoTransport? objects,
    this.supportDirectory,
    Future<bool> Function()? isCellular,
  }) : objects =
           objects ??
           SignedPhotoTransport(
             allowInsecureLocal:
                 kDebugMode &&
                 const bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP'),
           ),
       isCellular = isCellular ?? _cellular;
  final RanchDatabase database;
  final CloudHttpClient client;
  final SignedPhotoTransport objects;
  final Directory? supportDirectory;
  final Future<bool> Function() isCellular;
  static Future<bool> _cellular() async {
    try {
      return await const MethodChannel(
            'moxton.ranch/network_settings',
          ).invokeMethod<String>('connectionType') !=
          'unmetered';
    } catch (_) {
      return true;
    } // 无法确认时仍要求流量确认。
  }

  String _root(RanchScope s, String id) =>
      '/ranches/${Uri.encodeComponent(s.ranchId)}/wool-records/${Uri.encodeComponent(id)}';

  Future<bool> uploadCached(
    RanchScope scope, {
    required Future<bool> Function(int bytes) confirmCellular,
  }) async {
    final pending = <(String, PhotoIndexData)>[];
    for (final record in await database.listRecords(scope)) {
      final tasks = await database.cloudTasks(scope);
      if (!tasks.any(
        (t) => t.recordId == record.recordId && t.status == 'synced',
      )) {
        continue;
      }
      for (final photo in await database.listPhotos(scope, record.recordId)) {
        if (photo.downloadState == 'cached' &&
            photo.uploadState != 'uploaded' &&
            photo.localPath != null) {
          pending.add((record.recordId, photo));
        }
      }
    }
    var total = 0;
    for (final (_, photo) in pending) {
      total += await File(photo.localPath!).length();
    }
    if (total == 0) return true;
    if (await isCellular() && !await confirmCellular(total)) return false;
    for (final (id, photo) in pending) {
      final file = File(photo.localPath!);
      final size = await file.length();
      final digest = (await sha256.bind(file.openRead()).first).toString();
      if (size != photo.byteSize || digest != photo.sha256) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'PHOTO_INTEGRITY_FAILED',
        );
      }
      final signedResponse = await client.request(
        'POST',
        '${_root(scope, id)}/photo-uploads',
        scope: scope,
        body: {
          'photo_index': photo.photoIndex,
          'variant': photo.variant,
          'content_type': file.path.toLowerCase().endsWith('.png')
              ? 'image/png'
              : 'image/jpeg',
          'byte_size': size,
          'sha256': digest,
        },
      );
      final signed = jsonDecode(signedResponse.body) as Map<String, dynamic>;
      await objects.put(signed, file);
      final complete = await client.request(
        'POST',
        '${_root(scope, id)}/photo-uploads/${signed['upload_id']}/complete',
        scope: scope,
        body: {'completion_token': signed['completion_token']},
      );
      final confirmed = jsonDecode(complete.body) as Map<String, dynamic>;
      if (confirmed['sha256'] != digest || confirmed['byte_size'] != size) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'PHOTO_INTEGRITY_FAILED',
        );
      }
      await database.markCloudPhoto(scope, id, photo.photoIndex, photo.variant);
    }
    return true;
  }

  Future<File> download(
    RanchScope scope, {
    required String recordId,
    required int photoIndex,
    required String variant,
    int? expectedWriteEpoch,
  }) async {
    final writeEpoch =
        expectedWriteEpoch ?? database.accountWriteEpoch(scope.userId);
    database.checkAccountWriteEpoch(scope.userId, writeEpoch);
    final query = Uri(queryParameters: {'variant': variant}).query;
    final response = await client.request(
      'GET',
      '${_root(scope, recordId)}/photos/$photoIndex/download?$query',
      scope: scope,
    );
    final signed = jsonDecode(response.body) as Map<String, dynamic>;
    final directory =
        supportDirectory ?? await getApplicationSupportDirectory();
    String segment(String value) =>
        base64Url.encode(utf8.encode(value)).replaceAll('=', '');
    final path =
        '${directory.path}/wool/${segment(scope.userId)}/${segment(scope.ranchId)}/${segment(recordId)}/$photoIndex-$variant-${signed['sha256']}.jpg';
    final file = await objects.download(signed, File(path));
    await database.markPhotoCached(
      scope: scope,
      recordId: recordId,
      photoIndex: photoIndex,
      variant: variant,
      path: file.path,
      byteSize: signed['byte_size'] as int,
      sha256: signed['sha256'] as String,
      expectedWriteEpoch: writeEpoch,
    );
    return file;
  }
}
