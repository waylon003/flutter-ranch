import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';

import 'ranch_database.dart';

/// 所有缓存与队列操作均锁定创建任务时的账号和牧场。
extension RanchCloudStore on RanchDatabase {
  Future<void> putCloudCache(RanchScope scope, String key, Object value) =>
      into(contractCache).insertOnConflictUpdate(
        ContractCacheCompanion.insert(
          accountId: scope.userId,
          ranchId: scope.ranchId,
          cacheKey: key,
          json: jsonEncode(value),
          cachedAt: DateTime.now().toUtc(),
        ),
      );

  Future<Object?> readCloudCache(RanchScope scope, String key) async {
    final row =
        await (select(contractCache)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.cacheKey.equals(key),
            ))
            .getSingleOrNull();
    return row == null ? null : jsonDecode(row.json);
  }

  Stream<List<ContractCacheData>> watchCloudCache(RanchScope scope) =>
      (select(contractCache)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId),
          ))
          .watch();

  Future<List<CloudQueueData>> cloudTasks(RanchScope scope, {String? status}) {
    final query = select(cloudQueue)
      ..where(
        (r) =>
            r.accountId.equals(scope.userId) & r.ranchId.equals(scope.ranchId),
      );
    if (status != null) query.where((r) => r.status.equals(status));
    return query.get();
  }

  Future<void> updateCloudTask(
    RanchScope scope,
    String recordId, {
    required String status,
    String? code,
    int? attempts,
    DateTime? retryAt,
  }) =>
      (update(cloudQueue)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.recordId.equals(recordId),
          ))
          .write(
            CloudQueueCompanion(
              status: Value(status),
              errorCode: Value(code),
              attempts: attempts == null
                  ? const Value.absent()
                  : Value(attempts),
              nextAttemptAt: Value(retryAt),
            ),
          );

  Future<void> resumeCloudTasks(
    RanchScope scope, {
    bool includeFailures = false,
  }) async {
    for (final task in await cloudTasks(scope, status: 'blocked')) {
      if (includeFailures ||
          const {
            'UNAUTHORIZED',
            'AUTH_EXPIRED',
            'SESSION_EXPIRED',
          }.contains(task.errorCode)) {
        await updateCloudTask(
          scope,
          task.recordId,
          status: 'pending',
          attempts: 0,
        );
      }
    }
  }

  Future<LocalBatche?> sourceBatch(RanchScope scope, String sn, int id) =>
      (select(localBatches)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.deviceSn.equals(sn) &
                r.sourceBatchId.equals(id),
          ))
          .getSingleOrNull();

  Future<void> setCloudBatch(
    RanchScope scope,
    String sn,
    int sourceId,
    String cloudId,
  ) =>
      (update(localBatches)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.deviceSn.equals(sn) &
                r.sourceBatchId.equals(sourceId),
          ))
          .write(LocalBatchesCompanion(cloudBatchId: Value(cloudId)));

  Future<void> cacheDevices(
    RanchScope scope,
    List<Map<String, dynamic>> devices,
  ) async {
    await transaction(() async {
      final previous = await readCloudCache(scope, 'cloud:devices');
      if (previous is List) {
        final current = devices.map((d) => d['id']).toSet();
        for (final old in previous.whereType<Map>()) {
          if (current.contains(old['id']) ||
              old['product_type'] != 'wool_analyzer') {
            continue;
          }
          // 本地尚未认领的离线设备不在上次云端列表中，不能一起撤掉。
          await (update(localDevices)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId) &
                    r.deviceSn.equals(old['device_sn'] as String),
              ))
              .write(const LocalDevicesCompanion(status: Value('unbound')));
        }
      }
      await putCloudCache(scope, 'cloud:devices', devices);
      for (final device in devices) {
        await into(localDevices).insertOnConflictUpdate(
          LocalDevicesCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            deviceSn: device['device_sn'] as String,
            productType: device['product_type'] as String,
            name: device['name'] as String,
            zoneId: Value(device['zone_id'] as String?),
            status: device['status'] as String,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      }
    });
  }

  Future<void> markCloudPhoto(
    RanchScope scope,
    String recordId,
    int index,
    String variant,
  ) =>
      (update(photoIndex)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.recordId.equals(recordId) &
                r.photoIndex.equals(index) &
                r.variant.equals(variant),
          ))
          .write(const PhotoIndexCompanion(uploadState: Value('uploaded')));

  /// 退出保护使用整个当前账号的所有牧场；不读取其他账号内容。
  Future<({int records, int originals, int bytes})> pendingAccountBackup(
    String userId,
  ) async {
    final tasks =
        await (select(cloudQueue)..where(
              (r) => r.accountId.equals(userId) & r.status.isNotValue('synced'),
            ))
            .get();
    final originals =
        await (select(photoIndex)..where(
              (r) =>
                  r.accountId.equals(userId) &
                  r.variant.equals('original') &
                  r.downloadState.equals('cached') &
                  r.uploadState.isNotValue('uploaded'),
            ))
            .get();
    return (
      records: tasks.length,
      originals: originals.length,
      bytes: originals.fold<int>(0, (sum, p) => sum + (p.byteSize ?? 0)),
    );
  }
}

/// 一次性证明只进系统安全存储，普通 Drift、日志和二维码均不保存证明。
class DeviceClaimProofStore {
  DeviceClaimProofStore({RanchKeyValueStorage? storage})
    : _storage = storage ?? FlutterSecureKeyValueStorage();
  final RanchKeyValueStorage _storage;
  String _key(RanchScope scope, String sn) =>
      'ranch.${scope.userId}.claim.${scope.ranchId}.$sn';
  Future<void> write(RanchScope scope, String sn, String proof) =>
      _storage.write(key: _key(scope, sn), value: proof);
  Future<String?> read(RanchScope scope, String sn) =>
      _storage.read(key: _key(scope, sn));
  Future<void> delete(RanchScope scope, String sn) =>
      _storage.delete(key: _key(scope, sn));
}
