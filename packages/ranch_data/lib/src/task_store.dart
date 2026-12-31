import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';
import 'cloud_store.dart';
import 'ranch_database.dart';

const taskCacheKey = 'farm_tasks';

extension RanchTaskStore on RanchDatabase {
  Stream<List<Map<String, dynamic>>> watchTasks(RanchScope scope) =>
      (select(contractCache)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.cacheKey.equals(taskCacheKey),
          ))
          .watch()
          .map(
            (rows) => rows.isEmpty
                ? <Map<String, dynamic>>[]
                : (jsonDecode(rows.single.json) as List)
                      .cast<Map<String, dynamic>>(),
          );

  Stream<List<OfflineFieldQueueData>> watchTaskChanges(RanchScope scope) =>
      (select(offlineFieldQueue)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.kind.equals('task_update') &
                r.status.isNotValue('synced'),
          ))
          .watch();

  Future<List<Map<String, dynamic>>> cachedTasks(RanchScope scope) async =>
      ((await readCloudCache(scope, taskCacheKey)) as List? ?? const [])
          .cast<Map<String, dynamic>>();

  // 保留更新的回执，避免较早发出的清单请求将已完成任务重新显示为待办。
  Future<void> saveTasks(RanchScope scope, List<Map<String, dynamic>> tasks) =>
      transaction(() async {
        final old = {
          for (final task in await cachedTasks(scope)) task['id']: task,
        };
        await putCloudCache(scope, taskCacheKey, [
          for (final task in tasks)
            if (task['ranch_id'] == scope.ranchId)
              if ((old[task['id']]?['version'] as int? ?? 0) >
                  (task['version'] as int))
                old[task['id']]
              else
                task,
        ]);
      });

  Future<void> queueTaskChange(
    RanchScope scope, {
    required String taskId,
    required String clientUuid,
    required String status,
    num? actualQty,
    String? notes,
    String? sourceRefId,
    String? sourceRefKey,
    List<Map<String, dynamic>>? costItems,
    List<String> photoPaths = const [],
  }) => transaction(() async {
    checkAccountWrite(scope.userId);
    final body = <String, dynamic>{
      'id': taskId,
      'client_uuid': clientUuid,
      'status': status,
      'actual_qty': ?actualQty,
      'notes': ?notes,
      'source_ref_id': ?sourceRefId,
      'source_ref_key': ?sourceRefKey,
      'cost_items': ?costItems,
    };
    final changes =
        await (select(offlineFieldQueue)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.kind.equals('task_update') &
                  (r.targetId.equals(taskId) | r.clientUuid.equals(clientUuid)),
            ))
            .get();
    for (final row in changes) {
      if (row.clientUuid == clientUuid) {
        final original = jsonDecode(row.payloadJson) as Map
          ..remove('uploaded_keys')
          ..remove('camera_applied')
          ..remove('to_zone_id')
          ..remove('target_id');
        if (jsonEncode(original) == jsonEncode(body) &&
            row.photoPathsJson == jsonEncode(photoPaths)) {
          return;
        }
        throw const RanchFailure(
          FailureKind.conflict,
          code: 'CLIENT_UUID_CONFLICT',
        );
      }
    }
    final task = (await cachedTasks(
      scope,
    )).where((t) => t['id'] == taskId).firstOrNull;
    final transfer =
        task?['target_type'] == 'FLOCK' &&
        task?['to_zone_id'] != null &&
        status == 'DONE';
    if (transfer) {
      if (actualQty is! int ||
          actualQty < 0 ||
          actualQty > 2147483647 ||
          (sourceRefId == null) != (sourceRefKey == null)) {
        throw const RanchFailure(FailureKind.validation);
      }
      if (sourceRefId == null && task!['camera_source_ref_id'] != null) {
        if (task['actual_qty'] != actualQty) {
          throw const RanchFailure(
            FailureKind.conflict,
            code: 'TASK_STATE_CONFLICT',
          );
        }
        body['source_ref_id'] = task['camera_source_ref_id'];
        body['source_ref_key'] = task['camera_source_ref_key'];
        body['camera_applied'] = true;
      }
      body['to_zone_id'] = task!['to_zone_id'];
      body['target_id'] = task['target_id'];
    } else if (notes != null || sourceRefId != null || sourceRefKey != null) {
      throw const RanchFailure(FailureKind.validation);
    }
    final outstanding = changes.where((row) => row.status != 'synced');
    final started =
        task?['status'] == 'IN_PROGRESS' ||
        outstanding.any(
          (row) => jsonDecode(row.payloadJson)['status'] == 'IN_PROGRESS',
        );
    if (task == null ||
        !const {'TODO', 'IN_PROGRESS'}.contains(task['status']) ||
        outstanding.any(
          (row) =>
              row.status == 'failed' ||
              jsonDecode(row.payloadJson)['status'] == 'DONE',
        ) ||
        status != (started ? 'DONE' : 'IN_PROGRESS')) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'TASK_STATE_CONFLICT',
      );
    }
    await queueFieldMutation(
      scope,
      mutationId: clientUuid,
      kind: 'task_update',
      targetId: taskId,
      clientUuid: clientUuid,
      payload: body,
      photoPaths: photoPaths,
    );
  });

  Future<void> confirmTaskChange(
    RanchScope scope,
    OfflineFieldQueueData row,
    Map<String, dynamic> task,
  ) => transaction(() async {
    final tasks = await cachedTasks(scope);
    final index = tasks.indexWhere((t) => t['id'] == row.targetId);
    if (index >= 0 &&
        (tasks[index]['version'] as int) <= (task['version'] as int)) {
      tasks[index] = task;
      await putCloudCache(scope, taskCacheKey, tasks);
    }
    await finishFieldMutation(scope, row.mutationId, status: 'synced');
  });

  Future<void> revokeTaskAccess(RanchScope scope) => transaction(() async {
    await saveTasks(scope, []);
    await blockTaskChanges(scope, null, 'FORBIDDEN');
  });

  // 同一任务后续的离线完工依赖打卡成功，不能绕开已失败的打卡。成员移除时冻结该牧场所有任务。
  Future<void> blockTaskChanges(
    RanchScope scope,
    String? taskId,
    String code,
  ) =>
      (update(offlineFieldQueue)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.kind.equals('task_update') &
                (taskId == null
                    ? const Constant(true)
                    : r.targetId.equals(taskId)) &
                r.status.equals('pending'),
          ))
          .write(
            OfflineFieldQueueCompanion(
              status: const Value('failed'),
              errorCode: Value(code),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );
}
