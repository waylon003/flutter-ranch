import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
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

enum ZoneRefreshIssue {
  network('mapNetworkError'),
  unauthorized('failureAuth'),
  forbidden('mapForbidden'),
  server('mapServerError'),
  parse('mapInvalidData'),
  storage('mapStorageError'),
  unknown('failureGeneric');

  const ZoneRefreshIssue(this.messageKey);
  final String messageKey;
  static ZoneRefreshIssue classify(Object error) => switch (error) {
    RanchFailure(kind: FailureKind.network) || TimeoutException() => network,
    RanchFailure(kind: FailureKind.unauthorized) => unauthorized,
    RanchFailure(kind: FailureKind.forbidden) => forbidden,
    RanchFailure(kind: FailureKind.server) => server,
    FormatException() || TypeError() => parse,
    _ => unknown,
  };
}

ZoneRefreshIssue _reportZoneFailure(
  String stage,
  Object error, {
  bool local = false,
}) {
  final issue = local
      ? ZoneRefreshIssue.storage
      : ZoneRefreshIssue.classify(error);
  // Release 也记录阶段与固定错误码，不输出响应体、ID、令牌或原始异常。
  debugPrint(
    jsonEncode({'event': 'map_refresh', 'stage': stage, 'code': issue.name}),
  );
  return issue;
}

Future<T> _zoneStorage<T>(String stage, Future<T> Function() action) async {
  try {
    return await action();
  } catch (error) {
    if (error is RanchFailure) rethrow;
    throw _reportZoneFailure(stage, error, local: true);
  }
}

/// 首刷、重连、定时和手动刷新共享结果。依赖布尔授权状态，正常令牌轮换不重启请求。
final ranchHomeZoneRefreshProvider = FutureProvider.autoDispose
    .family<ZoneMapSummary?, RanchScope>((ref, scope) async {
      final startup = ref.watch(ranchIdentityStartupProvider);
      if (!startup.hasValue || ref.watch(activeRanchScopeProvider) != scope) {
        return null;
      }
      if (!ref.watch(ranchCloudAuthorizedProvider)) {
        throw _reportZoneFailure(
          'identity',
          const RanchFailure(FailureKind.unauthorized),
        );
      }
      final online = ref.watch(
        ranchInternetProvider.select((s) => s.valueOrNull),
      );
      if (online != true) return null;
      ref.watch(ranchZoneMapRefreshProvider(scope));
      return ref.watch(ranchZoneRepositoryProvider).refreshAll(scope);
    });

class ZoneMapFlockSummary {
  const ZoneMapFlockSummary({
    required this.id,
    required this.name,
    this.quantity,
    this.dsePerHead,
    required this.inWithholding,
    this.withholdingUntil,
  });
  final String id, name;
  final int? quantity;
  final double? dsePerHead;
  final bool inWithholding;
  final DateTime? withholdingUntil;
  factory ZoneMapFlockSummary.fromJson(Map<String, dynamic> json) =>
      ZoneMapFlockSummary(
        id: json['id'] as String,
        name: json['name'] as String,
        quantity: (json['quantity'] as num?)?.toInt(),
        dsePerHead: (json['dse_per_head'] as num?)?.toDouble(),
        inWithholding: json['in_withholding'] as bool,
        withholdingUntil: json['withholding_until'] == null
            ? null
            : DateTime.parse(json['withholding_until'] as String),
      );
}

