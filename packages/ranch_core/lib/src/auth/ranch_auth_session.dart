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
  });
  final String userId;
  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAt;
}

class RanchSecureTokenStore {
  RanchSecureTokenStore({RanchKeyValueStorage? storage})
    : _storage = storage ?? FlutterSecureKeyValueStorage();
  final RanchKeyValueStorage _storage;
  String _key(String accountId, String token) => 'ranch.$accountId.$token';
  Future<void> write(String accountId, RanchAuthSession session) async {
    await _storage.write(
      key: _key(accountId, 'access'),
      value: session.accessToken,
    );
    if (session.refreshToken case final refresh?) {
      await _storage.write(key: _key(accountId, 'refresh'), value: refresh);
    } else {
      await _storage.delete(key: _key(accountId, 'refresh'));
    }
    await _storage.write(
      key: _key(accountId, 'expires'),
      value: session.expiresAt.toUtc().toIso8601String(),
    );
  }

  Future<RanchAuthSession?> read(String accountId) async {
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
    await _storage.delete(key: _key(accountId, 'access'));
    await _storage.delete(key: _key(accountId, 'refresh'));
    await _storage.delete(key: _key(accountId, 'expires'));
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
