import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/cloud_runtime.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';

const _scope = RanchScope(userId: 'member', ranchId: 'east');
const _recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

RanchMembership _membership(RanchRole role) =>
    RanchMembership(ranch: const {'id': 'east', 'name': 'East'}, role: role);

class _MembershipServer extends RanchIdentityController {
  _MembershipServer(super.ref);
  RanchRole role = RanchRole.viewer;

  @override
  Future<void> refreshMemberships() async {
    ref.read(ranchCloudPausedRanchesProvider.notifier).state = {};
    ref.read(ranchMembershipsProvider.notifier).state = [_membership(role)];
  }
}

void main() {
  testWidgets('多模块写权限每轮只同步一次，保留业务失败，网络故障等待下轮', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    const member = RanchMembership(
      ranch: {'id': 'east'},
      role: RanchRole.viewer,
      effectivePerms: {
        'task': {'level': 'operate', 'scope': 'all'},
        'asset': {'level': 'operate'},
        'finance': {'level': 'operate'},
      },
    );
    for (final id in ['conflict', 'offline']) {
      await db.queueFieldMutation(
        _scope,
        mutationId: id,
        kind: 'livestock_movement',
        targetId: id,
        clientUuid: id,
        payload: {'client_uuid': id},
      );
    }
    final calls = <String>[];
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((req) async {
        final id = jsonDecode(req.body)['client_uuid'] as String;
        calls.add(id);
        if (id == 'conflict') {
          return http.Response('{"code":"FLOCK_IN_WITHHOLDING"}', 409);
        }
        throw http.ClientException('offline');
      }),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          woolDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(client),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: _scope.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          ranchMembershipsProvider.overrideWith((_) => [member]),
        ],
        child: const RanchCloudRuntime(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();
    expect(calls, ['conflict', 'offline']);
    expect((await db.fieldMutation(_scope, 'conflict'))?.status, 'failed');
    expect((await db.fieldMutation(_scope, 'offline'))?.attempts, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('只有任务操作权也能后台同步，成员移除后保留未确认记录', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    const member = RanchMembership(
      ranch: {'id': 'east'},
      role: RanchRole.viewer,
      effectivePerms: {
        'task': {'level': 'operate', 'scope': 'assigned_only'},
      },
    );
    const task = {
      'id': 'job',
      'ranch_id': 'east',
      'assignee_user_id': 'member',
      'status': 'TODO',
      'version': 1,
    };
    await db.saveTasks(_scope, [task]);
    await db.queueTaskChange(
      _scope,
      taskId: 'job',
      clientUuid: 'start',
      status: 'IN_PROGRESS',
    );
    final calls = <String>[];
    final client = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        calls.add(request.url.path);
        return http.Response(
          jsonEncode({
            'results': [
              {
                'index': 0,
                'id': 'job',
                'task': {...task, 'status': 'IN_PROGRESS', 'version': 2},
              },
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        woolDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        ranchAuthSessionProvider.overrideWith(
          (_) => RanchAuthSession(
            userId: 'member',
            accessToken: 'token',
            expiresAt: DateTime.utc(2100),
          ),
        ),
        ranchMembershipsProvider.overrideWith((_) => [member]),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const RanchCloudRuntime(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();
    expect(calls, ['/api/v1/ranches/east/tasks/sync-batch']);
    expect(await db.pendingFieldMutations(_scope), isEmpty);
    await db.queueTaskChange(
      _scope,
      taskId: 'job',
      clientUuid: 'finish',
      status: 'DONE',
      photoPaths: ['private.jpg'],
    );
    container.read(ranchMembershipsProvider.notifier).state = [];
    await tester.pump();
    final row = (await db.fieldMutationHistory(
      _scope,
    )).singleWhere((r) => r.clientUuid == 'finish');
    expect(row.status, 'failed');
    expect(row.photoPathsJson, '["private.jpg"]');
    expect(await db.cachedTasks(_scope), isEmpty);
    expect(calls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('缓存和只读角色不能解锁，周期核对恢复写权后继续，降级后重新暂停', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    await db.persistBoardImport(
      const BoardImport(
        scope: _scope,
        deviceSn: 'WA-001',
        batchName: 'A3',
        recordId: _recordId,
        sourceBatchId: 1,
        animalId: '000017',
        record: {
          'stats': {
            'bins': [1],
          },
          'distribution': {
            'bin_width_um': 1,
            'bins': [1],
          },
        },
        availability: {'details_available': false, 'original_count': 0},
      ),
    );
    await db.updateCloudTask(
      _scope,
      _recordId,
      status: 'blocked',
      code: 'FORBIDDEN',
    );
    final client = CloudHttpClient(Uri.parse('https://cloud.invalid'));
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        ranchIdentityControllerProvider.overrideWith(_MembershipServer.new),
        woolDatabaseProvider.overrideWithValue(db),
        cloudHttpClientProvider.overrideWithValue(client),
        ranchAuthSessionProvider.overrideWith(
          (_) => RanchAuthSession(
            userId: _scope.userId,
            accessToken: 'token',
            expiresAt: DateTime.utc(2100),
          ),
        ),
        ranchCloudPausedRanchesProvider.overrideWith((_) => {_scope}),
      ],
    );
    addTearDown(container.dispose);
    final server =
        container.read(ranchIdentityControllerProvider) as _MembershipServer;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const RanchCloudRuntime(child: SizedBox.shrink()),
      ),
    );
    container.read(ranchMembershipsProvider.notifier).state = [
      _membership(RanchRole.operator),
    ];
    await tester.pump();
    Future<CloudQueueData> task() async => (await db.cloudTasks(_scope)).single;
    expect((await task()).errorCode, 'FORBIDDEN');

    await tester.pump(const Duration(seconds: 20));
    expect(
      container.read(ranchMembershipsProvider).single.role,
      RanchRole.viewer,
    );
    expect((await task()).status, 'blocked');

    server.role = RanchRole.operator;
    await tester.pump(const Duration(seconds: 20));
    expect((await task()).status, 'pending');
    server.role = RanchRole.viewer;
    await tester.pump(const Duration(seconds: 20));
    expect((await task()).errorCode, 'FORBIDDEN');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
