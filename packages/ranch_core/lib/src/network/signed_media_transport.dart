import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../errors/ranch_failure.dart';

// 等传输层开始读取请求体再打开文件，连接提前失败时无需等待无人消费的 sink。
class _FilePutRequest extends http.BaseRequest {
  _FilePutRequest(Uri url, this.file) : super('PUT', url);
  final File file;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(file.openRead());
  }
}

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

  Future<T> _transfer<T>(String code, Future<T> Function() send) async {
    try {
      return await send();
    } on http.ClientException {
      // 底层异常可能带有完整签名网址，不能交给页面或诊断日志。
      throw RanchFailure(FailureKind.network, code: code);
    } on SocketException {
      throw RanchFailure(FailureKind.network, code: code);
    } on HttpException {
      throw RanchFailure(FailureKind.network, code: code);
    }
  }

  Future<http.StreamedResponse> _send(http.BaseRequest request) async {
    request.followRedirects = false;
    final response = await _transport.send(request);
    if (response.statusCode == 403) {
      await response.stream.drain<void>();
      // 这里只处理对象存储响应。牧场接口的 403 由 CloudHttpClient 处理。
      throw const RanchFailure(
        FailureKind.network,
        code: 'OBJECT_SIGNATURE_REJECTED',
      );
    }
    return response;
  }

  Future<void> put(Map<String, dynamic> signed, File file) =>
      _transfer('OBJECT_UPLOAD_FAILED', () => _put(signed, file));

  Future<void> _put(Map<String, dynamic> signed, File file) async {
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
    final request = _FilePutRequest(_url(signed['upload_url'] as String), file);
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
    final response = await _send(request);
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

  /// 业务照片的签名响应不含原始摘要，缩略图也会重新编码。
  /// 独立于下方要求摘要校验的测毛下载，仍使用相同的地址和重定向限制。
  Future<Uint8List> downloadPhoto(String url) =>
      _transfer('OBJECT_DOWNLOAD_FAILED', () async {
        const timeout = Duration(seconds: 20);
        final response = await _send(
          http.Request('GET', _url(url)),
        ).timeout(timeout);
        if (response.statusCode != 200) {
          await response.stream.listen(null).cancel();
          throw const RanchFailure(
            FailureKind.network,
            code: 'OBJECT_DOWNLOAD_FAILED',
          );
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream.timeout(timeout)) {
          if (bytes.length + chunk.length > maxDownloadBytes) {
            throw const RanchFailure(
              FailureKind.validation,
              code: 'PHOTO_TOO_LARGE',
            );
          }
          bytes.add(chunk);
        }
        if (bytes.isEmpty ||
            (response.contentLength != null &&
                bytes.length != response.contentLength)) {
          throw const RanchFailure(
            FailureKind.network,
            code: 'OBJECT_DOWNLOAD_FAILED',
          );
        }
        return bytes.takeBytes();
      });

  Future<File> download(
    Map<String, dynamic> signed,
    File target, {
    void Function()? beforeCommit,
  }) => _transfer(
    'OBJECT_DOWNLOAD_FAILED',
    () => _download(signed, target, beforeCommit),
  );

  Future<File> _download(
    Map<String, dynamic> signed,
    File target,
    void Function()? beforeCommit,
  ) async {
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
    final response = await _send(
      http.Request('GET', _url(signed['download_url'] as String)),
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
      beforeCommit?.call();
      return await temp.rename(target.path);
    } catch (_) {
      await sink.close();
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  void close() => _transport.close();
}
