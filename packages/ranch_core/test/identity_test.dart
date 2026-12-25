import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';

class MemoryIdentityStorage implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<void> delete({required String key}) async => values.remove(key);
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }
}

Map<String, dynamic> sessionJson({
  String account = 'a',
  String access = 'new-access',
  String refresh = 'new-refresh',
}) => {
  'access_token': access,
  'refresh_token': refresh,
  'expires_in': 3600,
  'recent_login_token': null,
  'recent_login_expires_at': null,
  'user': {
    'id': account,
    'display_name': account,
    'locale': 'en-AU',
    'active_ranch_id': 'r',
  },
};
void main() {
  const scope = RanchScope(userId: 'a', ranchId: 'r');
  const operator = {
    'ranch': {'id': 'r', 'name': 'Ranch A'},
    'role': 'operator',
  };
  test(
    'cached role stays offline until a successful membership check',
    () async {
      final store = RanchSecureTokenStore(storage: MemoryIdentityStorage());
      await store.write('a', RanchAuthSession.fromJson(sessionJson()));
      await store.cacheJson('a', 'ranches', [operator]);
      var offline = true;
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('token'),
        transport: MockClient((request) async {
          if (offline) throw http.ClientException('offline');
          final response = request.url.path.endsWith('/me')
              ? {'id': 'a'}
              : [operator];
          return http.Response(jsonEncode(response), 200);
        }),
      );
      final container = ProviderContainer(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(client.close);
      final controller = container.read(ranchIdentityControllerProvider);
      await controller.restore();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(activeRanchRoleProvider), RanchRole.operator);
      expect(container.read(ranchCloudPausedRanchesProvider), contains(scope));
      offline = false;
      await controller.refreshIdentity();
      expect(container.read(ranchCloudPausedRanchesProvider), isEmpty);
    },
  );

  test(
    'refresh caches effective permissions separately for each ranch',
    () async {
      const effective = {
        'iot': {'level': 'none'},
        'asset': {'level': 'read'},
        'task': {'level': 'read', 'scope': 'all'},
        'finance': {'level': 'read', 'sensitive': true},
      };
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('token'),
        transport: MockClient((request) async {
          if (request.url.path.endsWith('/me')) {
            return http.Response('{"id":"a","active_ranch_id":"r"}', 200);
          }
          return http.Response(
            jsonEncode([
              {
                'ranch': {'id': 'r', 'name': 'Ranch A'},
                'role': 'viewer',
                'effective_perms': effective,
              },
            ]),
            200,
          );
        }),
      );
      final store = RanchSecureTokenStore(storage: MemoryIdentityStorage());
      final container = ProviderContainer(
        overrides: [
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession.fromJson(sessionJson()),
          ),
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(client.close);

      await container.read(ranchIdentityControllerProvider).refreshIdentity();

      expect(
        container.read(activeRanchMembershipProvider)?.effectivePerms,
        effective,
      );
      expect(
        (await store.readCachedJson('a', 'ranches') as List)
            .single['effective_perms'],
        effective,
      );
    },
  );

  test(
    'an old operator response cannot undo a newer downgrade or 403',
    () async {
      final started = Completer<void>();
      final delayed = Completer<http.Response>();
      var requests = 0;
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('token'),
        transport: MockClient((request) async {
          if (request.url.path.endsWith('/me')) {
            return http.Response('{"id":"a"}', 200);
          }
          if (++requests == 1) {
            started.complete();
            return delayed.future;
          }
          return http.Response(
            jsonEncode([
              {...operator, 'role': 'viewer'},
            ]),
            200,
          );
        }),
      );
      final store = RanchSecureTokenStore(storage: MemoryIdentityStorage());
      final container = ProviderContainer(
        overrides: [
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession.fromJson(sessionJson()),
          ),
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(client.close);
      final controller = container.read(ranchIdentityControllerProvider);
      final first = controller.refreshIdentity();
      await started.future;
      await controller.refreshIdentity();
      container.read(ranchCloudPausedRanchesProvider.notifier).state = {scope};
      delayed.complete(http.Response(jsonEncode([operator]), 200));
      await first;
      expect(container.read(activeRanchRoleProvider), RanchRole.viewer);
      expect(container.read(ranchCloudPausedRanchesProvider), contains(scope));
      expect(
        (await store.readCachedJson('a', 'ranches') as List).single['role'],
        'viewer',
      );
    },
  );

  test(
    'concurrent expired requests rotate one refresh token and persist before replay',
    () async {
      var current = RanchAuthSession(
        userId: 'a',
        accessToken: 'old',
        refreshToken: 'once',
        expiresAt: DateTime.utc(2000),
      );
      var rotations = 0, requests = 0;
      final gate = Completer<void>();
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => current,
        onSession: (session, _) async {
          current = session;
        },
        transport: MockClient((request) async {
          if (request.url.path.endsWith('/refresh')) {
            rotations++;
            expect(jsonDecode(request.body)['refresh_token'], 'once');
            expect(request.headers['authorization'], isNull);
            await gate.future;
            return http.Response(jsonEncode(sessionJson()), 200);
          }
          requests++;
          expect(request.headers['authorization'], 'Bearer new-access');
          return http.Response('{}', 200);
        }),
      );
      final tasks = List.generate(
        8,
        (_) => client.request('GET', '/ranches/r/wool-records', scope: scope),
      );
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future.wait(tasks);
      expect(rotations, 1);
      expect(requests, 8);
      expect(current.refreshToken, 'new-refresh');
      client.close();
    },
  );
  test(
    '401 replays at most once and pauses only the affected account',
    () async {
      var current = RanchAuthSession(
        userId: 'a',
        accessToken: 'old',
        refreshToken: 'once',
        expiresAt: DateTime.utc(2100),
      );
      final paused = <String>{};
      var requests = 0, rotations = 0;
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => current,
        isPaused: paused.contains,
        onInvalidated: (account) async {
          paused.add(account);
        },
        onSession: (session, _) async {
          current = session;
        },
        transport: MockClient((request) async {
          if (request.url.path.endsWith('/refresh')) {
            rotations++;
            return http.Response(jsonEncode(sessionJson()), 200);
          }
          requests++;
          return http.Response('{"code":"SESSION_EXPIRED"}', 401);
        }),
      );
      await expectLater(
        client.request('GET', '/ranches/r/wool-records', scope: scope),
        throwsA(isA<RanchFailure>()),
      );
      expect(requests, 2);
      expect(rotations, 1);
      expect(paused, {'a'});
      await expectLater(
        client.request('GET', '/ranches/r/wool-records', scope: scope),
        throwsA(isA<RanchFailure>()),
      );
      expect(requests, 2);
      expect(current.userId, 'a');
      client.close();
    },
  );
  test(
    'public requests omit credentials and account scopes cannot cross accounts',
    () async {
      var sends = 0;
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => RanchAuthSession(
          userId: 'b',
          accessToken: 'b-token',
          expiresAt: DateTime.utc(2100),
        ),
        transport: MockClient((request) async {
          sends++;
          expect(request.headers['authorization'], isNull);
          expect(request.headers['cookie'], isNull);
          return http.Response('{}', 200);
        }),
      );
      await client.publicRequest(
        'GET',
        '/system/legal',
        headers: {'Authorization': 'bad', 'Cookie': 'bad'},
      );
      await expectLater(
        client.request('GET', '/ranches/r/wool-records', scope: scope),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'ACCOUNT_SCOPE_MISMATCH',
          ),
        ),
      );
      expect(sends, 1);
      client.close();
    },
  );
  test(
    'refresh token reuse is rejected and a network failure does not invalidate cached authorization',
    () async {
      var current = RanchAuthSession(
        userId: 'a',
        accessToken: 'old',
        refreshToken: 'once',
        expiresAt: DateTime.utc(2000),
      );
      final paused = <String>[];
      final reuse = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => current,
        onInvalidated: (id) async {
          paused.add(id);
        },
        transport: MockClient(
          (_) async =>
              http.Response(jsonEncode(sessionJson(refresh: 'once')), 200),
        ),
      );
      await expectLater(
        reuse.refreshSession(),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.code,
            'code',
            'INVALID_SESSION_ROTATION',
          ),
        ),
      );
      expect(paused, ['a']);
      reuse.close();
      paused.clear();
      final offline = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => current,
        onInvalidated: (id) async {
          paused.add(id);
        },
        transport: MockClient(
          (_) async => throw http.ClientException('offline'),
        ),
      );
      await expectLater(
        offline.refreshSession(),
        throwsA(
          isA<RanchFailure>().having(
            (e) => e.kind,
            'kind',
            FailureKind.network,
          ),
        ),
      );
      expect(paused, isEmpty);
      offline.close();
    },
  );
  test(
    'invalid authorization keeps per-account membership cache available offline',
    () async {
      final storage = MemoryIdentityStorage();
      final store = RanchSecureTokenStore(storage: storage);
      await store.write(
        'a',
        RanchAuthSession(
          userId: 'a',
          accessToken: 'old',
          refreshToken: 'once',
          expiresAt: DateTime.utc(2100),
        ),
      );
      await store.cacheJson('a', 'user', {'id': 'a', 'active_ranch_id': 'r'});
      await store.cacheJson('a', 'ranches', [
        {
          'ranch': {'id': 'r', 'name': 'Ranch A'},
          'role': 'operator',
        },
      ]);
      await store.cacheJson('b', 'ranches', [
        {
          'ranch': {'id': 'other', 'name': 'Ranch B'},
          'role': 'owner',
        },
      ]);
      late ProviderContainer container;
      final client = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        session: () => container.read(ranchAuthSessionProvider),
        onInvalidated: (id) =>
            container.read(ranchIdentityControllerProvider).pauseAccount(id),
        transport: MockClient((_) async => http.Response('{}', 401)),
      );
      container = ProviderContainer(
        overrides: [
          ranchSecureTokenStoreProvider.overrideWithValue(store),
          cloudHttpClientProvider.overrideWithValue(client),
        ],
      );
      await container.read(ranchIdentityControllerProvider).restore();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(activeRanchScopeProvider), scope);
      expect(container.read(activeRanchRoleProvider), RanchRole.operator);
      expect(container.read(ranchCloudPausedAccountsProvider), {'a'});
      expect(
        (await store.readCachedJson('b', 'ranches') as List)
            .single['ranch']['name'],
        'Ranch B',
      );
      expect(container.read(ranchMembershipsProvider).single.name, 'Ranch A');
      expect(await store.read('a'), isNull);
      container.dispose();
      client.close();
      final second = ProviderContainer(
        overrides: [ranchSecureTokenStoreProvider.overrideWithValue(store)],
      );
      await second.read(ranchIdentityControllerProvider).restore();
      expect(second.read(activeRanchScopeProvider), scope);
      expect(second.read(ranchCloudAuthorizedProvider), isFalse);
      second.dispose();
    },
  );
  test(
    'identifier normalization and the role matrix match the API contract',
    () {
      expect(LoginIdentifier.parse('0412 345 678').value, '+61412345678');
      expect(LoginIdentifier.parse(' USER@example.com ').toJson(), {
        'kind': 'email',
        'value': 'user@example.com',
      });
      expect(LoginIdentifier.parse('+64 21 123 4567').value, '+64211234567');
      expect(
        () => LoginIdentifier.parse('412345678'),
        throwsA(isA<RanchFailure>()),
      );
      expect(RanchRole.viewer.canImport, isFalse);
      expect(RanchRole.operator.canImport, isTrue);
      expect(RanchRole.operator.canManageDevices, isFalse);
      expect(RanchRole.admin.canManageRole(RanchRole.admin), isFalse);
      expect(RanchRole.admin.canManageRole(RanchRole.viewer), isTrue);
      expect(RanchRole.owner.canManageRole(RanchRole.owner), isFalse);
      expect(RanchRole.owner.canManageRole(RanchRole.admin), isTrue);
    },
  );
  test(
    'feedback uses a distinct signed PUT with no bearer or redirects',
    () async {
      final cloud = CloudHttpClient(
        Uri.parse('https://cloud.invalid'),
        credentials: const CloudCredential('account-token'),
        transport: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'upload_id': 'upload',
              'upload_url': 'https://storage.invalid/object?signature=secret',
              'method': 'PUT',
              'headers': {'content-type': 'image/png'},
              'expires_at': DateTime.utc(2100).toIso8601String(),
              'completion_token': 'completion',
            }),
            201,
          ),
        ),
      );
      final uploader = FeedbackAttachmentUploader(
        cloud,
        transport: MockClient((request) async {
          expect(request.headers['authorization'], isNull);
          expect(request.headers['x-device-session'], isNull);
          expect(request.followRedirects, isFalse);
          expect(request.method, 'PUT');
          return http.Response('', 200);
        }),
      );
      expect(
        await uploader.upload(
          Uint8List.fromList([1, 2]),
          contentType: 'image/png',
          sha256: 'a' * 64,
        ),
        {'upload_id': 'upload', 'completion_token': 'completion'},
      );
      uploader.close();
      cloud.close();
    },
  );
}
