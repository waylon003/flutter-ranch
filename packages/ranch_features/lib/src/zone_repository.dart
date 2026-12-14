import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'ranch_pages.dart';
import 'zone_geometry.dart';

const ranchNetworkSettingsChannel = MethodChannel(
  'moxton.ranch/network_settings',
);

/// 连通性来自公开 API 探测，独立于授权状态和 Wi-Fi 图标。
Future<bool> probeRanchInternet(CloudHttpClient client) async {
  try {
    await client
        .publicRequest('GET', '/system/app-version')
        .timeout(const Duration(seconds: 6));
    return true;
  } on RanchFailure catch (failure) {
    // 收到云端 HTTP 错误响应同样证明连接成功；版本发布配置不决定地图联网状态。
    return failure.kind != FailureKind.network &&
        failure.kind != FailureKind.redirect;
  } on Object {
    return false;
  }
}

final ranchInternetProvider = StreamProvider.autoDispose<bool>((ref) {
  final client = ref.watch(cloudHttpClientProvider);
  final controller = StreamController<bool>();
  var disposed = false, checking = false;
  Future<void> check() async {
    if (checking) return;
    checking = true;
    final online = await probeRanchInternet(client);
    if (!disposed) controller.add(online);
    checking = false;
  }

  unawaited(check());
  final timer = Timer.periodic(const Duration(seconds: 20), (_) => check());
  ref.onDispose(() {
    disposed = true;
    timer.cancel();
    unawaited(controller.close());
  });
  return controller.stream;
});

final ranchMapsConfiguredProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return false;
  }
  try {
    return await ranchNetworkSettingsChannel.invokeMethod<bool>(
          'mapsConfigured',
        ) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
});

class ZoneDraft {
  const ZoneDraft({
    required this.name,
    required this.vertices,
    required this.version,
    required this.boundaryEdited,
  });
  final String name;
  final List<ZoneVertex> vertices;
  final int? version;
  final bool boundaryEdited;
  Map<String, Object?> toJson() => {
    'name': name,
    'vertices': vertices.map((p) => p.toJson()).toList(),
    'version': version,
    'boundaryEdited': boundaryEdited,
  };
  factory ZoneDraft.fromJson(Map<String, dynamic> value) => ZoneDraft(
    name: value['name'] as String,
    vertices: (value['vertices'] as List)
        .map(
          (p) => ZoneVertex((p[0] as num).toDouble(), (p[1] as num).toDouble()),
        )
        .toList(),
    version: value['version'] as int?,
    boundaryEdited: value['boundaryEdited'] as bool,
  );
}

class RanchZoneRepository {
  RanchZoneRepository({
    required this.database,
    required this.client,
    required this.canManage,
    Future<bool> Function()? probe,
  }) : probe = probe ?? (() => probeRanchInternet(client));
  final RanchDatabase database;
  final CloudHttpClient client;
  final bool Function(RanchScope) canManage;
  final Future<bool> Function() probe;
  String _draftKey(String? zoneId) => 'map:draft:${zoneId ?? 'new'}';

  Future<ZoneDraft?> readDraft(RanchScope scope, String? zoneId) async {
    final value = await database.readCloudCache(scope, _draftKey(zoneId));
    return value is Map<String, dynamic> ? ZoneDraft.fromJson(value) : null;
  }

