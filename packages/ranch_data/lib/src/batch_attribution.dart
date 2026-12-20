import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';

import 'cloud_store.dart';
import 'ranch_database.dart';

class BatchOptions {
  BatchOptions(List<Map> groups, List<Map> areas) {
    for (final z in areas) {
      zones[z['id'] as String] = z['name'] as String;
    }
    for (final f in groups) {
      final id = f['id'] as String;
      names[id] = f['name'] as String;
      final zone = f['zone_id'] as String?;
      if (f['status'] != 'active' || zone != null && !zones.containsKey(zone)) {
        continue;
      }
      flocks[id] = names[id]!;
      if (zone != null) flockZones[id] = zone;
    }
  }
  final zones = <String, String>{};
  final names = <String, String>{};
  final flocks = <String, String>{};
  final flockZones = <String, String>{};
  bool get isEmpty => flocks.isEmpty && zones.isEmpty;
}

Future<({List<Map<String, dynamic>> flocks, List<Map<String, dynamic>> zones})>
fetchBatchOptions(
  CloudHttpClient client,
  RanchScope scope, {
  bool Function()? isAuthorized,
}) async {
  Future<List<Map<String, dynamic>>> fetch(String path) async {
    if (isAuthorized != null && !isAuthorized()) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'PERMISSION_REVOKED',
      );
    }
    final response = await client.request(
      'GET',
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/$path',
      scope: scope,
    );
    if (isAuthorized != null && !isAuthorized()) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'PERMISSION_REVOKED',
      );
    }
    final rows = (jsonDecode(response.body) as List)
        .cast<Map<String, dynamic>>();
    for (final row in rows) {
      if (row.containsKey('ranch_id') && row['ranch_id'] != scope.ranchId) {
        throw const RanchFailure(
          FailureKind.forbidden,
          code: 'CLOUD_SCOPE_MISMATCH',
        );
      }
    }
    return rows;
  }

  return (flocks: await fetch('flocks'), zones: await fetch('zones'));
}

/// null 表示尚未检查选项。待选与已跳过必须分开，即使两者均没有关联 ID。
class BatchDecision {
  const BatchDecision({this.ready, this.flockId, this.zoneId, this.error});
  final bool? ready;
  final String? flockId, zoneId, error;
  bool get conflict => error == 'BATCH_CONTEXT_CONFLICT';
  Map<String, dynamic> get references => flockId == null && zoneId == null
      ? {}
      : {'flock_id': flockId, 'zone_id': zoneId};
}

String _key(String sn, int id) => 'batch-choice:$sn:$id';

extension BatchAttribution on RanchDatabase {
  Future<BatchOptions> batchOptions(RanchScope scope) async {
    final groups = await readCloudCache(scope, 'cloud:flocks');
    final areas = await readCloudCache(scope, 'cloud:zones');
    final zones = areas is List
        ? areas.cast<Map>()
        : [
            for (final z
                in await (select(localZones)..where(
                      (z) =>
                          z.accountId.equals(scope.userId) &
                          z.ranchId.equals(scope.ranchId),
                    ))
                    .get())
              {'id': z.zoneId, 'name': z.name},
          ];
    return BatchOptions(groups is List ? groups.cast<Map>() : [], zones);
  }

  Stream<BatchOptions> watchBatchOptions(RanchScope scope) => customSelect(
    'SELECT 1',
    readsFrom: {contractCache, localZones},
  ).watch().asyncMap((_) => batchOptions(scope));

  Stream<BatchDecision> watchBatchDecision(
    RanchScope scope,
    String sn,
    int id,
  ) =>
      (select(contractCache)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.cacheKey.equals(_key(sn, id)),
          ))
          .watchSingleOrNull()
          .map(
            (row) => _decodeDecision(row == null ? null : jsonDecode(row.json)),
          );

  Future<BatchDecision> batchDecision(
    RanchScope scope,
    String sn,
    int id,
  ) async {
    final data = await readCloudCache(scope, _key(sn, id));
    return _decodeDecision(data);
  }

  BatchDecision _decodeDecision(Object? data) {
    if (data is! Map) return const BatchDecision();
    return BatchDecision(
      ready: data['ready'] as bool,
      flockId: data['flock_id'] as String?,
      zoneId: data['zone_id'] as String?,
      error: data['error'] as String?,
    );
  }

  // 同一事务决定是否展示选择器或放行空牧场，避免后台在弹窗期间越过待选状态。
  Future<BatchDecision> prepareBatch(
    RanchScope scope,
    String sn,
    int id, {
    required bool empty,
  }) => transaction(() async {
    final decision = await batchDecision(scope, sn, id);
    if (decision.ready != null) return decision;
    final batch = await sourceBatch(scope, sn, id);
    if (batch == null || batch.cloudBatchId != null) {
      return const BatchDecision(ready: true);
    }
    final ready = empty || batch.flockId != null || batch.zoneId != null;
    await putCloudCache(scope, _key(sn, id), {
      'ready': ready,
      'flock_id': batch.flockId,
      'zone_id': batch.zoneId,
    });
    return BatchDecision(
      ready: ready,
      flockId: batch.flockId,
      zoneId: batch.zoneId,
    );
  });

  Future<void> chooseBatch(
    RanchScope scope,
    String sn,
    int id, {
    String? flockId,
    String? zoneId,
  }) => transaction(() async {
    final batch = await sourceBatch(scope, sn, id);
    final previous = await batchDecision(scope, sn, id);
    if (batch == null || batch.cloudBatchId != null || previous.ready == true) {
      return;
    }
    final options = await batchOptions(scope);
    final fixed = options.flockZones[flockId];
    if ((flockId != null && !options.flocks.containsKey(flockId)) ||
        (zoneId != null &&
            (!options.zones.containsKey(zoneId) ||
                fixed != null && fixed != zoneId))) {
      await pauseBatch(scope, sn, id, 'BATCH_CONTEXT_INVALID');
      return;
    }
    await putCloudCache(scope, _key(sn, id), {
      'ready': true,
      'flock_id': flockId,
      'zone_id': fixed ?? zoneId,
    });
    if (previous.error == null) return;
    final records =
        await (select(woolRecords)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.deviceSn.equals(sn) &
                  r.sourceBatchId.equals(id),
            ))
            .get();
    for (final record in records) {
      await (update(cloudQueue)..where(
            (q) =>
                q.accountId.equals(scope.userId) &
                q.ranchId.equals(scope.ranchId) &
                q.recordId.equals(record.recordId) &
                q.errorCode.equals(previous.error!),
          ))
          .write(
            const CloudQueueCompanion(
              status: Value('pending'),
              errorCode: Value(null),
              attempts: Value(0),
              nextAttemptAt: Value(null),
            ),
          );
    }
  });

  Future<void> pauseBatch(RanchScope scope, String sn, int id, String error) =>
      putCloudCache(scope, _key(sn, id), {'ready': false, 'error': error});

  Future<void> confirmBatch(
    RanchScope scope,
    String sn,
    int id,
    Map<String, dynamic> remote,
  ) => transaction(() async {
    final cloudId = remote['id'] as String;
    await putCloudCache(scope, 'cloud:batch:$cloudId', remote);
    await setCloudBatch(scope, sn, id, cloudId);
    await (delete(contractCache)..where(
          (c) =>
              c.accountId.equals(scope.userId) &
              c.ranchId.equals(scope.ranchId) &
              c.cacheKey.equals(_key(sn, id)),
        ))
        .go();
  });
}