class ZoneMapZoneSummary {
  const ZoneMapZoneSummary({
    required this.id,
    required this.name,
    this.areaHa,
    required this.totalHead,
    required this.totalDse,
    this.dsePerHa,
    this.targetDsePerHa,
    this.lastGrazedAt,
    this.zoneWithholdingUntil,
    required this.flocks,
  });
  final String id, name;
  final double? areaHa, dsePerHa, targetDsePerHa;
  final DateTime? lastGrazedAt, zoneWithholdingUntil;
  final int totalHead;
  final double totalDse;
  final List<ZoneMapFlockSummary> flocks;
  factory ZoneMapZoneSummary.fromJson(Map<String, dynamic> json) =>
      ZoneMapZoneSummary(
        id: json['id'] as String,
        name: json['name'] as String,
        areaHa: (json['area_ha'] as num?)?.toDouble(),
        totalHead: (json['total_head'] as num).toInt(),
        totalDse: (json['total_dse'] as num).toDouble(),
        dsePerHa: (json['dse_per_ha'] as num?)?.toDouble(),
        targetDsePerHa: (json['target_dse_per_ha'] as num?)?.toDouble(),
        lastGrazedAt: json['last_grazed_at'] == null
            ? null
            : DateTime.parse(json['last_grazed_at'] as String),
        zoneWithholdingUntil: json['zone_withholding_until'] == null
            ? null
            : DateTime.parse(json['zone_withholding_until'] as String),
        flocks: (json['flocks'] as List)
            .map(
              (v) => ZoneMapFlockSummary.fromJson(
                (v as Map).cast<String, dynamic>(),
              ),
            )
            .toList(growable: false),
      );
}

class ZoneMapDeviceSummary {
  const ZoneMapDeviceSummary({
    required this.id,
    required this.name,
    required this.productType,
    required this.status,
    this.zoneId,
    required this.online,
  });
  final String id, name, productType, status;
  final String? zoneId;
  final bool online;
  factory ZoneMapDeviceSummary.fromJson(Map<String, dynamic> json) =>
      ZoneMapDeviceSummary(
        id: json['id'] as String,
        name: json['name'] as String,
        productType: json['product_type'] as String,
        status: json['status'] as String,
        zoneId: json['zone_id'] as String?,
        online: json['online'] as bool,
      );
}

class ZoneMapTransferSummary {
  const ZoneMapTransferSummary({
    required this.id,
    this.fromZoneId,
    required this.toZoneId,
    required this.flockId,
    required this.flockName,
    required this.headcountDelta,
    required this.sourceRefType,
    this.sourceRefId,
    this.sourceRefKey,
    required this.eventDate,
    required this.createdAt,
  });
  final String id, toZoneId, flockId, flockName, sourceRefType;
  final String? fromZoneId, sourceRefId, sourceRefKey;
  final int headcountDelta;
  final DateTime eventDate, createdAt;
  factory ZoneMapTransferSummary.fromJson(Map<String, dynamic> json) =>
      ZoneMapTransferSummary(
        id: json['id'] as String,
        fromZoneId: json['from_zone_id'] as String?,
        toZoneId: json['to_zone_id'] as String,
        flockId: json['flock_id'] as String,
        flockName: json['flock_name'] as String,
        headcountDelta: (json['headcount_delta'] as num).toInt(),
        sourceRefType: json['source_ref_type'] as String,
        sourceRefId: json['source_ref_id'] as String?,
        sourceRefKey: json['source_ref_key'] as String?,
        eventDate: DateTime.parse(json['event_date'] as String),
        createdAt: DateTime.parse(json['created_at'] as String),
      );
}

enum MapPinType {
  hazard('HAZARD'),
  exclusion('EXCLUSION'),
  gate('GATE'),
  water('WATER');

  const MapPinType(this.code);
  final String code;
  bool get safety => this == hazard || this == exclusion;
}

class ZoneMapPin {
  ZoneMapPin.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      type = MapPinType.values.singleWhere((t) => t.code == json['pin_type']),
      name = json['name'] as String,
      notes = json['notes'] as String,
      status = json['status'] as String,
      lat = (json['lat'] as num).toDouble(),
      lng = (json['lng'] as num).toDouble(),
      _fields = Map.unmodifiable(json);
  final String id, name, notes, status;
  final MapPinType type;
  final double lat, lng;
  final Map<String, dynamic> _fields;
  Map<String, dynamic> toJson() => _fields;
  bool visible({required bool facilities, bool route = false}) =>
      status == 'ACTIVE' && (type.safety || facilities || route);
}

