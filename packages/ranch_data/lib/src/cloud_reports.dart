import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';

import 'batch_attribution.dart';
import 'board_import.dart';
import 'cloud_store.dart';
import 'ranch_database.dart';

class CloudReportRepository {
  CloudReportRepository(
    this.database,
    this.client, {
    bool Function(RanchScope)? isAuthorized,
  }) : isAuthorized = isAuthorized ?? _alwaysAuthorized;
  final RanchDatabase database;
  final CloudHttpClient client;
  final bool Function(RanchScope) isAuthorized;
  static bool _alwaysAuthorized(RanchScope _) => true;
  String _root(RanchScope scope) =>
      '/ranches/${Uri.encodeComponent(scope.ranchId)}';

  Future<List<Map<String, dynamic>>> _pages(
    RanchScope scope,
    String path, {
    Map<String, String> queryParameters = const {},
    void Function(Map<String, dynamic>)? onItem,
  }) async {
    final result = <Map<String, dynamic>>[];
    final cursors = <String>{};
    String? cursor;
    do {
      if (!isAuthorized(scope)) {
        throw const RanchFailure(
          FailureKind.forbidden,
          code: 'PERMISSION_REVOKED',
        );
      }
      final query = Uri(
        queryParameters: {
          ...queryParameters,
          'limit': '100',
          'cursor': ?cursor,
        },
      ).query;
      final response = await client.request(
        'GET',
        '${_root(scope)}/$path?$query',
        scope: scope,
      );
      if (!isAuthorized(scope)) {
        throw const RanchFailure(
          FailureKind.forbidden,
          code: 'PERMISSION_REVOKED',
        );
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        throw const FormatException('Invalid cloud page');
      }
      final rawItems = decoded['items'] as List;
      if (rawItems.any((item) => item is! Map<String, dynamic>)) {
        throw const FormatException('Invalid cloud page items');
      }
      final items = rawItems.cast<Map<String, dynamic>>();
      result.addAll(items);
      for (final item in items) {
        onItem?.call(item);
      }
      final rawCursor = decoded['next_cursor'];
      if (rawCursor != null &&
          (rawCursor is! String ||
              rawCursor.isEmpty ||
              rawCursor.length > 2048)) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_CLOUD_CURSOR',
        );
      }
      cursor = rawCursor as String?;
      if (cursor != null && !cursors.add(cursor)) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_CLOUD_CURSOR',
        );
      }
    } while (cursor != null);
    return result;
  }

  Future<void> refresh(RanchScope scope) async {
    if (!isAuthorized(scope)) return;
    final epoch = database.accountWriteEpoch(scope.userId);
    final response = await client.request(
      'GET',
      '${_root(scope)}/devices',
      scope: scope,
    );
    if (!isAuthorized(scope)) return;
    final devices = (jsonDecode(response.body) as List)
        .cast<Map<String, dynamic>>();
    final batches = await _pages(scope, 'wool-batches');
    if (!isAuthorized(scope)) return;
    final options = await fetchBatchOptions(
      client,
      scope,
      isAuthorized: () => isAuthorized(scope),
    );
    final flocks = options.flocks;
    if (!isAuthorized(scope)) return;
    final checkpoint = await database.readCloudCache(
      scope,
      'sync:wool-records-updated-at',
    );
    final priorIncomplete = await database.readCloudCache(
      scope,
      'cloud:incomplete',
    );
    final reconcileIncomplete =
        priorIncomplete is List && priorIncomplete.isNotEmpty;
    final previousUpdatedAt = DateTime.tryParse(checkpoint as String? ?? '');
    // 一秒重叠覆盖 PostgreSQL 时间戳精度相同的并发更新。按 UUID 幂等合并。
    final updatedAfter = previousUpdatedAt?.subtract(
      const Duration(seconds: 1),
    );
    DateTime? newestUpdatedAt = previousUpdatedAt;
    final records = await _pages(
      scope,
      'wool-records',
      queryParameters: {
        if (updatedAfter != null && !reconcileIncomplete)
          'updated_after': updatedAfter.toUtc().toIso8601String(),
      },
      onItem: (item) {
        final updatedAt = DateTime.tryParse(
          item['updated_at'] as String? ?? '',
        );
        if (updatedAt != null &&
            (newestUpdatedAt == null || updatedAt.isAfter(newestUpdatedAt!))) {
          newestUpdatedAt = updatedAt;
        }
      },
    );
    if (!isAuthorized(scope)) return;
    // 任一页混入其他牧场时，连同本次设备和批次缓存一起拒绝。
    if (records.any((r) => r['ranch_id'] != scope.ranchId) ||
        [...devices, ...batches, ...flocks].any(
          (r) => r.containsKey('ranch_id') && r['ranch_id'] != scope.ranchId,
        )) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'CLOUD_SCOPE_MISMATCH',
      );
    }

    // 列设备和列批次之间可能已发生解绑，以明确的解绑状态为准。
    final retired = {
      for (final b in batches)
        if (b['device_unbound'] == true && b['ranch_id'] == scope.ranchId)
          b['device_id'],
    };
    final byDevice = {
      for (final d in devices)
        if (!retired.contains(d['id'])) d['id']: d,
    };
    final byBatch = {for (final b in batches) b['id']: b};
    final boundSerials = byDevice.values.map((d) => d['device_sn']).toSet();
    final incomplete = <String>{};
    await database.transaction(() async {
      if (!isAuthorized(scope)) return;
      database.checkAccountWriteEpoch(scope.userId, epoch);
      await database.cacheDevices(scope, byDevice.values.toList());
      await database.putCloudCache(scope, 'cloud:flocks', flocks);
      await database.putCloudCache(scope, 'cloud:zones', options.zones);
      for (final batch in batches) {
        await database.putCloudCache(
          scope,
          'cloud:batch:${batch['id']}',
          batch,
        );
      }
      // 先把旧手机的记录转入只读来源，释放可能由新绑定复用的本机批次键。
      for (final archived in [true, false]) {
        for (final remote in records) {
          final id = remote['record_id'] as String;
          final deviceId = remote['device_id'];
          final batch = byBatch[remote['batch_id']];
          final device = byDevice[deviceId];
          if ((batch?['device_unbound'] == true) != archived) continue;
          final sn = (archived ? batch : device)?['device_sn'];
          final payload = remote['record'];
          if (batch == null ||
              batch['id'] is! String ||
              deviceId is! String ||
              deviceId.isEmpty ||
              (!archived && device?['product_type'] != 'wool_analyzer') ||
              sn is! String ||
              batch['name'] is! String ||
              payload is! Map<String, dynamic> ||
              payload['record_id'] != id ||
              (batch.containsKey('device_id') &&
                  batch['device_id'] != deviceId) ||
              (batch.containsKey('source_batch_id') &&
                  batch['source_batch_id'] != payload['batch_id']) ||
              (batch.containsKey('device_sn') && batch['device_sn'] != sn) ||
              (archived &&
                  (batch['device_id'] != deviceId ||
                      batch['source_batch_id'] != payload['batch_id'] ||
                      batch['ranch_id'] != scope.ranchId))) {
            incomplete.add(id);
            continue;
          }
          try {
            await _cacheRecord(
              scope,
              remote,
              sn,
              batch,
              archived ? deviceId : null,
              hasCurrentBinding: boundSerials.contains(sn),
            );
          } on FormatException {
            incomplete.add(id);
          }
        }
      }
      await database.putCloudCache(
        scope,
        'cloud:incomplete',
        incomplete.toList(),
      );
      if (newestUpdatedAt != null && isAuthorized(scope)) {
        await database.putCloudCache(
          scope,
          'sync:wool-records-updated-at',
          newestUpdatedAt!.toUtc().toIso8601String(),
        );
      }
    });
  }

  Stream<int> watchIncomplete(RanchScope scope) =>
      (database.select(database.contractCache)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.cacheKey.equals('cloud:incomplete'),
          ))
          .watchSingleOrNull()
          .map((row) => row == null ? 0 : (jsonDecode(row.json) as List).length)
          .distinct();

  Future<void> _cacheRecord(
    RanchScope scope,
    Map<String, dynamic> remote,
    String sn,
    Map<String, dynamic> batch,
    String? archivedDeviceId, {
    required bool hasCurrentBinding,
  }) async {
    final id = remote['record_id'] as String;
    final existing = await database.readRecord(scope, id);
    final previous = await database.readCloudCache(scope, 'cloud:record:$id');
    final batchId = batch['id'] as String;
    var name = batch['name'] as String;
    if (existing == null && archivedDeviceId == null) {
      final siblings =
          await (database.select(database.localBatches)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId) &
                    r.deviceSn.equals(sn),
              ))
              .get();
      final source = (remote['record'] as Map)['batch_id'];
      final names = siblings
          .where((b) => b.sourceBatchId != source)
          .map((b) => b.batchName)
          .toSet();
      var suffix = 0;
      while (names.contains(name)) {
        name = 'cloud-$batchId-${suffix++}';
      }
    }
    final item = BoardImport.fromJson(
      historical: true,
      scope: scope,
      deviceSn: sn,
      item: {
        'record': remote['record'],
        'delivery_state': 'MC_SYNC_DELIVERED',
        'batch_name': name,
        'availability': remote['availability'],
      },
    );
    if (existing != null &&
        (existing.deviceSn != sn ||
            (previous is Map &&
                (previous['device_id'] != remote['device_id'] ||
                    previous['batch_id'] != batchId)) ||
            (existing.isArchived &&
                existing.archivedDeviceId != archivedDeviceId) ||
            !RanchDatabase.immutableRecordsEqual(
              existing.record,
              item.record,
            ))) {
      await database.updateCloudTask(
        scope,
        id,
        status: 'conflict',
        code: 'RECORD_CONFLICT',
      );
      await database.putCloudCache(scope, 'conflict:$id', {
        'code': 'RECORD_CONFLICT',
        'record_id': id,
        'local_record': existing.record,
        'cloud_record': remote['record'],
        'local_device_sn': existing.deviceSn,
        'cloud_device_sn': sn,
        'cloud_batch': batch,
        'cloud_photos': remote['photos'],
      });
      return;
    }
    final photos = remote['photos'];
    if (photos is! List ||
        photos.any(
          (p) =>
              p is! Map<String, dynamic> ||
              p['photo_index'] is! int ||
              (p['photo_index'] as int) < 0 ||
              !const {'preview', 'original'}.contains(p['variant']) ||
              p['sha256'] is! String ||
              p['byte_size'] is! int,
        )) {
      throw const FormatException('Invalid cloud photos');
    }
    // 只为本轮从云端新建的本机批次绑定 ID。另一台手机先上传同批
    // 记录时，不得让刷新绕过本机尚未确认或正在重选的归属。
    final restoredBatch =
        archivedDeviceId == null &&
        existing == null &&
        await database.sourceBatch(scope, sn, item.sourceBatchId) == null;
    if (existing == null ||
        (archivedDeviceId != null && !existing.isArchived)) {
      await database.restoreMeasurement(
        item,
        cloudBatchId: batchId,
        archivedDeviceId: archivedDeviceId,
        exists: existing != null,
        hasCurrentBinding: hasCurrentBinding,
      );
    }
    if (restoredBatch) {
      await database.setCloudBatch(scope, sn, item.sourceBatchId, batchId);
    }
    await database.putCloudCache(scope, 'cloud:record:$id', remote);
    for (final raw in photos) {
      final photo = raw as Map<String, dynamic>;
      final cached = await database.listPhotos(scope, id);
      final previous = cached
          .where(
            (p) =>
                p.photoIndex == photo['photo_index'] &&
                p.variant == photo['variant'],
          )
          .firstOrNull;
      if (previous != null) {
        if (previous.sha256 == photo['sha256']) {
          await database.markCloudPhoto(
            scope,
            id,
            previous.photoIndex,
            previous.variant,
          );
        }
        continue;
      }
      await database
          .into(database.photoIndex)
          .insert(
            PhotoIndexCompanion.insert(
              accountId: scope.userId,
              ranchId: scope.ranchId,
              recordId: id,
              photoIndex: photo['photo_index'] as int,
              variant: photo['variant'] as String,
              byteSize: Value(photo['byte_size'] as int),
              sha256: Value(photo['sha256'] as String),
              uploadState: const Value('uploaded'),
            ),
          );
    }
  }

  Stream<List<LocalWoolRecord>> watch(RanchScope scope) => database
      .customSelect(
        'SELECT 1',
        readsFrom: {
          database.woolRecords,
          database.localBatches,
          database.contractCache,
          database.cloudQueue,
        },
      )
      .watch()
      .asyncMap((_) => merged(scope));

  Future<LocalWoolRecord?> read(RanchScope scope, String id) async =>
      (await merged(scope)).where((r) => r.recordId == id).firstOrNull;

  Future<List<LocalWoolRecord>> merged(RanchScope scope) async {
    final tasks = {
      for (final task in await database.cloudTasks(scope)) task.recordId: task,
    };
    final result = <String, LocalWoolRecord>{};
    for (final local in await database.listRecords(scope)) {
      final value = await database.readCloudCache(
        scope,
        'cloud:record:${local.recordId}',
      );
      final remote =
          tasks[local.recordId]?.status != 'conflict' &&
              value is Map<String, dynamic>
          ? value
          : null;
      final receipt = await database.readCloudCache(
        scope,
        'cloud:receipt:${local.recordId}',
      );
      final source = local.isArchived
          ? null
          : await database.sourceBatch(scope, local.deviceSn, local.batchId);
      final cloudBatchId =
          (tasks[local.recordId]?.status == 'synced' || local.isArchived
              ? (remote?['batch_id'] as String?)
              : null) ??
          local.cloudBatchId ??
          source?.cloudBatchId;
      final batchValue = cloudBatchId == null
          ? null
          : await database.readCloudCache(scope, 'cloud:batch:$cloudBatchId');
      final batch = batchValue is Map ? batchValue : const {};
      final decision = cloudBatchId == null
          ? await database.batchDecision(scope, local.deviceSn, local.batchId)
          : null;
      final received =
          remote?['received_at'] ??
          (receipt is Map ? receipt['received_at'] : null);
      result[local.recordId] = LocalWoolRecord(
        recordId: local.recordId,
        animalId: local.animalId,
        deviceSn: local.deviceSn,
        batchId: local.batchId,
        batchName: batch['name'] as String? ?? local.batchName,
        record: local.record,
        statsBins: local.statsBins,
        distributionBins: local.distributionBins,
        binWidthUm: local.binWidthUm,
        originalCount: local.originalCount,
        detailsAvailable: local.detailsAvailable,
        receivedAt: DateTime.tryParse(received as String? ?? ''),
        cloudBatchId: cloudBatchId,
        archivedDeviceId: local.archivedDeviceId,
        flockId: batch.containsKey('flock_id')
            ? batch['flock_id'] as String?
            : decision?.flockId ?? source?.flockId,
        zoneId: batch.containsKey('zone_id')
            ? batch['zone_id'] as String?
            : decision?.zoneId ?? source?.zoneId,
        currentFlockId: remote?['current_flock_id'] as String?,
        currentFlockKnown: remote?.containsKey('current_flock_id') ?? false,
        cloudStatus: tasks[local.recordId]?.status,
        cloudPhotos: (remote?['photos'] as List? ?? const [])
            .cast<Map<String, dynamic>>(),
      );
    }
    return result.values.toList()..sort((a, b) {
      final left = a.receivedAt, right = b.receivedAt;
      if (left == null) {
        return right == null ? a.recordId.compareTo(b.recordId) : 1;
      }
      return right == null ? -1 : right.compareTo(left);
    });
  }
}