  Future<void> writeDraft(RanchScope scope, String? zoneId, ZoneDraft draft) =>
      database.putCloudCache(scope, _draftKey(zoneId), draft.toJson());
  Future<void> clearDraft(RanchScope scope, String? zoneId) =>
      (database.delete(database.contractCache)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.cacheKey.equals(_draftKey(zoneId)),
          ))
          .go();

  Future<void> refresh(RanchScope scope) async {
    final response = await client.request(
      'GET',
      '/ranches/${scope.ranchId}/zones',
      scope: scope,
    );
    final zones = (jsonDecode(response.body) as List)
        .cast<Map<String, dynamic>>();
    // 网络或解析错误不会清掉之前已保存的数据。
    await database.transaction(() async {
      final previous =
          await (database.select(database.localZones)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId),
              ))
              .get();
      final batches =
          await (database.select(database.localBatches)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId),
              ))
              .get();
      final devices =
          await (database.select(database.localDevices)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId),
              ))
              .get();
      final flocks =
          await (database.select(database.localFlocks)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId),
              ))
              .get();
      final referenced = {
        ...batches.map((b) => b.zoneId),
        ...devices.map((d) => d.zoneId),
        ...flocks.map((f) => f.zoneId),
      };
      final incoming = zones.map((z) => z['id']).toSet();
      for (final zone in zones) {
        await _cache(scope, zone);
      }
      for (final old in previous) {
        if (incoming.contains(old.zoneId) || referenced.contains(old.zoneId)) {
          continue;
        }
        await (database.delete(database.localZones)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.zoneId.equals(old.zoneId),
            ))
            .go();
      }
    });
  }

  Future<void> _cache(RanchScope scope, Map<String, dynamic> zone) async {
    if (zone['ranch_id'] != scope.ranchId) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'ZONE_SCOPE_MISMATCH',
      );
    }
    await database
        .into(database.localZones)
        .insertOnConflictUpdate(
          LocalZonesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            zoneId: zone['id'] as String,
            name: zone['name'] as String,
            boundaryGeoJson: Value(
              zone['boundary_geojson'] == null
                  ? null
                  : jsonEncode(zone['boundary_geojson']),
            ),
            version: zone['version'] as int,
            updatedAt: DateTime.parse(zone['updated_at'] as String),
          ),
        );
  }

  Future<void> save(RanchScope scope, String? zoneId, ZoneDraft draft) async {
    // 先持久化草稿，再进行任何可能失败的网络或授权操作。
    await writeDraft(scope, zoneId, draft);
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    if (draft.name.trim().isEmpty || draft.name.trim().length > 100) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'ZONE_NAME_INVALID',
      );
    }
    final boundary = draft.vertices.isEmpty
        ? null
        : ZoneGeometry.polygon(draft.vertices);
    if (!await probe()) {
      throw const RanchFailure(FailureKind.network, code: 'ZONE_OFFLINE');
    }
    // 探测期间账号或角色可能变化，发请求前重新校验。
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    final body = <String, Object?>{
      'name': draft.name.trim(),
      if (zoneId == null || draft.boundaryEdited) 'boundary_geojson': boundary,
      if (zoneId != null) 'version': draft.version,
    };
    final response = await client.request(
      zoneId == null ? 'POST' : 'PATCH',
      '/ranches/${scope.ranchId}/zones${zoneId == null ? '' : '/$zoneId'}',
      scope: scope,
      body: body,
    );
    await _cache(scope, jsonDecode(response.body) as Map<String, dynamic>);
    await clearDraft(scope, zoneId);
  }

  Future<void> deleteZone(RanchScope scope, String zoneId) async {
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    if (!await probe()) {
      throw const RanchFailure(FailureKind.network, code: 'ZONE_OFFLINE');
    }
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    await client.request(
      'DELETE',
      '/ranches/${scope.ranchId}/zones/$zoneId',
      scope: scope,
    );
    // 同步服务端列表时按既有规则保留仍被本机历史批次引用的缓存。
    await refresh(scope);
    await clearDraft(scope, zoneId);
  }
}

final ranchZoneRepositoryProvider = Provider<RanchZoneRepository>(
  (ref) => RanchZoneRepository(
    database: ref.watch(ranchDatabaseProvider),
    client: ref.watch(cloudHttpClientProvider),
    canManage: (scope) =>
        ref.read(ranchAuthSessionProvider)?.userId == scope.userId &&
        ref.read(ranchCloudAuthorizedProvider) &&
        ref
            .read(ranchMembershipsProvider)
            .any((r) => r.id == scope.ranchId && r.role.canManageDevices),
  ),
);