class PendingTransferTask {
  PendingTransferTask.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      flockId = json['flock_id'] as String,
      toZoneId = json['to_zone_id'] as String,
      _fields = Map.unmodifiable(json);
  final String id, flockId, toZoneId;
  final Map<String, dynamic> _fields;
  Map<String, dynamic> toJson() => _fields;
}

class ZoneMapSummary {
  const ZoneMapSummary({
    required this.zones,
    required this.devices,
    required this.recentTransfers,
    this.pins = const [],
    this.pendingTransferTasks = const [],
  });
  final List<ZoneMapZoneSummary> zones;
  final List<ZoneMapDeviceSummary> devices;
  final List<ZoneMapTransferSummary> recentTransfers;
  final List<ZoneMapPin> pins;
  final List<PendingTransferTask> pendingTransferTasks;
  factory ZoneMapSummary.fromJson(Map<String, dynamic> json) => ZoneMapSummary(
    pins: (json['pins'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(ZoneMapPin.fromJson)
        .toList(),
    pendingTransferTasks: (json['pending_transfer_tasks'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(PendingTransferTask.fromJson)
        .toList(),
    zones: (json['zones'] as List)
        .map(
          (v) =>
              ZoneMapZoneSummary.fromJson((v as Map).cast<String, dynamic>()),
        )
        .toList(growable: false),
    devices: (json['devices'] as List)
        .map(
          (v) =>
              ZoneMapDeviceSummary.fromJson((v as Map).cast<String, dynamic>()),
        )
        .toList(growable: false),
    recentTransfers: (json['recent_transfers'] as List)
        .map(
          (v) => ZoneMapTransferSummary.fromJson(
            (v as Map).cast<String, dynamic>(),
          ),
        )
        .toList(growable: false),
  );
  Map<String, Object?> toJson() => {
    'pins': pins.map((p) => p.toJson()).toList(),
    'pending_transfer_tasks': pendingTransferTasks
        .map((t) => t.toJson())
        .toList(),
    'zones': zones
        .map(
          (z) => {
            'id': z.id,
            'name': z.name,
            'area_ha': z.areaHa,
            'total_head': z.totalHead,
            'total_dse': z.totalDse,
            'dse_per_ha': z.dsePerHa,
            'target_dse_per_ha': z.targetDsePerHa,
            'last_grazed_at': z.lastGrazedAt?.toIso8601String().substring(
              0,
              10,
            ),
            'zone_withholding_until': z.zoneWithholdingUntil
                ?.toIso8601String()
                .substring(0, 10),
            'flocks': z.flocks
                .map(
                  (f) => {
                    'id': f.id,
                    'name': f.name,
                    'quantity': f.quantity,
                    'dse_per_head': f.dsePerHead,
                    'in_withholding': f.inWithholding,
                    'withholding_until': f.withholdingUntil
                        ?.toIso8601String()
                        .substring(0, 10),
                  },
                )
                .toList(),
          },
        )
        .toList(),
    'devices': devices
        .map(
          (d) => {
            'id': d.id,
            'name': d.name,
            'product_type': d.productType,
            'status': d.status,
            'zone_id': d.zoneId,
            'online': d.online,
          },
        )
        .toList(),
    'recent_transfers': recentTransfers
        .map(
          (t) => {
            'id': t.id,
            'from_zone_id': t.fromZoneId,
            'to_zone_id': t.toZoneId,
            'flock_id': t.flockId,
            'flock_name': t.flockName,
            'headcount_delta': t.headcountDelta,
            'source_ref_type': t.sourceRefType,
            'source_ref_id': t.sourceRefId,
            'source_ref_key': t.sourceRefKey,
            'event_date': t.eventDate.toIso8601String().substring(0, 10),
            'created_at': t.createdAt.toIso8601String(),
          },
        )
        .toList(),
  };
}

final ranchZoneListRefreshProvider = Provider.autoDispose
    .family<Future<void> Function(), RanchScope>((ref, scope) {
      return () async {
        if (ref.read(ranchInternetProvider).valueOrNull != true) {
          ref.invalidate(ranchInternetProvider);
        }
        try {
          ref.invalidate(ranchHomeZoneRefreshProvider(scope));
          await ref.read(ranchHomeZoneRefreshProvider(scope).future);
        } on ZoneRefreshIssue {
          // 错误由首页与地图共同监听，后续任一轮成功都会清除。
        }
      };
    });

class ZoneMapContext {
  const ZoneMapContext({
    this.zoneEnterpriseIds = const {},
    this.zoneLandUses = const {},
    this.enterpriseCategories = const {},
  });

  final Map<String, String> zoneEnterpriseIds;
  final Map<String, String> zoneLandUses;
  final Map<String, String> enterpriseCategories;
}

final ranchZoneMapContextProvider = FutureProvider.autoDispose
    .family<ZoneMapContext, RanchScope>((ref, scope) {
      final refresh = ref.watch(ranchHomeZoneRefreshProvider(scope));
      final repo = ref.watch(ranchZoneRepositoryProvider);
      return refresh.asData?.value != null
          ? repo.loadMapContext(scope)
          : repo.readCachedMapContext(scope);
    });

// 订阅同一份快照，离线写入和后台同步回执均可立即反映在首页、全屏地图。
final _mapCacheChanges = StreamProvider.autoDispose.family<String?, RanchScope>(
  (ref, scope) {
    final db = ref.watch(ranchZoneRepositoryProvider).database;
    return (db.select(db.contractCache)..where(
          (r) =>
              r.accountId.equals(scope.userId) &
              r.ranchId.equals(scope.ranchId) &
              r.cacheKey.equals(RanchZoneRepository._mapSummaryKey(scope)),
        ))
        .watchSingleOrNull()
        .map((row) => row?.json)
        .distinct();
  },
);

final ranchZoneMapSummaryProvider = FutureProvider.autoDispose
    .family<ZoneMapSummary?, RanchScope>((ref, scope) async {
      ref.watch(ranchHomeZoneRefreshProvider(scope));
      ref.watch(_mapCacheChanges(scope));
      return ref.watch(ranchZoneRepositoryProvider).readCachedMapSummary(scope);
    });

// 定时器只发布刷新信号，不独立取数或吞掉异常。
final ranchZoneMapRefreshProvider = StreamProvider.autoDispose
    .family<int, RanchScope>((ref, scope) {
      final controller = StreamController<int>();
      var tick = 0;
      Future<void> refresh() async {
        if (!controller.isClosed &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          controller.add(++tick);
        }
      }

      final observer = _ZoneLifecycleObserver(refresh);
      WidgetsBinding.instance.addObserver(observer);
      final timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => refresh(),
      );
      ref.onDispose(() {
        timer.cancel();
        WidgetsBinding.instance.removeObserver(observer);
        unawaited(controller.close());
      });
      return controller.stream;
    });

class _ZoneLifecycleObserver extends WidgetsBindingObserver {
  _ZoneLifecycleObserver(this.onResume);
  final Future<void> Function() onResume;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(onResume());
  }
}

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
  Future<void> clearDraft(
    RanchScope scope,
    String? zoneId, {
    ZoneDraft? ifUnchanged,
  }) {
    final delete = database.delete(database.contractCache)
      ..where(
        (r) =>
            r.accountId.equals(scope.userId) &
            r.ranchId.equals(scope.ranchId) &
            r.cacheKey.equals(_draftKey(zoneId)),
      );
    if (ifUnchanged != null) {
      delete.where((r) => r.json.equals(jsonEncode(ifUnchanged.toJson())));
    }
    return delete.go();
  }

  Future<Map<String, int>> _versions(RanchScope scope) async {
    final z = database.localZones;
    final query = database.selectOnly(z)
      ..addColumns([z.zoneId, z.version])
      ..where(
        z.accountId.equals(scope.userId) & z.ranchId.equals(scope.ranchId),
      );
    return {
      for (final row in await query.get())
        row.read(z.zoneId)!: row.read(z.version)!,
    };
  }

  final _inFlight = <RanchScope, Future<ZoneMapSummary>>{};

  Future<ZoneMapSummary> refreshAll(RanchScope scope) => _inFlight.putIfAbsent(
    scope,
    () => _refreshAll(scope).whenComplete(() {
      _inFlight.remove(scope);
    }),
  );

  Future<ZoneMapSummary> _refreshAll(RanchScope scope) async {
    var stage = 'zones';
    try {
      await refresh(scope);
      stage = 'map-summary';
      return await refreshMapSummary(scope);
    } on ZoneRefreshIssue {
      rethrow;
    } catch (error) {
      throw _reportZoneFailure(stage, error);
    }
  }

  Future<void> refresh(RanchScope scope) async {
    // 只对发出请求时就存在、且等待期间未变化的分区执行缺项删除。
    final before = await _zoneStorage('zones.read', () => _versions(scope));
    final response = await client
        .request('GET', '/ranches/${scope.ranchId}/zones', scope: scope)
        .timeout(const Duration(seconds: 45));
    final zones = (jsonDecode(utf8.decode(response.bodyBytes)) as List)
        .cast<Map<String, dynamic>>();
    // 在写事务外完整校验，防止将缺字段、错误类型或时间格式归为存储故障。
    final rows = <String, LocalZonesCompanion>{};
    final zoneMeta = <String, String>{};
    for (final zone in zones) {
      final row = _zoneRow(scope, zone);
      final id = row.zoneId.value;
      rows[id] = row;
      if (zone['land_use'] != null && zone['land_use'] is! String) {
        throw const FormatException();
      }
      final enterpriseId = zone['enterprise_id'] as String?;
      if (enterpriseId != null && enterpriseId.isNotEmpty) {
        zoneMeta[id] = enterpriseId;
      }
    }
    // 网络或解析错误不会清掉之前已保存的数据。
    await _zoneStorage(
      'zones.write',
      () => database.transaction(() async {
        final current = await _versions(scope);
        final landUses = await _readLandUses(scope);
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

        for (final zone in zones) {
          final id = zone['id'] as String;
          // 先前的列表不能恢复已由其他操作删除的分区。
          if (before.containsKey(id) && !current.containsKey(id)) continue;
          if ((current[id] ?? -1) > (zone['version'] as int)) continue;
          await _cache(rows[id]!);
          _setLandUse(landUses, zone);
        }
        for (final id in before.keys) {
          if (before[id] != current[id] ||
              rows.containsKey(id) ||
              referenced.contains(id)) {
            continue;
          }
          landUses.remove(id);
          await (database.delete(database.localZones)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId) &
                    r.zoneId.equals(id),
              ))
              .go();
        }
        await database.putCloudCache(scope, _zoneMetaKey(scope), zoneMeta);
        await database.putCloudCache(scope, _landUseKey, landUses);
      }),
    );
  }

  // LocalZone 没有用途列，按账号和牧场将用途与分区轮廓在同一事务内保存。
  static const _landUseKey = 'zone-land-use';

  Future<Map<String, String>> _readLandUses(RanchScope scope) async {
    try {
      final raw = await database.readCloudCache(scope, _landUseKey);
      return raw is Map ? Map<String, String>.from(raw) : {};
    } catch (error) {
      if (error is! FormatException && error is! TypeError) rethrow;
      // 可重建的用途缓存不应永久阻断整批分区更新。待同步记录和草稿独立保存。
      _reportZoneFailure('land-use.cache', error, local: true);
      return {};
    }
  }

  void _setLandUse(Map<String, String> landUses, Map<String, dynamic> zone) {
    final id = zone['id'] as String;
    final code = (zone['land_use'] as String?)?.trim().toUpperCase();
    if (code == null || code.isEmpty) {
      landUses.remove(id);
    } else {
      landUses[id] = code;
    }
  }

  Future<void> _cacheMutation(
    RanchScope scope,
    Map<String, dynamic> zone, {
    ZoneDraft? savedDraft,
    String? draftZoneId,
  }) => database.transaction(() async {
    await _cache(_zoneRow(scope, zone));
    if (savedDraft != null) {
      await clearDraft(scope, draftZoneId, ifUnchanged: savedDraft);
    }
    if (!zone.containsKey('land_use')) return;
    final versions = await _versions(scope);
    if (versions[zone['id']] != zone['version']) return;
    final landUses = await _readLandUses(scope);
    _setLandUse(landUses, zone);
    await database.putCloudCache(scope, _landUseKey, landUses);
  });

  static String _mapSummaryKey(RanchScope scope) =>
      'zone-map-summary:${scope.ranchId}';
  static String _zoneMetaKey(RanchScope scope) =>
      'zone-enterprise-meta:${scope.ranchId}';
  static String _mapEnterprisesKey(RanchScope scope) =>
      'zone-map-enterprises:${scope.ranchId}';
  Future<ZoneMapContext> readCachedMapContext(RanchScope scope) =>
      _mapContext(scope, online: false);
  Future<ZoneMapContext> loadMapContext(RanchScope scope) =>
      _mapContext(scope, online: true);
  Future<ZoneMapContext> _mapContext(
    RanchScope scope, {
    required bool online,
  }) async {
    final zoneMetaRaw = await database.readCloudCache(
      scope,
      _zoneMetaKey(scope),
    );
    final zoneEnterpriseIds = <String, String>{};
    if (zoneMetaRaw is Map) {
      for (final entry in zoneMetaRaw.entries) {
        if (entry.key is String &&
            entry.value is String &&
            (entry.value as String).isNotEmpty) {
          zoneEnterpriseIds[entry.key as String] = entry.value as String;
        }
      }
    }

    List<Map<String, dynamic>>? enterprises;
    if (online) {
      try {
        final res = await client.request(
          'GET',
          '/ranches/${scope.ranchId}/enterprises',
          scope: scope,
        );
        final parsed = (jsonDecode(res.body) as List)
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList(growable: false);
        enterprises = parsed;
        await database.putCloudCache(scope, _mapEnterprisesKey(scope), parsed);
      } on Object catch (error) {
        _reportZoneFailure('enterprises', error);
      }
    }
    if (enterprises == null) {
      final cached = await database.readCloudCache(
        scope,
        _mapEnterprisesKey(scope),
      );
      if (cached is List) {
        enterprises = cached
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList(growable: false);
      }
    }

    final enterpriseCategories = <String, String>{};
    for (final enterprise in enterprises ?? const <Map<String, dynamic>>[]) {
      final id = enterprise['id'] as String?;
      final category = enterprise['category'] as String?;
      if (id != null && category != null && category.isNotEmpty) {
        enterpriseCategories[id] = category;
      }
    }

    return ZoneMapContext(
      zoneEnterpriseIds: zoneEnterpriseIds,
      zoneLandUses: await _readLandUses(scope),
      enterpriseCategories: enterpriseCategories,
    );
  }

  Future<ZoneMapSummary?> readCachedMapSummary(RanchScope scope) async {
    try {
      final cached = await database.readCloudCache(
        scope,
        _mapSummaryKey(scope),
      );
      if (cached == null) return null;
      return ZoneMapSummary.fromJson(cached as Map<String, dynamic>);
    } catch (error) {
      _reportZoneFailure('map-summary.cache', error, local: true);
      return null;
    }
  }

  Future<ZoneMapSummary> loadMapSummary(RanchScope scope) async {
    try {
      return await refreshMapSummary(scope);
    } on Object {
      final cached = await readCachedMapSummary(scope);
      if (cached != null) return cached;
      rethrow;
    }
  }

  // 读写快照与待提交点位共用事务，杜绝刷新覆盖仍在队列中的现场操作。
  Future<void> mergeQueuedPins(
    RanchScope scope, {
    Map<String, dynamic>? snapshot,
    String? replaceId,
    Map<String, dynamic>? confirmed,
  }) async {
    final data =
        snapshot ??
        (await database.readCloudCache(scope, _mapSummaryKey(scope)))
            as Map<String, dynamic>? ??
        <String, dynamic>{
          'zones': [],
          'devices': [],
          'recent_transfers': [],
          'pending_transfer_tasks': [],
        };
    final pins = <String, Map<String, dynamic>>{
      for (final pin
          in (data['pins'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (pin['id'] != replaceId) pin['id'] as String: pin,
      if (confirmed != null && confirmed['status'] == 'ACTIVE')
        confirmed['id'] as String: confirmed,
    };
    final resolved = <String>{};
    for (final row in await database.pendingFieldMutations(scope)) {
      if (row.kind != 'map_pin') continue;
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      if (payload['status'] == 'RESOLVED') {
        resolved.add(row.targetId);
      } else {
        pins[row.targetId] = {
          ...payload,
          'id': row.targetId,
          'ranch_id': scope.ranchId,
          'status': 'ACTIVE',
        };
      }
    }
    pins.removeWhere((id, _) => resolved.contains(id));
    data['pins'] = pins.values.toList();
    await database.putCloudCache(scope, _mapSummaryKey(scope), data);
  }

  final _summaryRequests = <RanchScope, int>{};

  Future<ZoneMapSummary> refreshMapSummary(RanchScope scope) async {
    final sequence = _summaryRequests.update(
      scope,
      (n) => n + 1,
      ifAbsent: () => 1,
    );
    final response = await client
        .request(
          'GET',
          '/ranches/${scope.ranchId}/zones/map-summary',
          scope: scope,
        )
        .timeout(const Duration(seconds: 45));
    final json =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final summary = ZoneMapSummary.fromJson(json);
    if (summary.pins.any((p) => p.toJson()['ranch_id'] != scope.ranchId)) {
      throw const FormatException('Unexpected pin scope');
    }
    return _zoneStorage(
      'map-summary.write',
      () => database.transaction(() async {
        if (sequence == _summaryRequests[scope]) {
          await mergeQueuedPins(scope, snapshot: json);
        }
        return await readCachedMapSummary(scope) ?? summary;
      }),
    );
  }

  LocalZonesCompanion _zoneRow(RanchScope scope, Map<String, dynamic> zone) {
    if (zone['ranch_id'] != scope.ranchId) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'ZONE_SCOPE_MISMATCH',
      );
    }
    final version = zone['version'] as int;
    return LocalZonesCompanion.insert(
      accountId: scope.userId,
      ranchId: scope.ranchId,
      zoneId: zone['id'] as String,
      name: zone['name'] as String,
      boundaryGeoJson: Value(
        zone['boundary_geojson'] == null
            ? null
            : jsonEncode(zone['boundary_geojson']),
      ),
      version: version,
      updatedAt: DateTime.parse(zone['updated_at'] as String),
    );
  }

  Future<void> _cache(LocalZonesCompanion row) async {
    final version = row.version.value;
    // 列表、改名和边界保存可能乱序返回，写入时原子比较服务端版本。
    await database
        .into(database.localZones)
        .insert(
          row,
          onConflict: DoUpdate(
            (_) => row,
            where: (old) => old.version.isSmallerThanValue(version),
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
    await _cacheMutation(
      scope,
      jsonDecode(response.body) as Map<String, dynamic>,
      savedDraft: draft,
      draftZoneId: zoneId,
    );
  }

  Future<void> createZoneByName(RanchScope scope, String name) async {
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 100) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'ZONE_NAME_INVALID',
      );
    }
    if (!await probe()) {
      throw const RanchFailure(FailureKind.network, code: 'ZONE_OFFLINE');
    }
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    final response = await client.request(
      'POST',
      '/ranches/${scope.ranchId}/zones',
      scope: scope,
      body: {'name': trimmed, 'boundary_geojson': null},
    );
    await _cacheMutation(
      scope,
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  /// 仅更新云端分区名称，不覆盖或清除本机尚未提交的地图边界草稿。
  Future<void> renameZone(RanchScope scope, LocalZone zone, String name) async {
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 100) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'ZONE_NAME_INVALID',
      );
    }
    if (!await probe()) {
      throw const RanchFailure(FailureKind.network, code: 'ZONE_OFFLINE');
    }
    if (!canManage(scope)) throw const RanchFailure(FailureKind.forbidden);
    final response = await client.request(
      'PATCH',
      '/ranches/${scope.ranchId}/zones/${zone.zoneId}',
      scope: scope,
      body: {'name': trimmed, 'version': zone.version},
    );
    await _cacheMutation(
      scope,
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  Future<({int devices, int batches, int flocks})> zoneReferences(
    RanchScope scope,
    String zoneId,
  ) async {
    final devices =
        await (database.select(database.localDevices)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.zoneId.equals(zoneId),
            ))
            .get();
    final batches =
        await (database.select(database.localBatches)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.zoneId.equals(zoneId),
            ))
            .get();
    final flocks =
        await (database.select(database.localFlocks)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.zoneId.equals(zoneId),
            ))
            .get();
    return (
      devices: devices.length,
      batches: batches.length,
      flocks: flocks.length,
    );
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

