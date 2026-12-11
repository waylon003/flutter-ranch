import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../auth/ranch_auth_session.dart';
import '../errors/ranch_failure.dart';

class CloudCredential {
  const CloudCredential(this.token);
  final String token;
}

class CloudHttpClient {
  CloudHttpClient(
    Uri origin, {
    CloudCredential? credentials,
    http.Client? transport,
  }) : origin = _validate(origin),
       _credentials = credentials,
       _transport = transport ?? http.Client();
  final Uri origin;
  final CloudCredential? _credentials;
  final http.Client _transport;
  static Uri _validate(Uri uri) {
    if (uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError.value(
        uri,
        'origin',
        'Cloud API origin must be HTTPS without user info, query, or fragment',
      );
    }
    return uri;
  }

  Uri _uri(String path, RanchScope scope) {
    final route = Uri.parse(path);
    if (route.hasScheme ||
        route.hasAuthority ||
        route.userInfo.isNotEmpty ||
        route.fragment.isNotEmpty ||
        !route.path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Expected a relative API path');
    }
    final normalized = Uri.decodeComponent(route.path);
    if (normalized.split('/').contains('..') ||
        (normalized.startsWith('/ranches/') &&
            !normalized.startsWith(
              '/ranches/${Uri.encodeComponent(scope.ranchId)}/',
            ))) {
      throw ArgumentError.value(
        path,
        'path',
        'Path escapes the active ranch scope',
      );
    }
    return origin.replace(
      path: '/api/v1${route.path}',
      query: route.hasQuery ? route.query : null,
    );
  }

  Future<http.Response> request(
    String method,
    String path, {
    required RanchScope scope,
    Object? body,
    Map<String, String> headers = const {},
  }) async {
    if (_credentials == null || _credentials.token.isEmpty) {
      throw const RanchFailure(FailureKind.unauthorized);
    }
    final request = http.Request(method, _uri(path, scope))
      ..followRedirects = false;
    request.headers.addAll(headers);
    request.headers.remove('x-device-session');
    request.headers.remove('cookie');
    request.headers['authorization'] = 'Bearer ${_credentials.token}';
    request.headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    return _send(request);
  }

  Future<http.Response> _send(http.Request request) async {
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

final cloudHttpClientProvider = Provider<CloudHttpClient>(
  (ref) => throw StateError(
    'Override cloudHttpClientProvider in the host ProviderScope',
  ),
);
