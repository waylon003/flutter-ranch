import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../auth/ranch_auth_session.dart';
import '../errors/ranch_failure.dart';

class CloudCredential {
  const CloudCredential(this.token);
  final String token;
}

/// 云端 API 客户端。公开请求、账号请求和牧场请求共用严格的目的地校验。
class CloudHttpClient {
  CloudHttpClient(
    Uri origin, {
    CloudCredential? credentials,
    http.Client? transport,
    RanchAuthSession? Function()? session,
    Future<void> Function(RanchAuthSession, Map<String, dynamic>)? onSession,
    Future<void> Function(
      RanchAuthSession previous,
      RanchAuthSession next,
      Map<String, dynamic> json,
    )?
    onSessionRotation,
    Future<void> Function(String accountId)? onInvalidated,
    Future<void> Function(RanchAuthSession previous)? onSessionInvalidated,
    bool Function(String accountId)? isPaused,
    void Function(RanchScope scope)? onForbidden,
    bool allowDevHttp = false,
  }) : origin = _validate(origin, allowDevHttp),
       _credentials = credentials,
       _transport = transport ?? http.Client(),
       _session = session,
       _onSession = onSession,
       _onSessionRotation = onSessionRotation,
       _onInvalidated = onInvalidated,
       _onSessionInvalidated = onSessionInvalidated,
       _isPaused = isPaused,
       _onForbidden = onForbidden;
  final Uri origin;
  final CloudCredential? _credentials;
  final http.Client _transport;
  final RanchAuthSession? Function()? _session;
  final Future<void> Function(RanchAuthSession, Map<String, dynamic>)?
  _onSession;
  final Future<void> Function(String)? _onInvalidated;
  final Future<void> Function(
    RanchAuthSession,
    RanchAuthSession,
    Map<String, dynamic>,
  )?
  _onSessionRotation;
  final Future<void> Function(RanchAuthSession)? _onSessionInvalidated;
  Future<void> _invalidate(RanchAuthSession previous) async {
    if (_onSessionInvalidated != null) {
      await _onSessionInvalidated(previous);
    } else {
      await _onInvalidated?.call(previous.userId);
    }
  }

  final bool Function(String)? _isPaused;
  final void Function(RanchScope)? _onForbidden;
  Future<RanchAuthSession>? _refreshing;
  String? _refreshAccount;

  static Uri _validate(Uri uri, bool allowDevHttp) {
    final devHttp =
        kDebugMode &&
        allowDevHttp &&
        const bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP') &&
        uri.scheme == 'http';
    if ((uri.scheme != 'https' && !devHttp) ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw ArgumentError.value(uri, 'origin', 'Cloud origin must be HTTPS');
    }
    return uri;
  }

