import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../errors/ranch_failure.dart';

/// 与 CloudHttpClient 完全独立，签名头和对象 URL 均不经过认证拦截器。
class SignedMediaTransport {
  SignedMediaTransport({
    http.Client? transport,
    this.allowInsecureLocal = false,
    this.maxDownloadBytes = 134217728,
  }) : _transport = transport ?? http.Client();
  final http.Client _transport;
  final bool allowInsecureLocal;
  final int maxDownloadBytes;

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
        expectedSize > maxDownloadBytes ||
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
