import 'dart:convert';

enum FailureKind {
  network,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  validation,
  rateLimited,
  server,
  redirect,
  unknown,
}

class RanchFailure implements Exception {
  const RanchFailure(
    this.kind, {
    this.code,
    this.requestId,
    this.message,
    this.retryAfter,
  });
  final FailureKind kind;
  final String? code;
  final String? requestId;
  final String? message;
  final Duration? retryAfter;
  @override
  String toString() => 'RanchFailure($kind${code == null ? '' : ', $code'})';
}

class RanchErrorMapper {
  const RanchErrorMapper();
  RanchFailure fromResponse(int status, String body, {String? retryAfter}) {
    Object? decoded;
    try {
      decoded = body.isEmpty ? null : jsonDecode(body);
    } on FormatException {
      decoded = null;
    }
    final data = decoded is Map<String, dynamic> ? decoded : null;
    final seconds = int.tryParse(retryAfter ?? '');
    return map(
      status,
      data,
      retryAfter: seconds == null ? null : Duration(seconds: seconds),
    );
  }

  RanchFailure map(
    int status,
    Map<String, dynamic>? body, {
    Duration? retryAfter,
  }) {
    final code = body?['code'] as String?;
    final kind = switch (status) {
      401 => FailureKind.unauthorized,
      403 => FailureKind.forbidden,
      404 => FailureKind.notFound,
      409 => FailureKind.conflict,
      400 || 422 => FailureKind.validation,
      429 => FailureKind.rateLimited,
      >= 500 => FailureKind.server,
      _ => FailureKind.unknown,
    };
    return RanchFailure(
      kind,
      code: code,
      message: body?['message'] as String?,
      requestId: body?['request_id'] as String?,
      retryAfter: retryAfter,
    );
  }
}