  Uri _uri(String path, {RanchScope? scope, String apiPrefix = '/api/v1'}) {
    final route = Uri.parse(path);
    if (route.hasScheme ||
        route.hasAuthority ||
        route.userInfo.isNotEmpty ||
        route.fragment.isNotEmpty ||
        !route.path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Expected a relative API path');
    }
    final normalized = Uri.decodeComponent(route.path);
    final parts = normalized.split('/');
    if (parts.contains('..') ||
        parts.contains('.') ||
        normalized.contains(r'\') ||
        (normalized.startsWith('/ranches/') &&
            (scope == null || parts.length < 3 || parts[2] != scope.ranchId))) {
      throw ArgumentError.value(
        path,
        'path',
        'Path escapes the active ranch scope',
      );
    }
    return origin.replace(
      path: '$apiPrefix${route.path}',
      query: route.hasQuery ? route.query : null,
    );
  }

  Future<http.Response> request(
    String method,
    String path, {
    required RanchScope scope,
    Object? body,
    Map<String, String> headers = const {},
  }) =>
      _authenticated(method, path, scope: scope, body: body, headers: headers);

  /// 牧场 V2 模块仍复用同一会话与牧场路径边界检查。
  Future<http.Response> requestV2(
    String method,
    String path, {
    required RanchScope scope,
    Object? body,
    Map<String, String> headers = const {},
  }) => _authenticated(
    method,
    path,
    scope: scope,
    body: body,
    headers: headers,
    apiPrefix: '/api/v2',
  );

  Future<http.Response> accountRequest(
    String method,
    String path, {
    Object? body,
    Map<String, String> headers = const {},
  }) => _authenticated(method, path, body: body, headers: headers);

  Future<http.Response> publicRequest(
    String method,
    String path, {
    Object? body,
    Map<String, String> headers = const {},
  }) async => _checked(await _send(method, _uri(path), body, headers, null));

  Future<http.Response> _authenticated(
    String method,
    String path, {
    RanchScope? scope,
    Object? body,
    Map<String, String> headers = const {},
    String apiPrefix = '/api/v1',
  }) async {
    final uri = _uri(path, scope: scope, apiPrefix: apiPrefix);
    var session = _session?.call();
    if (session != null && scope != null && session.userId != scope.userId) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'ACCOUNT_SCOPE_MISMATCH',
      );
    }
    if (session != null && (_isPaused?.call(session.userId) ?? false)) {
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'SESSION_EXPIRED',
      );
    }
    if (session != null &&
        !session.expiresAt.isAfter(
          DateTime.now().add(const Duration(seconds: 15)),
        )) {
      session = await refreshSession();
    }
    final token = session?.accessToken ?? _credentials?.token;
    if (token == null || token.isEmpty) {
      throw const RanchFailure(FailureKind.unauthorized);
    }
    var response = await _send(method, uri, body, headers, token);
    if (response.statusCode == 401 && session != null) {
      // 其他并发请求可能已经完成轮换，不重复消耗一次性刷新凭据。
      final current = _session?.call();
      final updated = current != null && current.accessToken != token
          ? current
          : await refreshSession();
      if (updated.userId != session.userId) {
        throw const RanchFailure(FailureKind.unauthorized);
      }
      response = await _send(method, uri, body, headers, updated.accessToken);
      if (response.statusCode == 401 &&
          _session?.call()?.accessToken == updated.accessToken) {
        await _invalidate(updated);
      }
    }
    if (response.statusCode == 403 && scope != null) _onForbidden?.call(scope);
    return _checked(response);
  }

  Future<RanchAuthSession> refreshSession() async {
    final current = _session?.call();
    final running = _refreshing;
    if (running != null && _refreshAccount == current?.userId) return running;
    if (current == null || current.refreshToken == null) {
      if (current != null) await _invalidate(current);
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'SESSION_EXPIRED',
      );
    }
    final future = _rotate(current);
    _refreshing = future;
    _refreshAccount = current.userId;
    try {
      return await future;
    } finally {
      if (identical(_refreshing, future)) _refreshing = null;
    }
  }

  Future<RanchAuthSession> _rotate(RanchAuthSession previous) async {
    try {
      final response = await publicRequest(
        'POST',
        '/auth/sessions/refresh',
        body: {'refresh_token': previous.refreshToken},
      );
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final next = RanchAuthSession.fromJson(data);
      if (next.userId != previous.userId ||
          next.refreshToken == previous.refreshToken) {
        throw const RanchFailure(
          FailureKind.unauthorized,
          code: 'INVALID_SESSION_ROTATION',
        );
      }
      // 账号切换发生于响应之前时，旧会话不得污染新账号。
      final latest = _session?.call();
      if (latest?.userId != previous.userId) {
        throw const RanchFailure(
          FailureKind.unauthorized,
          code: 'ACCOUNT_CHANGED',
        );
      }
      if (latest!.accessToken != previous.accessToken ||
          latest.refreshToken != previous.refreshToken) {
        return latest;
      }
      if (_onSessionRotation != null) {
        await _onSessionRotation(previous, next, data);
        final applied = _session?.call();
        if (applied?.userId != previous.userId) {
          throw const RanchFailure(
            FailureKind.unauthorized,
            code: 'ACCOUNT_CHANGED',
          );
        }
        return applied!;
      }
      await _onSession?.call(next, data);
      return next;
    } on RanchFailure catch (failure) {
      final current = _session?.call();
      if (current?.userId == previous.userId &&
          (current!.accessToken != previous.accessToken ||
              current.refreshToken != previous.refreshToken)) {
        return current;
      }
      if (failure.code != 'ACCOUNT_CHANGED' &&
          (failure.kind == FailureKind.unauthorized ||
              failure.kind == FailureKind.forbidden)) {
        await _invalidate(previous);
      }
      rethrow;
    }
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    Object? body,
    Map<String, String> headers,
    String? token,
  ) async {
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers.addAll(headers);
    request.headers.remove('x-device-session');
    request.headers.remove('cookie');
    request.headers.remove('authorization');
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    request.headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);
    try {
      final response = await http.Response.fromStream(
        await _transport.send(request).timeout(const Duration(seconds: 20)),
      );
      if (response.isRedirect) throw const RanchFailure(FailureKind.redirect);
      return response;
    } on RanchFailure {
      rethrow;
    } catch (_) {
      throw const RanchFailure(FailureKind.network);
    }
  }

  http.Response _checked(http.Response response) {
    if (response.statusCode >= 400) {
      throw const RanchErrorMapper().fromResponse(
        response.statusCode,
        response.body,
        retryAfter: response.headers['retry-after'],
      );
    }
    return response;
  }

  void close() => _transport.close();
  Future<void> revokeSession(RanchAuthSession session) async {
    _checked(
      await _send(
        'DELETE',
        _uri('/auth/sessions/current'),
        null,
        const {},
        session.accessToken,
      ),
    );
  }
}

final cloudHttpClientProvider = Provider<CloudHttpClient>(
  (ref) => throw StateError(
    'Override cloudHttpClientProvider in the host ProviderScope',
  ),
);
