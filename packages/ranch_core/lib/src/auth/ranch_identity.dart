import 'dart:convert';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../errors/ranch_failure.dart';
import '../network/cloud_http_client.dart';
import 'ranch_auth_session.dart';

enum RanchRole {
  owner,
  admin,
  operator,
  viewer;

  bool get canImport => this != viewer;
  bool get canManageDevices => this == owner || this == admin;
  bool get canManageMembers => canManageDevices;
  bool get canEditRanch => this == owner;
  bool canManageRole(RanchRole target) =>
      target != owner && (this == owner || (this == admin && target != admin));
  static RanchRole parse(String value) => values.byName(value);
}

class RanchMembership {
  const RanchMembership({
    required this.ranch,
    required this.role,
    this.effectivePerms = const {},
  });
  final Map<String, dynamic> ranch;
  final RanchRole role;
  final Map<String, dynamic> effectivePerms;
  Map? get _task =>
      effectivePerms['task'] is Map ? effectivePerms['task'] as Map : null;
  bool get canReadTasks =>
      const {'read', 'operate', 'admin'}.contains(_task?['level']);
  bool get canOperateTasks =>
      const {'operate', 'admin'}.contains(_task?['level']);
  bool canSeeTask(RanchScope scope, Map<String, dynamic> task) =>
      canReadTasks &&
      scope.ranchId == id &&
      task['ranch_id'] == id &&
      (_task?['scope'] == 'all' || task['assignee_user_id'] == scope.userId);
  String get id => ranch['id'] as String;
  String get name => ranch['name'] as String;
  factory RanchMembership.fromJson(Map<String, dynamic> value) {
    final role = RanchRole.parse(value['role'] as String);
    final rawPerms = value['effective_perms'];
    return RanchMembership(
      ranch: value['ranch'] as Map<String, dynamic>,
      role: role,
      effectivePerms: rawPerms is Map<String, dynamic>
          ? Map<String, dynamic>.unmodifiable(rawPerms)
          : defaultRanchPermissions(role),
    );
  }
  Map<String, dynamic> toJson() => {
    'ranch': ranch,
    'role': role.name,
    'effective_perms': effectivePerms,
  };
}

Map<String, dynamic> defaultRanchPermissions(RanchRole role) => switch (role) {
  RanchRole.owner => const {
    'iot': {'level': 'admin'},
    'asset': {'level': 'admin'},
    'task': {'level': 'admin', 'scope': 'all'},
    'finance': {'level': 'admin', 'sensitive': true},
  },
  RanchRole.admin => const {
    'iot': {'level': 'admin'},
    'asset': {'level': 'admin'},
    'task': {'level': 'admin', 'scope': 'all'},
    'finance': {'level': 'operate', 'sensitive': false},
  },
  RanchRole.operator => const {
    'iot': {'level': 'operate'},
    'asset': {'level': 'operate'},
    'task': {'level': 'operate', 'scope': 'assigned_only'},
    'finance': {'level': 'none', 'sensitive': false},
  },
  RanchRole.viewer => const {
    'iot': {'level': 'read'},
    'asset': {'level': 'read'},
    'task': {'level': 'read', 'scope': 'all'},
    'finance': {'level': 'none', 'sensitive': false},
  },
};

class LoginIdentifier {
  const LoginIdentifier(this.kind, this.value);
  final String kind;
  final String value;
  factory LoginIdentifier.parse(String input) {
    final raw = input.trim();
    if (raw.contains('@')) {
      if (raw.length > 254 ||
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(raw)) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_IDENTIFIER',
        );
      }
      return LoginIdentifier('email', raw.toLowerCase());
    }
    var number = raw.replaceAll(RegExp(r'[\s()\-]'), '');
    if (RegExp(r'^0[0-9]{9}$').hasMatch(number)) {
      number = '+61${number.substring(1)}';
    }
    if (!RegExp(r'^\+[1-9][0-9]{6,14}$').hasMatch(number)) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_IDENTIFIER',
      );
    }
    return LoginIdentifier('phone', number);
  }
  Map<String, dynamic> toJson() => {'kind': kind, 'value': value};
}