/// 按本机个人排序偏好排列分区，未记录的新分区保持服务端顺序排在末尾。
List<LocalZone> orderLocalZones(List<LocalZone> zones, List<String> order) {
  if (order.isEmpty) return zones;
  final remaining = {for (final zone in zones) zone.zoneId: zone};
  return [for (final id in order) ?remaining.remove(id), ...remaining.values];
}

/// 分区个人排序偏好，按账号和牧场独立存储，不影响其他成员。
class RanchZoneOrderController extends StateNotifier<List<String>> {
  RanchZoneOrderController(this._store, this.scope) : super(const []) {
    unawaited(_restore());
  }

  final RanchSecureTokenStore _store;
  final RanchScope scope;
  Future<void> _writes = Future<void>.value();
  var _dirty = false;

  String get _key => 'home.zones.v1.${scope.ranchId}';

  Future<void> _restore() async {
    try {
      final value = await _store.readCachedJson(scope.userId, _key);
      if (mounted && !_dirty && value is List) {
        state = value.whereType<String>().toSet().toList(growable: false);
      }
    } on Object {
      // 无安全存储或首次进入时沿用默认顺序。
    }
  }

  Future<void> saveOrder(List<String> order) async {
    _dirty = true;
    final previous = state;
    final next = order.toSet().toList(growable: false);
    state = next;
    final write = _writes
        .catchError((Object _) {})
        .then((_) => _store.cacheJson(scope.userId, _key, next));
    _writes = write;
    try {
      await write;
    } on Object {
      if (mounted && identical(_writes, write)) state = previous;
      rethrow;
    }
  }
}

final ranchZoneOrderProvider = StateNotifierProvider.autoDispose
    .family<RanchZoneOrderController, List<String>, RanchScope>(
      (ref, scope) => RanchZoneOrderController(
        ref.watch(ranchSecureTokenStoreProvider),
        scope,
      ),
    );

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
