import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'identity_test.dart' show MemoryIdentityStorage, sessionJson;

class SlowSessionStorage extends MemoryIdentityStorage {
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<void> write({required String key, required String value}) async {
    if (key.endsWith('.session') && value.contains('new-login')) {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    await super.write(key: key, value: value);
  }
}

RanchAuthSession auth(String id, String token) => RanchAuthSession(
  userId: id,
  accessToken: token,
  refreshToken: 'refresh-$token',
  expiresAt: DateTime.utc(2100),
);

void main() {
  for (final status in [200, 401]) {
    test(
      'late refresh $status during recent-login secure write keeps new credentials',
      () async {
        final storage = SlowSessionStorage(), gate = Completer<http.Response>();
        final store = RanchSecureTokenStore(storage: storage);
        late ProviderContainer container;
        final cloud = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          session: () => container.read(ranchAuthSessionProvider),
          transport: MockClient((_) => gate.future),
          onSessionRotation: (old, next, json) => container
              .read(ranchIdentityControllerProvider)
              .applySession(next, json, expectedSession: old),
          onSessionInvalidated: (old) => container
              .read(ranchIdentityControllerProvider)
              .pauseAccount(old.userId, expectedSession: old),
        );
        container = ProviderContainer(
          overrides: [
            cloudHttpClientProvider.overrideWithValue(cloud),
            ranchSecureTokenStoreProvider.overrideWithValue(store),
          ],
        );
        final old = auth('a', 'old');
        container.read(ranchAuthSessionProvider.notifier).state = old;
        final json =
            sessionJson(access: 'new-login', refresh: 'new-login-refresh')
              ..['recent_login_token'] = 'recent-proof'
              ..['recent_login_expires_at'] = DateTime.utc(
                2100,
              ).toIso8601String();
        final next = RanchAuthSession.fromJson(json);
        final writing = container
            .read(ranchIdentityControllerProvider)
            .applySession(next, json);
        await storage.entered.future;
        final rotating = cloud.refreshSession();
        final handled = rotating.then<Object>(
          (value) => value,
          onError: (Object error) => error,
        );
        gate.complete(
          http.Response(
            jsonEncode(
              status == 200 ? sessionJson() : {'code': 'UNAUTHORIZED'},
            ),
            status,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        storage.release.complete();
        await writing;
        await handled;
        expect(
          container.read(ranchAuthSessionProvider)?.accessToken,
          'new-login',
        );
        expect(container.read(ranchCloudAuthorizedProvider), isTrue);
        expect((await store.read('a'))?.recentLoginToken, 'recent-proof');
        container.dispose();
        cloud.close();
      },
    );
  }
  test(
    'duplicate departure cannot supersede a successful first departure',
    () async {
      final gate = Completer<http.Response>();
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('a'),
        transport: MockClient((_) => gate.future),
      );
      final container = ProviderContainer(
        overrides: [
          cloudHttpClientProvider.overrideWithValue(cloud),
          ranchSecureTokenStoreProvider.overrideWithValue(
            RanchSecureTokenStore(storage: MemoryIdentityStorage()),
          ),
        ],
      );
      container.read(ranchAuthSessionProvider.notifier).state = auth(
        'a',
        'token',
      );
      final controller = container.read(ranchIdentityControllerProvider),
          first = container.read(ranchIdentityControllerProvider).signOut();
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        controller.signOut(),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'ACCOUNT_DEPARTURE_IN_PROGRESS',
          ),
        ),
      );
      gate.complete(http.Response('', 204));
      await first;
      expect(container.read(ranchAuthSessionProvider), isNull);
      container.dispose();
      cloud.close();
    },
  );
  for (final identifier in [false, true]) {
    test(
      'late ${identifier ? 'identifier' : 'profile'} response cannot update another account',
      () async {
        final response = Completer<http.Response>();
        final storage = MemoryIdentityStorage();
        final store = RanchSecureTokenStore(storage: storage);
        final cloud = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('a'),
          transport: MockClient((_) => response.future),
        );
        final container = ProviderContainer(
          overrides: [
            cloudHttpClientProvider.overrideWithValue(cloud),
            ranchSecureTokenStoreProvider.overrideWithValue(store),
          ],
        );
        container.read(ranchAuthSessionProvider.notifier).state = auth(
          'a',
          'token-a',
        );
        final controller = container.read(ranchIdentityControllerProvider);
        final future = identifier
            ? controller.changeIdentifier('challenge', '123456')
            : controller.updateProfile('New', 'en-AU');
        await Future<void>.delayed(Duration.zero);
        container.read(ranchAuthSessionProvider.notifier).state = auth(
          'b',
          'token-b',
        );
        container.read(ranchUserProvider.notifier).state = {
          'id': 'b',
          'display_name': 'B',
        };
        response.complete(
          http.Response(jsonEncode({'id': 'a', 'display_name': 'A'}), 200),
        );
        await expectLater(
          future,
          throwsA(
            isA<RanchFailure>().having(
              (e) => e.code,
              'code',
              'ACCOUNT_CHANGED',
            ),
          ),
        );
        expect(container.read(ranchUserProvider)?['id'], 'b');
        expect(await store.readCachedJson('b', 'user'), isNull);
        expect(storage.values, isEmpty);
        cloud.close();
        container.dispose();
      },
    );
  }
  test(
    'late refresh does not replace recent login for the same account',
    () async {
      var current = auth('a', 'old');
      final gate = Completer<http.Response>();
      var writes = 0;
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => current,
        onSession: (next, _) async {
          current = next;
          writes++;
        },
        transport: MockClient((_) => gate.future),
      );
      final rotating = client.refreshSession();
      await Future<void>.delayed(Duration.zero);
      final reauthenticated = RanchAuthSession(
        userId: 'a',
        accessToken: 'recent',
        refreshToken: 'fresh',
        expiresAt: DateTime.utc(2100),
        recentLoginToken: 'recent-token',
        recentLoginExpiresAt: DateTime.utc(2100),
      );
      current = reauthenticated;
      gate.complete(
        http.Response(
          jsonEncode(
            sessionJson(access: 'rotated', refresh: 'rotated-refresh'),
          ),
          200,
        ),
      );
      expect(await rotating, same(reauthenticated));
      expect(writes, 0);
      expect(current.recentLoginToken, 'recent-token');
      client.close();
    },
  );
  test(
    'departure lease covers remote request and releases after failure',
    () async {
      var frozen = false, checks = 0;
      final remote = Completer<http.Response>();
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('a'),
        transport: MockClient((_) => remote.future),
      );
      final container = ProviderContainer(
        overrides: [
          cloudHttpClientProvider.overrideWithValue(cloud),
          ranchSecureTokenStoreProvider.overrideWithValue(
            RanchSecureTokenStore(storage: MemoryIdentityStorage()),
          ),
          ranchAccountDepartureLeaseProvider.overrideWithValue((_) async {
            frozen = true;
            return () => frozen = false;
          }),
          ranchAccountDepartureGuardProvider.overrideWithValue((_) async {
            expect(frozen, isTrue);
            checks++;
          }),
        ],
      );
      container.read(ranchAuthSessionProvider.notifier).state = auth(
        'a',
        'old',
      );
      final departing = container
          .read(ranchIdentityControllerProvider)
          .signOut();
      await Future<void>.delayed(Duration.zero);
      expect(frozen, isTrue);
      expect(container.read(ranchAccountsLeavingProvider), contains('a'));
      remote.complete(http.Response('{"code":"FORBIDDEN"}', 403));
      await expectLater(departing, throwsA(isA<RanchFailure>()));
      expect(checks, 1);
      expect(frozen, isFalse);
      expect(container.read(ranchAccountsLeavingProvider), isEmpty);
      expect(container.read(ranchAuthSessionProvider)?.userId, 'a');
      cloud.close();
      container.dispose();
    },
  );
}