const auStateCodes = ['ACT', 'NSW', 'NT', 'QLD', 'SA', 'TAS', 'VIC', 'WA'];
const auTimeZones = [
  'Australia/Sydney',
  'Australia/Melbourne',
  'Australia/Brisbane',
  'Australia/Adelaide',
  'Australia/Perth',
  'Australia/Hobart',
  'Australia/Darwin',
  'Australia/Broken_Hill',
  'Australia/Eucla',
  'Australia/Lord_Howe',
];
const auStateTimeZones = {
  'ACT': 'Australia/Sydney',
  'NSW': 'Australia/Sydney',
  'NT': 'Australia/Darwin',
  'QLD': 'Australia/Brisbane',
  'SA': 'Australia/Adelaide',
  'TAS': 'Australia/Hobart',
  'VIC': 'Australia/Melbourne',
  'WA': 'Australia/Perth',
};

final ranchMembershipsProvider = StateProvider<List<RanchMembership>>(
  (ref) => const [],
);
final activeRanchIdProvider = StateProvider<String?>((ref) => null);
final ranchUserProvider = StateProvider<Map<String, dynamic>?>((ref) => null);
final ranchCloudPausedAccountsProvider = StateProvider<Set<String>>(
  (ref) => const {},
);
final ranchCloudAuthorizedProvider = Provider<bool>((ref) {
  final session = ref.watch(ranchAuthSessionProvider);
  return session != null &&
      session.accessToken.isNotEmpty &&
      !ref.watch(ranchCloudPausedAccountsProvider).contains(session.userId);
});

/// 宿主在最终退出前再次检查备份，避免确认弹窗期间新增记录绕过保护。
final ranchAccountDepartureGuardProvider =
    Provider<Future<void> Function(String)>((ref) => (_) async {});
final ranchAccountDepartureLeaseProvider =
    Provider<Future<void Function()> Function(String)>(
      (ref) =>
          (_) async => () {},
    );
final ranchAccountsLeavingProvider = StateProvider<Set<String>>(
  (ref) => const {},
);
final ranchCloudPausedRanchesProvider = StateProvider<Set<RanchScope>>(
  (ref) => const {},
);
final activeRanchMembershipProvider = Provider<RanchMembership?>((ref) {
  final id = ref.watch(activeRanchIdProvider);
  return ref
      .watch(ranchMembershipsProvider)
      .where((item) => item.id == id)
      .firstOrNull;
});
final activeRanchRoleProvider = Provider<RanchRole?>(
  (ref) => ref.watch(activeRanchMembershipProvider)?.role,
);
final activeRanchScopeProvider = Provider<RanchScope?>((ref) {
  final user = ref.watch(ranchAuthSessionProvider)?.userId;
  final ranch = ref.watch(activeRanchIdProvider);
  return user == null || ranch == null
      ? null
      : RanchScope(userId: user, ranchId: ranch);
});

/// 身份缓存只包含当前账号资料与其已授权牧场，绝不清理检测数据。
class RanchIdentityController {
  RanchIdentityController(this.ref);
  final Ref ref;
  int _authEpoch = 0;
  int _membershipRequest = 0;
  Future<void> _sessionWrites = Future.value();
  Future<void> _serializeSession(Future<void> Function() action) async {
    final previous = _sessionWrites;
    final completed = Completer<void>();
    _sessionWrites = completed.future;
    try {
      await previous;
      await action();
    } finally {
      completed.complete();
    }
  }

  CloudHttpClient get client => ref.read(cloudHttpClientProvider);
  RanchSecureTokenStore get store => ref.read(ranchSecureTokenStoreProvider);
  String get accountId {
    final id = ref.read(ranchAuthSessionProvider)?.userId;
    if (id == null) throw const RanchFailure(FailureKind.unauthorized);
    return id;
  }

