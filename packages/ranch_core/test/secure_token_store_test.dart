import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';

class MemorySecureStore implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<void> write({required String key, required String value}) async =>
      values[key] = value;
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> delete({required String key}) async => values.remove(key);
}

void main() {
  test('cloud and device tokens are isolated by account and device', () async {
    final backing = MemorySecureStore();
    final store = RanchSecureTokenStore(storage: backing);
    final expiry = DateTime.utc(2100);
    await store.write(
      'account-a',
      RanchAuthSession(
        userId: 'account-a',
        accessToken: 'cloud-a',
        expiresAt: expiry,
        refreshToken: 'refresh-a',
      ),
    );
    await store.writeDeviceToken(
      accountId: 'account-a',
      deviceSn: 'WA-007',
      token: 'device-a',
      expiresAt: expiry,
    );
    await store.writeLastDeviceTarget(
      accountId: 'account-a',
      deviceSn: 'WA-007',
      origin: Uri.parse('http://192.168.1.40:8080'),
      mode: 'lan',
    );
    await store.write(
      'account-b',
      RanchAuthSession(
        userId: 'account-b',
        accessToken: 'cloud-b',
        expiresAt: expiry,
      ),
    );
    expect((await store.read('account-a'))?.accessToken, 'cloud-a');
    expect((await store.read('account-b'))?.accessToken, 'cloud-b');
    expect(
      (await store.readDeviceToken(
        accountId: 'account-a',
        deviceSn: 'WA-007',
      ))?.token,
      'device-a',
    );
    expect(
      await store.readDeviceToken(accountId: 'account-b', deviceSn: 'WA-007'),
      isNull,
    );
    expect(await store.readLastDeviceTarget('account-a'), (
      deviceSn: 'WA-007',
      origin: Uri.parse('http://192.168.1.40:8080'),
      mode: 'lan',
    ));
    expect(await store.readLastDeviceTarget('account-b'), isNull);
    expect(backing.values['ranch.account-a.device.WA-007.session'], 'device-a');
    expect(
      backing.values.containsKey('ranch.account-b.device.WA-007.session'),
      isFalse,
    );
  });

  test(
    'removing refresh credentials and expired device tokens cannot reuse stale values',
    () async {
      final store = RanchSecureTokenStore(storage: MemorySecureStore());
      await store.write(
        'account',
        RanchAuthSession(
          userId: 'account',
          accessToken: 'first',
          expiresAt: DateTime.utc(2100),
          refreshToken: 'old-refresh',
        ),
      );
      await store.write(
        'account',
        RanchAuthSession(
          userId: 'account',
          accessToken: 'second',
          expiresAt: DateTime.utc(2100),
        ),
      );
      expect((await store.read('account'))?.refreshToken, isNull);
      await store.writeDeviceToken(
        accountId: 'account',
        deviceSn: 'WA-007',
        token: 'expired',
        expiresAt: DateTime.utc(2000),
      );
      expect(
        await store.readDeviceToken(accountId: 'account', deviceSn: 'WA-007'),
        isNull,
      );
    },
  );

  test(
    'device origin settings are removed with that device secure session',
    () async {
      final store = RanchSecureTokenStore(storage: MemorySecureStore());
      await store.writeLastDeviceTarget(
        accountId: 'account',
        deviceSn: 'WA-007',
        origin: Uri.parse('http://10.42.0.1:8080'),
        mode: 'ap',
      );
      await store.writeDeviceToken(
        accountId: 'account',
        deviceSn: 'WA-007',
        token: 'device-session',
        expiresAt: DateTime.utc(2100),
      );

      await store.deleteDeviceToken(accountId: 'account', deviceSn: 'WA-007');

      expect(await store.readLastDeviceTarget('account'), isNull);
      expect(
        await store.readDeviceToken(accountId: 'account', deviceSn: 'WA-007'),
        isNull,
      );
    },
  );
}
