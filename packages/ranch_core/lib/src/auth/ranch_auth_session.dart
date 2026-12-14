import 'dart:convert';
import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class RanchScope {
  const RanchScope({required this.userId, required this.ranchId});
  final String userId;
  final String ranchId;
  @override
  bool operator ==(Object other) =>
      other is RanchScope && other.userId == userId && other.ranchId == ranchId;
  @override
  int get hashCode => Object.hash(userId, ranchId);
}

class RanchAuthSession {
  const RanchAuthSession({
    required this.userId,
    required this.accessToken,
    required this.expiresAt,
    this.refreshToken,
    this.recentLoginToken,
    this.recentLoginExpiresAt,
  });
  final String userId;
  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAt;
  final String? recentLoginToken;
  final DateTime? recentLoginExpiresAt;
  bool get hasRecentLogin =>
      recentLoginToken != null &&
      (recentLoginExpiresAt?.isAfter(DateTime.now()) ?? false);

  factory RanchAuthSession.fromJson(Map<String, dynamic> json) =>
      RanchAuthSession(
        userId: (json['user'] as Map<String, dynamic>)['id'] as String,
        accessToken: json['access_token'] as String,
        refreshToken: json['refresh_token'] as String?,
        expiresAt: DateTime.now().add(
          Duration(seconds: json['expires_in'] as int),
        ),
        recentLoginToken: json['recent_login_token'] as String?,
        recentLoginExpiresAt: DateTime.tryParse(
          json['recent_login_expires_at'] as String? ?? '',
        ),
      );
}

class RanchSecureTokenStore {
  RanchSecureTokenStore({RanchKeyValueStorage? storage})
    : _storage = storage ?? FlutterSecureKeyValueStorage();
  final RanchKeyValueStorage _storage;
  String _key(String accountId, String token) => 'ranch.$accountId.$token';
  Future<void> write(
    String accountId,
    RanchAuthSession session, {
    bool activate = true,
  }) async {
    if (accountId != session.userId) {
      throw ArgumentError('Session account mismatch');
    }
    await _storage.write(
      key: _key(accountId, 'session'),
      value: jsonEncode({
        'access': session.accessToken,
        'refresh': session.refreshToken,
        'expires': session.expiresAt.toUtc().toIso8601String(),
        'recent': session.recentLoginToken,
        'recent_expires': session.recentLoginExpiresAt
            ?.toUtc()
            .toIso8601String(),
      }),
    );
    if (activate) await activateAccount(accountId);
  }

  Future<void> activateAccount(String accountId) =>
      _storage.write(key: 'ranch.active-account', value: accountId);

  Future<RanchAuthSession?> read(String accountId) async {
    final encoded = await _storage.read(key: _key(accountId, 'session'));
    if (encoded != null) {
      try {
        final json = jsonDecode(encoded) as Map<String, dynamic>;
        return RanchAuthSession(
          userId: accountId,
          accessToken: json['access'] as String,
          refreshToken: json['refresh'] as String?,
          expiresAt: DateTime.parse(json['expires'] as String),
          recentLoginToken: json['recent'] as String?,
          recentLoginExpiresAt: DateTime.tryParse(
            json['recent_expires'] as String? ?? '',
          ),
        );
      } on FormatException {
        return null;
      } on TypeError {
        return null;
      }
    }
    final access = await _storage.read(key: _key(accountId, 'access'));
    final expires = await _storage.read(key: _key(accountId, 'expires'));
    if (access == null || expires == null) return null;
    final expiresAt = DateTime.tryParse(expires);
    if (expiresAt == null) return null;
    return RanchAuthSession(
      userId: accountId,
      accessToken: access,
      refreshToken: await _storage.read(key: _key(accountId, 'refresh')),
      expiresAt: expiresAt,
    );
  }

  Future<void> delete(String accountId) async {
    await _storage.delete(key: _key(accountId, 'session'));
    await _storage.delete(key: _key(accountId, 'access'));
    await _storage.delete(key: _key(accountId, 'refresh'));
    await _storage.delete(key: _key(accountId, 'expires'));
  }

