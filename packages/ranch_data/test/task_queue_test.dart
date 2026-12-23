import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

const scope = RanchScope(userId: 'a', ranchId: 'r');
const task = {'id': 'task', 'ranch_id': 'r', 'version': 1, 'status': 'TODO'};

void main() {
  test('断网打卡、完工和 client_uuid 重放按账号和牧场隔离', () async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    await db.saveTasks(scope, [task]);
    Future<void> start() => db.queueTaskChange(
      scope,
      taskId: 'task',
      clientUuid: 'start',
      status: 'IN_PROGRESS',
    );
    Future<void> finish() => db.queueTaskChange(
      scope,
      taskId: 'task',
      clientUuid: 'finish',
      status: 'DONE',
      photoPaths: ['private.jpg'],
      actualQty: 2.5,
      costItems: [
        {
          'item_name': 'Fuel',
          'quantity': 1.5,
          'unit': 'L',
          'unit_cost': 2,
          'total_cost': 3,
        },
      ],
    );
    await expectLater(finish(), throwsA(isA<RanchFailure>()));
    await Future.wait([start(), start()]);
    await finish();
    await db.recordFieldRetry(scope, 'finish', 'NETWORK');
    await finish();
    await expectLater(
      db.queueTaskChange(
        scope,
        taskId: 'task',
        clientUuid: 'finish',
        status: 'DONE',
        actualQty: 4,
      ),
      throwsA(isA<RanchFailure>()),
    );
    final rows = await db.pendingFieldMutations(scope);
    expect(rows, hasLength(2));
    final done = rows.singleWhere((row) => row.clientUuid == 'finish');
    final body = jsonDecode(done.payloadJson);
    expect(body['actual_qty'], 2.5);
    expect(body['cost_items'].single['total_cost'], 3);
    expect(done.attempts, 1);
    for (final other in const [
      RanchScope(userId: 'b', ranchId: 'r'),
      RanchScope(userId: 'a', ranchId: 's'),
    ]) {
      expect(await db.cachedTasks(other), isEmpty);
      expect(await db.pendingFieldMutations(other), isEmpty);
    }
    await db.blockTaskChanges(scope, 'task', 'TASK_STATE_CONFLICT');
    expect(await db.retryFailedFieldMutations(scope), 0);
    expect(await db.pendingFieldMutations(scope), isEmpty);
    expect(
      (await db.fieldMutationHistory(
        scope,
      )).where((row) => row.status == 'failed'),
      hasLength(2),
    );
  });

  test('v3 队列升级保留旧照片，重启可读取任务队列和清单', () async {
    final dir = await Directory.systemTemp.createTemp('task-upgrade-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/ranch.sqlite');
    final db = RanchDatabase.open(file);
    try {
      final schema =
          (await db
                      .customSelect(
                        "SELECT sql FROM sqlite_master WHERE name='offline_field_queue'",
                      )
                      .getSingle())
                  .data['sql']
              as String;
      expect(schema, contains("'task_update'"));
      await db.customStatement('DROP TABLE offline_field_queue');
      await db.customStatement(schema.replaceFirst(",'task_update'", ""));
      await db.queueFieldMutation(
        scope,
        mutationId: 'old',
        kind: 'fixed_asset_issue',
        clientUuid: 'old',
        targetId: 'asset',
        payload: {},
        photoPaths: ['original.jpg'],
      );
      await db.customStatement('PRAGMA user_version=3');
    } finally {
      await db.close();
    }
    final upgraded = RanchDatabase.open(file);
    try {
      await upgraded.saveTasks(scope, [task]);
      await upgraded.queueTaskChange(
        scope,
        taskId: 'task',
        clientUuid: 'start',
        status: 'IN_PROGRESS',
      );
    } finally {
      await upgraded.close();
    }
    final reopened = RanchDatabase.open(file);
    addTearDown(reopened.close);
    expect(await reopened.cachedTasks(scope), [task]);
    final rows = await reopened.pendingFieldMutations(scope);
    expect(
      rows.singleWhere((r) => r.kind == 'fixed_asset_issue').photoPathsJson,
      '["original.jpg"]',
    );
    expect(
      rows.singleWhere((r) => r.kind == 'task_update').clientUuid,
      'start',
    );
  });
}
