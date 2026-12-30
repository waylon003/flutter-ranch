import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';

import 'ranch_database.dart';

/// 一个牧场的退出保护摘要。只包含数量和状态分类，不包含检测正文。
class CloudBackupSummary {
  const CloudBackupSummary({
    required this.scope,
    required this.records,
    required this.originals,
    required this.bytes,
    required this.conflicts,
    required this.blocked,
    required this.retryable,
    this.network = 0,
    this.permission = 0,
    this.storage = 0,
  });

  final RanchScope scope;
  final int records;
  final int originals;
  final int bytes;
  final int conflicts;
  final int blocked;
  final int retryable;
  final int network;
  final int permission;
  final int storage;

  bool get hasPending => records > 0 || originals > 0;
}

/// 所有缓存与队列操作均锁定创建任务时的账号和牧场。
extension RanchCloudStore on RanchDatabase {
  Future<void> queueFieldMutation(
    RanchScope scope, {
    required String mutationId,
    required String kind,
    required String targetId,
    required String clientUuid,
    required Map<String, dynamic> payload,
    List<String> photoPaths = const [],
  }) {
    checkAccountWrite(scope.userId);
    final now = DateTime.now().toUtc();
    return into(offlineFieldQueue).insert(
      OfflineFieldQueueCompanion.insert(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        mutationId: mutationId,
        kind: kind,
        targetId: targetId,
        clientUuid: clientUuid,
        payloadJson: jsonEncode(payload),
        photoPathsJson: Value(jsonEncode(photoPaths)),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<List<OfflineFieldQueueData>> pendingFieldMutations(RanchScope scope) =>
      (select(offlineFieldQueue)
            ..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId) &
                  row.status.equals('pending'),
            )
            ..orderBy([(row) => OrderingTerm.asc(row.createdAt)]))
          .get();

  Future<void> finishFieldMutation(
    RanchScope scope,
    String mutationId, {
    required String status,
    String? errorCode,
  }) =>
      (update(offlineFieldQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.mutationId.equals(mutationId),
          ))
          .write(
            OfflineFieldQueueCompanion(
              status: Value(status),
              errorCode: Value(errorCode),
              attempts: const Value.absent(),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );

  Future<void> updateFieldPayload(
    RanchScope scope,
    String mutationId, {
    required Map<String, dynamic> payload,
    required List<String> photoPaths,
  }) =>
      (update(offlineFieldQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.mutationId.equals(mutationId),
          ))
          .write(
            OfflineFieldQueueCompanion(
              payloadJson: Value(jsonEncode(payload)),
              photoPathsJson: Value(jsonEncode(photoPaths)),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );

  Future<OfflineFieldQueueData?> fieldMutation(
    RanchScope scope,
    String mutationId,
  ) =>
      (select(offlineFieldQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.mutationId.equals(mutationId),
          ))
          .getSingleOrNull();

  Future<void> recordFieldRetry(
    RanchScope scope,
    String mutationId,
    String errorCode,
  ) async {
    final row = await fieldMutation(scope, mutationId);
    if (row == null) return;
    await (update(offlineFieldQueue)..where(
          (item) =>
              item.accountId.equals(scope.userId) &
              item.ranchId.equals(scope.ranchId) &
              item.mutationId.equals(mutationId),
        ))
        .write(
          OfflineFieldQueueCompanion(
            attempts: Value(row.attempts + 1),
            errorCode: Value(errorCode),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
  }

  Future<int> retryFailedFieldMutations(RanchScope scope) =>
      (update(offlineFieldQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.kind.isNotValue('task_update') &
                row.status.equals('failed'),
          ))
          .write(
            OfflineFieldQueueCompanion(
              status: const Value('pending'),
              errorCode: const Value(null),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );

  Future<List<OfflineFieldQueueData>> fieldMutationHistory(RanchScope scope) =>
      (select(offlineFieldQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId),
          ))
          .get();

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

  /// 同步队列只展示未完成项，保留已同步记录供历史查询与去重。
  Future<List<CloudQueueData>> unresolvedCloudTasks(RanchScope scope) =>
      (select(cloudQueue)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.status.isNotValue('synced'),
          ))
          .get();

  Future<List<PhotoIndexData>> pendingOriginalPhotos(RanchScope scope) =>
      (select(photoIndex)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.variant.equals('original') &
                r.downloadState.equals('cached') &
                r.uploadState.isNotValue('uploaded'),
          ))
          .get();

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

  /// HTTP 403 回调会先暂停网络。仅冻结这个账号在该牧场尚未确认的任务。
  Future<int> blockPermissionCloudTasks(RanchScope scope) =>
      (update(cloudQueue)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.status.equals('pending'),
          ))
          .write(
            const CloudQueueCompanion(
              status: Value('blocked'),
              errorCode: Value('FORBIDDEN'),
              nextAttemptAt: Value(null),
            ),
          );

  Future<void> resumeCloudTasks(
    RanchScope scope, {
    bool includeFailures = false,
  }) async {
    for (final task in await cloudTasks(scope, status: 'blocked')) {
      if (const {'FORBIDDEN', 'PERMISSION_REVOKED'}.contains(task.errorCode)) {
        continue;
      }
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

  /// 只有刷新成员权限后确认重新可写时，才能恢复撤权阻塞项。
  Future<void> resumePermissionBlockedCloudTasks(RanchScope scope) async {
    await (update(cloudQueue)..where(
          (r) =>
              r.accountId.equals(scope.userId) &
              r.ranchId.equals(scope.ranchId) &
              r.status.equals('blocked') &
              r.errorCode.isIn(const ['FORBIDDEN', 'PERMISSION_REVOKED']),
        ))
        .write(
          const CloudQueueCompanion(
            status: Value('pending'),
            attempts: Value(0),
            errorCode: Value(null),
            nextAttemptAt: Value(null),
          ),
        );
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

  /// 按牧场读取退出保护摘要，调用方据此把用户带到对应队列。
  /// 查询始终带账号条件，不会把其他账号的本地数据带入退出提示。
  Future<List<CloudBackupSummary>> pendingAccountBackupByRanch(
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
    final grouped =
        <
          String,
          ({
            int records,
            int originals,
            int bytes,
            int conflicts,
            int blocked,
            int retryable,
            int network,
            int permission,
            int storage,
          })
        >{};
    ({
      int records,
      int originals,
      int bytes,
      int conflicts,
      int blocked,
      int retryable,
      int network,
      int permission,
      int storage,
    })
    current(String ranchId) => grouped[ranchId] ??= (
      records: 0,
      originals: 0,
      bytes: 0,
      conflicts: 0,
      blocked: 0,
      retryable: 0,
      network: 0,
      permission: 0,
      storage: 0,
    );
    for (final task in tasks) {
      final old = current(task.ranchId);
      final retryable = task.status == 'pending' ? 1 : 0;
      final code = (task.errorCode ?? '').toUpperCase();
      grouped[task.ranchId] = (
        records: old.records + 1,
        originals: old.originals,
        bytes: old.bytes,
        conflicts: old.conflicts + (task.status == 'conflict' ? 1 : 0),
        blocked: old.blocked + (task.status == 'blocked' ? 1 : 0),
        retryable: old.retryable + retryable,
        network:
            old.network +
            (code.contains('NETWORK') || code.contains('TIMEOUT') ? 1 : 0),
        permission:
            old.permission +
            (code.contains('AUTH') ||
                    code.contains('SESSION') ||
                    code.contains('FORBIDDEN') ||
                    code.contains('PERMISSION')
                ? 1
                : 0),
        storage:
            old.storage +
            (code.contains('OBJECT_STORAGE') || code.contains('PHOTO_STORAGE')
                ? 1
                : 0),
      );
    }
    for (final photo in originals) {
      final old = current(photo.ranchId);
      grouped[photo.ranchId] = (
        records: old.records,
        originals: old.originals + 1,
        bytes: old.bytes + (photo.byteSize ?? 0),
        conflicts: old.conflicts,
        blocked: old.blocked,
        retryable: old.retryable,
        network: old.network,
        permission: old.permission,
        storage: old.storage,
      );
    }
    return [
      for (final entry
          in grouped.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        CloudBackupSummary(
          scope: RanchScope(userId: userId, ranchId: entry.key),
          records: entry.value.records,
          originals: entry.value.originals,
          bytes: entry.value.bytes,
          conflicts: entry.value.conflicts,
          blocked: entry.value.blocked,
          retryable: entry.value.retryable,
          network: entry.value.network,
          permission: entry.value.permission,
          storage: entry.value.storage,
        ),
    ];
  }

  /// 退出保护使用整个当前账号的所有牧场；不读取其他账号内容。
  Future<({int records, int originals, int bytes})> pendingAccountBackup(
    String userId,
  ) async {
    final summaries = await pendingAccountBackupByRanch(userId);
    return (
      records: summaries.fold(0, (sum, item) => sum + item.records),
      originals: summaries.fold(0, (sum, item) => sum + item.originals),
      bytes: summaries.fold(0, (sum, item) => sum + item.bytes),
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