  Future<String?> readActiveAccount() =>
      _storage.read(key: 'ranch.active-account');
  Future<void> clearActiveAccount() =>
      _storage.delete(key: 'ranch.active-account');
  Future<void> cacheJson(String accountId, String key, Object value) => _storage
      .write(key: _key(accountId, 'cache.$key'), value: jsonEncode(value));
  Future<Object?> readCachedJson(String accountId, String key) async {
    final value = await _storage.read(key: _key(accountId, 'cache.$key'));
    if (value == null) return null;
    try {
      return jsonDecode(value);
    } on FormatException {
      return null;
    }
  }

  Future<String> clientId() async {
    const key = 'ranch.client-id';
    final existing = await _storage.read(key: key);
    if (existing != null) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    await _storage.write(key: key, value: id);
    return id;
  }

  Future<void> writeDeviceToken({
    required String accountId,
    required String deviceSn,
    required String token,
    required DateTime expiresAt,
  }) async {
    final key = _key(accountId, 'device.$deviceSn');
    await _storage.write(key: '$key.session', value: token);
    await _storage.write(
      key: '$key.expires',
      value: expiresAt.toUtc().toIso8601String(),
    );
  }

  Future<void> writeLastDeviceTarget({
    required String accountId,
    required String deviceSn,
    required Uri origin,
    required String mode,
  }) async {
    final key = _key(accountId, 'last-device');
    await _storage.write(key: '$key.sn', value: deviceSn);
    await _storage.write(key: '$key.origin', value: origin.toString());
    await _storage.write(key: '$key.mode', value: mode);
  }

  Future<({String deviceSn, Uri origin, String mode})?> readLastDeviceTarget(
    String accountId,
  ) async {
    final key = _key(accountId, 'last-device');
    final deviceSn = await _storage.read(key: '$key.sn');
    final origin = Uri.tryParse(await _storage.read(key: '$key.origin') ?? '');
    final mode = await _storage.read(key: '$key.mode');
    if (deviceSn == null ||
        deviceSn.isEmpty ||
        origin == null ||
        origin.scheme != 'http' ||
        origin.port != 8080 ||
        origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        !{'lan', 'ap', 'manual'}.contains(mode)) {
      return null;
    }
    return (deviceSn: deviceSn, origin: origin, mode: mode!);
  }

  Future<({String token, DateTime expiresAt})?> readDeviceToken({
    required String accountId,
    required String deviceSn,
  }) async {
    final key = _key(accountId, 'device.$deviceSn');
    final token = await _storage.read(key: '$key.session');
    final expires = await _storage.read(key: '$key.expires');
    final expiresAt = expires == null ? null : DateTime.tryParse(expires);
    if (token == null ||
        expiresAt == null ||
        !expiresAt.isAfter(DateTime.now())) {
      return null;
    }
    return (token: token, expiresAt: expiresAt);
  }

  Future<void> deleteDeviceToken({
    required String accountId,
    required String deviceSn,
  }) async {
    final key = _key(accountId, 'device.$deviceSn');
    await _storage.delete(key: '$key.session');
    await _storage.delete(key: '$key.expires');
    final target = await readLastDeviceTarget(accountId);
    if (target?.deviceSn == deviceSn) {
      final lastDeviceKey = _key(accountId, 'last-device');
      await _storage.delete(key: '$lastDeviceKey.sn');
      await _storage.delete(key: '$lastDeviceKey.origin');
      await _storage.delete(key: '$lastDeviceKey.mode');
    }
  }
}

abstract interface class RanchKeyValueStorage {
  Future<void> write({required String key, required String value});
  Future<String?> read({required String key});
  Future<void> delete({required String key});
}

class FlutterSecureKeyValueStorage implements RanchKeyValueStorage {
  FlutterSecureKeyValueStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;
  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);
  @override
  Future<String?> read({required String key}) => _storage.read(key: key);
  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

final ranchSecureTokenStoreProvider = Provider<RanchSecureTokenStore>(
  (ref) => RanchSecureTokenStore(),
);
final ranchAuthSessionProvider = StateProvider<RanchAuthSession?>(
  (ref) => null,
);
