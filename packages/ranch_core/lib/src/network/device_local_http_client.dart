import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../errors/ranch_failure.dart';

class DeviceCredential {
  const DeviceCredential(this.token, {required this.expiresAt});
  final String token;
  final DateTime expiresAt;
}

class DeviceLocalHttpClient {
  DeviceLocalHttpClient(
    Uri origin, {
    DeviceCredential? credentials,
    http.Client? transport,
  }) : origin = _validate(origin),
       _credentials = credentials,
       _transport = transport ?? http.Client();
  final Uri origin;
  final DeviceCredential? _credentials;
  final http.Client _transport;
  static Uri _validate(Uri uri) {
    final host = uri.host;
    final parts = host.split('.').map(int.tryParse).toList();
    final ip =
        parts.length == 4 &&
        parts.every((part) => part != null && part >= 0 && part <= 255);
    final privateIp =
        ip &&
        (parts[0] == 10 ||
            parts[0] == 192 && parts[1] == 168 ||
            parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31);
    if (uri.scheme != 'http' ||
        !privateIp ||
        uri.port != 8080 ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError.value(
        uri,
        'origin',
        'Device origin must be a private IPv4 address on port 8080',
      );
    }
    return uri;
  }

  Future<http.Response> request(
    String method,
    String path, {
    Object? body,
    Map<String, String> headers = const {},
  }) async {
    final route = Uri.parse(path);
    if (route.hasScheme ||
        route.hasAuthority ||
        route.userInfo.isNotEmpty ||
        route.fragment.isNotEmpty ||
        !route.path.startsWith('/') ||
        Uri.decodeComponent(route.path).split('/').contains('..')) {
      throw ArgumentError.value(
        path,
        'path',
        'Expected a path on the board origin',
      );
    }
    final credential = _credentials;
    if (credential == null ||
        credential.token.isEmpty ||
        !credential.expiresAt.isAfter(DateTime.now())) {
      throw const RanchFailure(FailureKind.unauthorized);
    }
    final request = http.Request(
      method,
      origin.replace(
        path: route.path,
        query: route.hasQuery ? route.query : null,
      ),
    )..followRedirects = false;
    request.headers.addAll(headers);
    request.headers.remove('authorization');
    request.headers.remove('cookie');
    request.headers['x-device-session'] = credential.token;
    request.headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    try {
      final response = await http.Response.fromStream(
        await _transport.send(request),
      );
      if (response.isRedirect) throw const RanchFailure(FailureKind.redirect);
      if (response.statusCode >= 400) {
        throw const RanchErrorMapper().fromResponse(
          response.statusCode,
          response.body,
          retryAfter: response.headers['retry-after'],
        );
      }
      return response;
    } on RanchFailure {
      rethrow;
    } catch (_) {
      throw const RanchFailure(FailureKind.network);
    }
  }

  void close() => _transport.close();
}

final deviceLocalHttpClientProvider = Provider<DeviceLocalHttpClient>(
  (ref) => throw StateError(
    'Override deviceLocalHttpClientProvider in the host ProviderScope',
  ),
);
