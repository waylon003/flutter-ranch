part of 'field_mutation_sync.dart';

typedef _TaskWrite = ({
  OfflineFieldQueueData row,
  Map<String, dynamic> body,
  List<String> paths,
  List<String> keys,
});

extension RanchTaskSync on RanchFieldMutationSync {
  String _tasksPath(RanchScope scope) =>
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/tasks';

  Future<void> refreshTasks(RanchScope scope, RanchMembership member) async {
    if (!member.canReadTasks || member.id != scope.ranchId) return;
    try {
      final response = await client.request(
        'GET',
        _tasksPath(scope),
        scope: scope,
      );
      final tasks = (jsonDecode(utf8.decode(response.bodyBytes)) as List)
          .cast<Map<String, dynamic>>()
          .where((task) => member.canSeeTask(scope, task))
          .toList();
      await database.saveTasks(scope, tasks);
    } on RanchFailure catch (e) {
      if (_denied(e)) await database.revokeTaskAccess(scope);
      rethrow;
    }
  }

  bool _denied(RanchFailure e) =>
      (e.kind == FailureKind.forbidden && e.code != 'ACCOUNT_SCOPE_MISMATCH') ||
      e.kind == FailureKind.notFound;

  Future<void> syncTasks(RanchScope scope, RanchMembership member) async {
    if (member.id != scope.ranchId || !member.canOperateTasks) return;
    await _tasks.run(scope, () => _syncTasksOnce(scope, member));
  }

  Future<bool> _syncTasksOnce(RanchScope scope, RanchMembership member) async {
    var canRerun = true;
    final queue = (await database.pendingFieldMutations(
      scope,
    )).where((row) => row.kind == 'task_update').toList();
    if (queue.isEmpty) return true;
    final cached = {
      for (final t in await database.cachedTasks(scope)) t['id']: t,
    };
    final blocked = <String>{};
    final prepared = <_TaskWrite>[];
    for (final row in queue) {
      if (blocked.contains(row.targetId)) continue;
      final task = cached[row.targetId];
      if (task == null || !member.canSeeTask(scope, task)) {
        await database.blockTaskChanges(scope, row.targetId, 'NOT_FOUND');
        blocked.add(row.targetId);
        continue;
      }
      if (const {'DONE', 'CANCELLED'}.contains(task['status'])) {
        await database.blockTaskChanges(
          scope,
          row.targetId,
          'TASK_STATE_CONFLICT',
        );
        blocked.add(row.targetId);
        continue;
      }
      try {
        final body = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final paths = (jsonDecode(row.photoPathsJson) as List).cast<String>();
        final keys = List<String>.from(
          body.remove('uploaded_keys') as List? ?? const [],
        );
        for (var i = keys.length; i < paths.length; i++) {
          keys.add(
            await _uploadPhoto(
              scope,
              row.targetId,
              File(paths[i]),
              resource: 'tasks',
            ),
          );
          await database.updateFieldPayload(
            scope,
            row.mutationId,
            payload: {...body, 'uploaded_keys': keys},
            photoPaths: paths,
          );
        }
        // 照片确认已追加到任务。sync-batch 的 photos 是全量替换，不能传过期快照。
        prepared.add((row: row, body: body, paths: paths, keys: keys));
      } on Object catch (e) {
        if (!await _taskFailure(scope, row, e)) canRerun = false;
        blocked.add(row.targetId);
        if (e is! RanchFailure ||
            e.kind == FailureKind.network ||
            e.kind == FailureKind.unauthorized) {
          return false;
        }
      }
    }
    // 同一秒内也可能先打卡再完工。分两轮提交，前一步未确认时保留后一步。
    for (final status in ['IN_PROGRESS', 'DONE']) {
      final writes = prepared
          .where(
            (w) =>
                w.body['status'] == status && !blocked.contains(w.row.targetId),
          )
          .toList();
      for (var i = 0; i < writes.length; i += 100) {
        final batch = writes.skip(i).take(100).toList();
        if (!await _sendTaskBatch(scope, batch, blocked)) canRerun = false;
      }
    }
    return canRerun;
  }

  Future<bool> _taskFailure(
    RanchScope scope,
    OfflineFieldQueueData row,
    Object error,
  ) async {
    final failure = error is RanchFailure ? error : null;
    if (failure != null &&
        (_denied(failure) ||
            failure.kind == FailureKind.validation ||
            (failure.kind == FailureKind.conflict &&
                failure.code != 'PHOTO_UPLOAD_MISMATCH'))) {
      await database.blockTaskChanges(
        scope,
        row.targetId,
        failure.code ?? failure.kind.name,
      );
      return true;
    }
    await database.recordFieldRetry(
      scope,
      row.mutationId,
      failure?.code ?? 'TASK_SYNC_RETRY',
    );
    return false;
  }

  Future<bool> _sendTaskBatch(
    RanchScope scope,
    List<_TaskWrite> batch,
    Set<String> blocked,
  ) async {
    var canRerun = true;
    final List results;
    try {
      final response = await client.request(
        'POST',
        '${_tasksPath(scope)}/sync-batch',
        scope: scope,
        body: {
          'items': [for (final write in batch) write.body],
        },
      );
      results = jsonDecode(utf8.decode(response.bodyBytes))['results'] as List;
    } on Object catch (e) {
      for (final write in batch) {
        blocked.add(write.row.targetId);
        if (!await _taskFailure(scope, write.row, e)) canRerun = false;
      }
      return canRerun;
    }
    for (var i = 0; i < batch.length; i++) {
      final write = batch[i];
      final row = write.row;
      final entries = results.whereType<Map>().where(
        (r) => r['index'] == i && r['id'] == row.targetId,
      );
      final result = entries.length == 1 ? entries.single : null;
      final code = result?['error'];
      final task = result?['task'];
      if (code != null ||
          task is! Map<String, dynamic> ||
          task['id'] != row.targetId ||
          task['ranch_id'] != scope.ranchId ||
          task['status'] != write.body['status'] ||
          task['version'] is! int ||
          !write.keys.every(
            (key) =>
                task['photos'] is List &&
                (task['photos'] as List).contains(key),
          )) {
        blocked.add(row.targetId);
        if (const {
          'TASK_STATE_CONFLICT',
          'TASK_CANCELLED',
          'TASK_DONE',
          'FORBIDDEN',
          'NOT_FOUND',
          'VALIDATION_FAILED',
        }.contains(code)) {
          await database.blockTaskChanges(scope, row.targetId, code as String);
        } else {
          canRerun = false;
          await database.recordFieldRetry(
            scope,
            row.mutationId,
            code is String ? code : 'TASK_ACK_MISSING',
          );
        }
        continue;
      }
      await database.confirmTaskChange(scope, row, task);
      for (final path in write.paths) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } on FileSystemException {
          // 清理失败不能重放已确认的业务操作。
        }
      }
    }
    return canRerun;
  }
}
