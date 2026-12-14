import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';

import 'board_import.dart';
import 'cloud_store.dart';
import 'ranch_database.dart';

class CloudReportRepository {
  CloudReportRepository(this.database, this.client);
  final RanchDatabase database;
  final CloudHttpClient client;
  String _root(RanchScope scope) =>
      '/ranches/${Uri.encodeComponent(scope.ranchId)}';

  Future<List<Map<String, dynamic>>> _pages(
    RanchScope scope,
    String path,
  ) async {
    final result = <Map<String, dynamic>>[];
    final cursors = <String>{};
    String? cursor;
    do {
      final query = Uri(
        queryParameters: {'limit': '100', 'cursor': ?cursor},
      ).query;
      final response = await client.request(
        'GET',
        '${_root(scope)}/$path?$query',
        scope: scope,
      );
      final page = jsonDecode(response.body) as Map<String, dynamic>;
      result.addAll((page['items'] as List).cast<Map<String, dynamic>>());
      cursor = page['next_cursor'] as String?;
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
    final response = await client.request(
      'GET',
      '${_root(scope)}/devices',
      scope: scope,
    );
    final devices = (jsonDecode(response.body) as List)
        .cast<Map<String, dynamic>>();
    await database.cacheDevices(scope, devices);
    final batches = await _pages(scope, 'wool-batches');
    final flocksResponse = await client.request(
      'GET',
      '${_root(scope)}/flocks',
      scope: scope,
    );
    final flocks = (jsonDecode(flocksResponse.body) as List)
        .cast<Map<String, dynamic>>();
    await database.putCloudCache(scope, 'cloud:flocks', flocks);
    await database.transaction(() async {
      for (final batch in batches) {
        await database.putCloudCache(
          scope,
          'cloud:batch:${batch['id']}',
          batch,
        );
      }
    });
    final byDevice = {for (final device in devices) device['id']: device};
    final byBatch = {for (final batch in batches) batch['id']: batch};
    for (final remote in await _pages(scope, 'wool-records')) {
      if (remote['ranch_id'] != scope.ranchId) {
        throw const RanchFailure(
          FailureKind.forbidden,
          code: 'CLOUD_SCOPE_MISMATCH',
        );
      }
      final device = byDevice[remote['device_id']];
      final batch = byBatch[remote['batch_id']];
      if (device == null || batch == null) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'CLOUD_CONTEXT_MISSING',
        );
      }
      await _cacheRecord(scope, remote, device, batch);
    }
  }

  Future<void> _cacheRecord(
    RanchScope scope,
    Map<String, dynamic> remote,
    Map<String, dynamic> device,
    Map<String, dynamic> batch,
  ) async {
    final id = remote['record_id'] as String;
    // 已有本机事实来源不得被云端重新写入；双方内容在合并视图中各自保留。
    await database.transaction(() async {
      final existing = await database.readRecord(scope, id);
      if (existing != null &&
          (existing.deviceSn != device['device_sn'] ||
              !RanchDatabase.immutableRecordsEqual(
                existing.record,
                remote['record'] as Map<String, dynamic>,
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
          'cloud_device_sn': device['device_sn'],
          'cloud_batch': batch,
          'cloud_photos': remote['photos'],
        });
        return;
      }
      if (existing == null) {
        final sourceId = (remote['record'] as Map)['batch_id'] as int;
        final localBatch = await database.sourceBatch(
          scope,
          device['device_sn'] as String,
          sourceId,
        );
        var sourceName = localBatch?.batchName ?? batch['name'] as String;
        if (localBatch == null) {
          final siblings =
              await (database.select(database.localBatches)..where(
                    (r) =>
                        r.accountId.equals(scope.userId) &
                        r.ranchId.equals(scope.ranchId) &
                        r.deviceSn.equals(device['device_sn'] as String),
                  ))
                  .get();
          final names = siblings.map((b) => b.batchName).toSet();
          var suffix = 0;
          while (names.contains(sourceName)) {
            sourceName = 'cloud-${batch['id']}-${suffix++}';
          }
        }
        final item = BoardImport.fromJson(
          scope: scope,
          deviceSn: device['device_sn'] as String,
          item: {
            'record': remote['record'],
            'delivery_state': 'MC_SYNC_DELIVERED',
            'batch_name': sourceName,
            'availability': remote['availability'],
          },
        );
        final outcome = await database.persistBoardImport(item);
        // 云端读取不向板端 ACK；事务内消除导入辅助队列。
        if (outcome == ImportOutcome.inserted) {
          await (database.delete(database.ackQueue)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId) &
                    r.recordId.equals(id),
              ))
              .go();
        }
        await database.markCloudSynced(scope, id);
      }
      await database.putCloudCache(scope, 'cloud:record:$id', remote);
      for (final raw in (remote['photos'] as List)) {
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
    });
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
      final source = await database.sourceBatch(
        scope,
        local.deviceSn,
        local.batchId,
      );
      final cloudBatchId =
          remote?['batch_id'] as String? ?? source?.cloudBatchId;
      final batchValue = cloudBatchId == null
          ? null
          : await database.readCloudCache(scope, 'cloud:batch:$cloudBatchId');
      final batch = batchValue is Map ? batchValue : const {};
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
        flockId: batch['flock_id'] as String? ?? source?.flockId,
        zoneId: batch['zone_id'] as String? ?? source?.zoneId,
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
