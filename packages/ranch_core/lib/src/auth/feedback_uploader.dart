import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../errors/ranch_failure.dart';
import '../network/cloud_http_client.dart';

/// 反馈附件使用独立传输连接，不向对象存储附加账号或设备凭据。
class FeedbackAttachmentUploader {
  FeedbackAttachmentUploader(this.cloud, {http.Client? transport})
    : _transport = transport ?? http.Client();
  final CloudHttpClient cloud;
  final http.Client _transport;
  Future<Map<String, String>> upload(
    Uint8List bytes, {
    required String contentType,
    required String sha256,
  }) async {
    if (bytes.isEmpty ||
        bytes.length > 10485760 ||
        !['image/jpeg', 'image/png'].contains(contentType)) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_ATTACHMENT',
      );
    }
    final signed =
        jsonDecode(
              (await cloud.accountRequest(
                'POST',
                '/me/feedback-uploads',
                body: {
                  'content_type': contentType,
                  'byte_size': bytes.length,
                  'sha256': sha256,
                },
              )).body,
            )
            as Map<String, dynamic>;
    final url = Uri.parse(signed['upload_url'] as String);
    final expiry = DateTime.parse(signed['expires_at'] as String);
    final headers = Map<String, String>.from(signed['headers'] as Map);
    if (url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        !url.hasAuthority ||
        !expiry.isAfter(DateTime.now()) ||
        signed['method'] != 'PUT' ||
        headers.keys.any(
          (key) => [
            'authorization',
            'cookie',
            'x-device-session',
          ].contains(key.toLowerCase()),
        )) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_UPLOAD_SIGNATURE',
      );
    }
    final request = http.Request('PUT', url)..followRedirects = false;
    request.headers.addAll(headers);
    request.bodyBytes = bytes;
    try {
      final response = await _transport.send(request);
      await response.stream.drain<void>();
      if (response.statusCode >= 300 && response.statusCode < 400) {
        throw const RanchFailure(FailureKind.redirect);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const RanchFailure(FailureKind.network);
      }
    } on RanchFailure {
      rethrow;
    } catch (_) {
      throw const RanchFailure(FailureKind.network);
    }
    return {
      'upload_id': signed['upload_id'] as String,
      'completion_token': signed['completion_token'] as String,
    };
  }

  void close() => _transport.close();
}
