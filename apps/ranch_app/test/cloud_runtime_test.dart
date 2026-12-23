import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_app/cloud_runtime.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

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