  Future<void> restore() async {
    if (ref.read(ranchAuthSessionProvider) != null) return;
    try {
      final account = await store.readActiveAccount();
      if (account == null) return;
      final user = await store.readCachedJson(account, 'user');
      final ranches = await store.readCachedJson(account, 'ranches');
      var session = await store.read(account);
      if (session == null && user is Map<String, dynamic>) {
        session = RanchAuthSession(
          userId: account,
          accessToken: '',
          expiresAt: DateTime.fromMillisecondsSinceEpoch(0),
        );
        ref.read(ranchCloudPausedAccountsProvider.notifier).state = {
          ...ref.read(ranchCloudPausedAccountsProvider),
          account,
        };
      }
      if (session == null) return;
      ref.read(ranchAuthSessionProvider.notifier).state = session;
      if (user is Map<String, dynamic>) {
        ref.read(ranchUserProvider.notifier).state = user;
      }
      if (ranches is List) {
        final cached = ranches
            .map((r) => RanchMembership.fromJson(r as Map<String, dynamic>))
            .toList();
        // 离线仍能查看本地牧场。缓存角色不能解除上次撤权留下的阻塞。
        ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
          ...ref.read(ranchCloudPausedRanchesProvider),
          for (final ranch in cached)
            RanchScope(userId: account, ranchId: ranch.id),
        };
        ref.read(ranchMembershipsProvider.notifier).state = cached;
      }
      final cachedActive = await store.readCachedJson(account, 'active-ranch');
      _selectAvailable(
        cachedActive is String
            ? cachedActive
            : user is Map
            ? user['active_ranch_id'] as String?
            : null,
      );
      if (session.accessToken.isNotEmpty) {
        unawaited(_refreshAfterRestore());
      }
    } catch (_) {
      /* 平台安全存储不可用时进入真实登录入口。 */
    }
  }

  Future<void> _refreshAfterRestore() async {
    try {
      await refreshIdentity();
    } catch (_) {
      // 启动先交付缓存；联网检查失败或宿主已销毁均不覆盖本机内容。
    }
  }

  Future<Map<String, dynamic>> legal(String locale) async {
    try {
      final response = await client.publicRequest(
        'GET',
        '/system/legal?locale=$locale',
      );
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      await store.cacheJson('_public', 'legal.$locale', json);
      return json;
    } on RanchFailure {
      final cached = await store.readCachedJson('_public', 'legal.$locale');
      if (cached is Map<String, dynamic>) return cached;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> challenge(
    String input,
    String locale, {
    String purpose = 'login',
  }) async =>
      jsonDecode(
            (await client.publicRequest(
              'POST',
              '/auth/challenges',
              body: {
                'identifier': LoginIdentifier.parse(input).toJson(),
                'purpose': purpose,
                'locale': locale,
              },
            )).body,
          )
          as Map<String, dynamic>;

  Future<void> signIn({
    required String input,
    required String secret,
    required String legalVersion,
    String? challengeId,
    bool password = false,
    String? expectedUserId,
  }) => _authenticate(
    input: input,
    secret: secret,
    legalVersion: legalVersion.isEmpty ? null : legalVersion,
    challengeId: challengeId,
    password: password,
    expectedUserId: expectedUserId,
  );
  Future<void> register({
    required String input,
    required String code,
    required String password,
    required String challengeId,
    required String legalVersion,
    String? invitationCode,
  }) => _authenticate(
    input: input,
    secret: code,
    legalVersion: legalVersion,
    challengeId: challengeId,
    registrationPassword: password,
    invitationCode: invitationCode,
  );
  Future<List<String>> socialProviders() async {
    try {
      final response = await client.publicRequest('GET', '/auth/social');
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final list = decoded['providers'];
        if (list is List) {
          return list
              .whereType<String>()
              .where((p) => p == 'google' || p == 'apple')
              .toList(growable: false);
        }
        if (decoded['enabled'] == true) {
          return const ['google', 'apple'];
        }
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  Future<bool> socialAvailable() async => (await socialProviders()).isNotEmpty;

  Future<Map<String, dynamic>> startSocial(String provider) async =>
      jsonDecode(
            (await client.publicRequest(
              'POST',
              '/auth/social/start',
              body: {'provider': provider, 'platform': 'app'},
            )).body,
          )
          as Map<String, dynamic>;

  Future<void> socialLogin(
    Map<String, String> identity,
    String locale, {
    String? version,
    bool create = false,
    String? invitationCode,
  }) => _authenticate(
    input: '',
    secret: '',
    social: {
      'identity': identity,
      'locale': locale,
      'action': create ? 'create' : 'login',
    },
    legalVersion: version,
    invitationCode: invitationCode,
  );

  Future<void> bindAndSignIn(
    Map<String, String> identity, {
    required String input,
    required String secret,
    required bool password,
    String? challengeId,
    String? version,
  }) => _authenticate(
    input: input,
    secret: secret,
    password: password,
    challengeId: challengeId,
    legalVersion: version,
    link: identity,
  );

  Future<List<Map<String, dynamic>>> linkedIdentities() async =>
      (jsonDecode((await client.accountRequest('GET', '/me/identities')).body)
              as List)
          .cast<Map<String, dynamic>>();
  Future<void> manageIdentity({
    String? id,
    Map<String, String>? ticket,
    required String challengeId,
    required String code,
  }) async {
    final verification = {'challenge_id': challengeId, 'code': code};
    await client.accountRequest(
      'POST',
      id == null
          ? '/me/identities/link'
          : '/me/identities/${Uri.encodeComponent(id)}/unlink',
      body: id == null
          ? {'identity': ticket, 'verification': verification}
          : verification,
    );
  }

  Future<void> _authenticate({
    Map<String, dynamic>? social,
    Map<String, String>? link,
    required String input,
    required String secret,
    String? legalVersion,
    String? registrationPassword,
    String? invitationCode,
    String? challengeId,
    bool password = false,
    String? expectedUserId,
  }) async {
    final epoch = ++_authEpoch;
    final previousSession = ref.read(ranchAuthSessionProvider);
    final response = await client.publicRequest(
      'POST',
      social == null ? '/auth/sessions' : '/auth/social/sessions',
      body: {
        'client_id': await store.clientId(),
        'accepted_legal_version': ?legalVersion,
        if (invitationCode != null && invitationCode.trim().isNotEmpty)
          'invitation_code': invitationCode.trim().toUpperCase(),
        if (social != null)
          ...social
        else ...{
          'link_identity': ?link,
          'method': registrationPassword != null
              ? 'register'
              : password
              ? 'password'
              : 'code',
          if (!password && registrationPassword == null) 'sign_in_only': true,
          'password': ?registrationPassword,
          if (password) 'identifier': LoginIdentifier.parse(input).toJson(),
          if (password)
            'password': secret
          else ...{
            'challenge_id': challengeId,
            'code': secret,
          },
        },
      },
    );
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    if (expectedUserId != null &&
        (json['user'] as Map<String, dynamic>)['id'] != expectedUserId) {
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'ACCOUNT_SCOPE_MISMATCH',
      );
    }
    final next = RanchAuthSession.fromJson(json);
    if (previousSession != null &&
        previousSession.userId == next.userId &&
        previousSession.accessToken != next.accessToken) {
      try {
        await client.revokeSession(previousSession);
      } on RanchFailure {
        /* 新会话仍可使用，旧会话到期后撤销。 */
      }
    }
    await applySession(next, json, epoch: epoch);
    await refreshIdentity();
  }

  Future<void> applySession(
    RanchAuthSession session,
    Map<String, dynamic> json, {
    int? epoch,
    RanchAuthSession? expectedSession,
  }) async {
    final operation = epoch ?? _authEpoch;
    await _serializeSession(() async {
      final current = ref.read(ranchAuthSessionProvider);
      if (expectedSession != null &&
          (current?.accessToken != expectedSession.accessToken ||
              current?.refreshToken != expectedSession.refreshToken)) {
        return;
      }
      if (operation != _authEpoch ||
          ref.read(ranchAccountsLeavingProvider).contains(session.userId)) {
        throw const RanchFailure(
          FailureKind.unauthorized,
          code: 'ACCOUNT_CHANGED',
        );
      }
      final previous = ref.read(ranchAuthSessionProvider)?.userId;
      if (previous != session.userId) {
        ref.read(activeRanchIdProvider.notifier).state = null;
        ref.read(ranchMembershipsProvider.notifier).state = [];
      }
      await store.write(session.userId, session, activate: false);
      if (operation != _authEpoch) {
        throw const RanchFailure(
          FailureKind.unauthorized,
          code: 'ACCOUNT_CHANGED',
        );
      }
      await store.activateAccount(session.userId);
      ref.read(ranchAuthSessionProvider.notifier).state = session;
      ref.read(ranchCloudPausedAccountsProvider.notifier).state = {
        ...ref.read(ranchCloudPausedAccountsProvider),
      }..remove(session.userId);
      final user = json['user'] as Map<String, dynamic>;
      ref.read(ranchUserProvider.notifier).state = user;
      await store.cacheJson(session.userId, 'user', user);
    });
  }

  Future<void> pauseAccount(
    String account, {
    RanchAuthSession? expectedSession,
  }) async {
    await _serializeSession(() async {
      final current = ref.read(ranchAuthSessionProvider);
      if (expectedSession != null &&
          (current?.accessToken != expectedSession.accessToken ||
              current?.refreshToken != expectedSession.refreshToken)) {
        return;
      }
      ref.read(ranchCloudPausedAccountsProvider.notifier).state = {
        ...ref.read(ranchCloudPausedAccountsProvider),
        account,
      };
      await store.delete(account);
    });
  }

  Future<void> refreshIdentity() => _refreshMemberships(includeProfile: true);

  /// 周期同步只核对成员列表，避免重复下载账号资料和重写未变化的缓存。
  Future<void> refreshMemberships() =>
      _refreshMemberships(includeProfile: false);

  Future<void> _refreshMemberships({required bool includeProfile}) async {
    final id = accountId;
    final epoch = _authEpoch;
    final user = includeProfile
        ? jsonDecode((await client.accountRequest('GET', '/me')).body)
              as Map<String, dynamic>
        : null;
    bool isCurrent() =>
        epoch == _authEpoch &&
        ref.read(ranchAuthSessionProvider)?.userId == id &&
        ref.read(ranchCloudAuthorizedProvider);
    if (!isCurrent()) return;
    final request = ++_membershipRequest;
    final paused = ref.read(ranchCloudPausedRanchesProvider);
    final ranches =
        (jsonDecode((await client.accountRequest('GET', '/ranches')).body)
                as List)
            .map((r) => RanchMembership.fromJson(r as Map<String, dynamic>))
            .toList();
    if (!isCurrent() || request != _membershipRequest) return;
    if (user != null) ref.read(ranchUserProvider.notifier).state = user;
    final current = ref.read(ranchMembershipsProvider);
    final changed = jsonEncode(current) != jsonEncode(ranches);
    // 请求发出之后新收到的 403 必须由下一次查询确认。
    final canResume =
        identical(paused, ref.read(ranchCloudPausedRanchesProvider)) &&
        paused.any((scope) => scope.userId == id);
    if (canResume) {
      ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
        ...paused.where((scope) => scope.userId != id),
      };
    }
    if (changed || canResume || includeProfile) {
      ref.read(ranchMembershipsProvider.notifier).state = ranches;
    }
    _selectAvailable(
      ref.read(activeRanchIdProvider) ?? user?['active_ranch_id'] as String?,
    );
    if (changed || includeProfile) {
      await store.cacheJson(
        id,
        'ranches',
        ranches.map((r) => r.toJson()).toList(),
      );
    }
    if (user != null) await store.cacheJson(id, 'user', user);
  }

  void _selectAvailable(String? preferred) {
    final ranches = ref.read(ranchMembershipsProvider);
    ref
        .read(activeRanchIdProvider.notifier)
        .state = ranches.any((r) => r.id == preferred)
        ? preferred
        : ranches.firstOrNull?.id;
  }

  Future<void> selectRanch(String id) async {
    if (!ref.read(ranchMembershipsProvider).any((r) => r.id == id)) {
      throw const RanchFailure(FailureKind.forbidden);
    }
    ref.read(activeRanchIdProvider.notifier).state = id;
    await store.cacheJson(accountId, 'active-ranch', id);
    if (ref.read(ranchCloudAuthorizedProvider)) {
      try {
        await client.accountRequest(
          'PATCH',
          '/me',
          body: {'active_ranch_id': id},
        );
      } on RanchFailure catch (failure) {
        if (failure.kind != FailureKind.network) rethrow;
      }
    }
  }

  Future<void> resetPassword(
    String challengeId,
    String code,
    String password,
  ) async {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code) ||
        password.length < 12 ||
        password.length > 128) {
      throw const RanchFailure(FailureKind.validation);
    }
    await client.publicRequest(
      'POST',
      '/auth/password-reset',
      body: {
        'challenge_id': challengeId,
        'code': code,
        'new_password': password,
      },
    );
  }

  Future<void> updateProfile(String name, String locale) async {
    final id = accountId;
    final user =
        jsonDecode(
              (await client.accountRequest(
                'PATCH',
                '/me',
                body: {'display_name': name, 'locale': locale},
              )).body,
            )
            as Map<String, dynamic>;
    if (ref.read(ranchAuthSessionProvider)?.userId != id || user['id'] != id) {
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'ACCOUNT_CHANGED',
      );
    }
    ref.read(ranchUserProvider.notifier).state = user;
    await store.cacheJson(id, 'user', user);
  }

  String recentLoginToken() {
    final session = ref.read(ranchAuthSessionProvider);
    if (session == null || !session.hasRecentLogin) {
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'RECENT_LOGIN_REQUIRED',
      );
    }
    return session.recentLoginToken!;
  }

  Future<Map<String, dynamic>> identifierChallenge(String input) async =>
      jsonDecode(
            (await client.accountRequest(
              'POST',
              '/me/identifier-challenges',
              body: {
                'identifier': LoginIdentifier.parse(input).toJson(),
                'recent_login_token': recentLoginToken(),
              },
            )).body,
          )
          as Map<String, dynamic>;
  Future<void> changeIdentifier(String challengeId, String code) async {
    final id = accountId;
    final user =
        jsonDecode(
              (await client.accountRequest(
                'PUT',
                '/me/identifiers',
                body: {'challenge_id': challengeId, 'code': code},
              )).body,
            )
            as Map<String, dynamic>;
    if (ref.read(ranchAuthSessionProvider)?.userId != id || user['id'] != id) {
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'ACCOUNT_CHANGED',
      );
    }
    ref.read(ranchUserProvider.notifier).state = user;
    await store.cacheJson(id, 'user', user);
  }

  Future<List<Map<String, dynamic>>> invitations() async =>
      (jsonDecode(
                (await client.accountRequest(
                  'GET',
                  '/me/ranch-invitations',
                )).body,
              )
              as List)
          .cast<Map<String, dynamic>>();
  Future<void> acceptInvitation(String id) async {
    await client.accountRequest(
      'POST',
      '/me/ranch-invitations/${Uri.encodeComponent(id)}/accept',
    );
    await refreshIdentity();
  }

  Future<void> acceptInvitationCode(String code) async {
    final normalized = code.trim().toUpperCase();
    if (!RegExp(r'^[A-F0-9]{8}$').hasMatch(normalized)) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVITATION_INVALID',
      );
    }
    await client.accountRequest(
      'POST',
      '/me/ranch-invitations/accept-code',
      body: {'invitation_code': normalized},
    );
    await refreshIdentity();
  }

  Future<void> saveRanch(Map<String, dynamic> input, {String? id}) async {
    if (!auStateCodes.contains(input['state_code']) ||
        !auTimeZones.contains(input['time_zone'])) {
      throw const RanchFailure(FailureKind.validation);
    }
    if (id == null) {
      final membership = RanchMembership.fromJson(
        jsonDecode(
              (await client.accountRequest(
                'POST',
                '/ranches',
                body: input,
              )).body,
            )
            as Map<String, dynamic>,
      );
      await refreshIdentity();
      await selectRanch(membership.id);
    } else {
      final membership = ref
          .read(ranchMembershipsProvider)
          .firstWhere((r) => r.id == id);
      if (!membership.role.canEditRanch) {
        throw const RanchFailure(FailureKind.forbidden);
      }
      await client.request(
        'PUT',
        '/ranches/${Uri.encodeComponent(id)}',
        scope: RanchScope(userId: accountId, ranchId: id),
        body: input,
      );
      await refreshIdentity();
    }
  }

  Future<List<Map<String, dynamic>>> localities(
    String state,
    String query,
  ) async =>
      (jsonDecode(
                (await client.accountRequest(
                  'GET',
                  '/system/au-localities?state_code=$state&q=${Uri.encodeQueryComponent(query)}',
                )).body,
              )
              as List)
          .cast<Map<String, dynamic>>();

  Future<({bool configured, List<Map<String, dynamic>> suggestions})>
  addressAutocomplete(
    String query, {
    String country = 'au',
    String language = 'en',
    String? sessionToken,
  }) async {
    final params = <String, String>{
      'q': query.trim(),
      'country': country,
      'language': language,
      if (sessionToken != null && sessionToken.isNotEmpty)
        'session_token': sessionToken,
    };
    final uri = Uri(
      path: '/system/address-autocomplete',
      queryParameters: params,
    );
    final decoded =
        jsonDecode((await client.accountRequest('GET', uri.toString())).body)
            as Map<String, dynamic>;
    final list = (decoded['suggestions'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList(growable: false);
    return (configured: decoded['configured'] == true, suggestions: list);
  }

  Future<Map<String, dynamic>> addressDetails(
    String placeId, {
    String language = 'en',
    String? sessionToken,
  }) async {
    final params = <String, String>{
      'place_id': placeId,
      'language': language,
      if (sessionToken != null && sessionToken.isNotEmpty)
        'session_token': sessionToken,
    };
    final uri = Uri(path: '/system/address-details', queryParameters: params);
    return (jsonDecode(
              (await client.accountRequest('GET', uri.toString())).body,
            )
            as Map)
        .cast<String, dynamic>();
  }

  Future<void> deleteRanch(RanchScope scope) async {
    if (ref.read(activeRanchRoleProvider) != RanchRole.owner) {
      throw const RanchFailure(FailureKind.forbidden);
    }
    await client.request(
      'DELETE',
      '/ranches/${Uri.encodeComponent(scope.ranchId)}',
      scope: scope,
    );
    await refreshIdentity();
  }

  Future<List<Map<String, dynamic>>> members(RanchScope scope) async {
    _requireManager();
    return (jsonDecode(
              (await client.request(
                'GET',
                '/ranches/${Uri.encodeComponent(scope.ranchId)}/members',
                scope: scope,
              )).body,
            )
            as List)
        .cast<Map<String, dynamic>>();
  }

  RanchRole _requireManager() {
    final role = ref.read(activeRanchRoleProvider);
    if (role == null || !role.canManageMembers) {
      throw const RanchFailure(FailureKind.forbidden);
    }
    return role;
  }

  Future<void> inviteMember(
    RanchScope scope,
    String input,
    RanchRole role,
  ) async {
    if (!_requireManager().canManageRole(role)) {
      throw const RanchFailure(FailureKind.forbidden);
    }
    await client.request(
      'POST',
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/members',
      scope: scope,
      body: {
        'identifier': LoginIdentifier.parse(input).toJson(),
        'role': role.name,
      },
    );
  }

  Future<void> changeMember(
    RanchScope scope,
    Map<String, dynamic> member, {
    RanchRole? role,
  }) async {
    final own = _requireManager();
    if (!own.canManageRole(RanchRole.parse(member['role'] as String)) ||
        (role != null && !own.canManageRole(role))) {
      throw const RanchFailure(FailureKind.forbidden);
    }
    await client.request(
      role == null ? 'DELETE' : 'PATCH',
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/members/${Uri.encodeComponent(member['id'] as String)}',
      scope: scope,
      body: role == null ? null : {'role': role.name},
    );
  }

  Future<void> signOut({bool deleteAccount = false}) async {
    final id = accountId;
    if (ref.read(ranchAccountsLeavingProvider).contains(id)) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'ACCOUNT_DEPARTURE_IN_PROGRESS',
      );
    }
    final epoch = ++_authEpoch;
    ref.read(ranchAccountsLeavingProvider.notifier).state = {
      ...ref.read(ranchAccountsLeavingProvider),
      id,
    };
    void Function()? release;
    try {
      release = await ref.read(ranchAccountDepartureLeaseProvider)(id);
      await ref.read(ranchAccountDepartureGuardProvider)(id);
      if (epoch != _authEpoch ||
          ref.read(ranchAuthSessionProvider)?.userId != id) {
        throw const RanchFailure(
          FailureKind.unauthorized,
          code: 'ACCOUNT_CHANGED',
        );
      }
      if (deleteAccount) {
        await client.accountRequest(
          'DELETE',
          '/me',
          headers: {'X-Recent-Login-Token': recentLoginToken()},
        );
      } else if (ref.read(ranchCloudAuthorizedProvider)) {
        try {
          await client.accountRequest('DELETE', '/auth/sessions/current');
        } on RanchFailure catch (failure) {
          if (failure.kind != FailureKind.unauthorized &&
              failure.kind != FailureKind.network) {
            rethrow;
          }
        }
      }
      if (ref.read(ranchAuthSessionProvider)?.userId != id) {
        throw const RanchFailure(
          FailureKind.unauthorized,
          code: 'ACCOUNT_CHANGED',
        );
      }
      await _serializeSession(() async {
        if (epoch != _authEpoch) return;
        await store.delete(id);
        if (ref.read(ranchAuthSessionProvider)?.userId != id) return;
        await store.clearActiveAccount();
        ref.read(ranchAuthSessionProvider.notifier).state = null;
        ref.read(ranchUserProvider.notifier).state = null;
        ref.read(ranchMembershipsProvider.notifier).state = [];
        ref.read(activeRanchIdProvider.notifier).state = null;
      });
    } finally {
      release?.call();
      ref.read(ranchAccountsLeavingProvider.notifier).state = {
        ...ref.read(ranchAccountsLeavingProvider),
      }..remove(id);
    }
  }
}

final ranchIdentityControllerProvider = Provider<RanchIdentityController>(
  (ref) => RanchIdentityController(ref),
);
final ranchIdentityStartupProvider = FutureProvider<void>(
  (ref) => ref.read(ranchIdentityControllerProvider).restore(),
);
