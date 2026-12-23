import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

void main() {
  test(
    'field mutations keep ranch scope, client UUID and retry state',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      const scope = RanchScope(userId: 'account-a', ranchId: 'ranch-a');
      await database.queueFieldMutation(
        scope,
        mutationId: 'queue-a',
        kind: 'livestock_movement',
        targetId: 'flock-a',
        clientUuid: 'client-a',
        payload: const {
          'client_uuid': 'client-a',
          'event_type': 'BIRTH',
          'headcount_delta': 4,
        },
      );
      expect(
        (await database.pendingFieldMutations(scope)).single.clientUuid,
        'client-a',
      );
      expect(
        await database.pendingFieldMutations(
          const RanchScope(userId: 'account-b', ranchId: 'ranch-a'),
        ),
        isEmpty,
      );
      await database.recordFieldRetry(scope, 'queue-a', 'NETWORK');
      var item = (await database.fieldMutationHistory(scope)).single;
      expect(item.attempts, 1);
      expect(item.status, 'pending');
      await database.finishFieldMutation(scope, 'queue-a', status: 'synced');
      item = (await database.fieldMutationHistory(scope)).single;
      expect(item.status, 'synced');
      expect(await database.pendingFieldMutations(scope), isEmpty);
    },
  );

  test('fixed asset photo paths survive a pending restart state', () async {
    final database = RanchDatabase.memory();
    addTearDown(database.close);
    const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
    await database.queueFieldMutation(
      scope,
      mutationId: 'issue-a',
      kind: 'fixed_asset_issue',
      targetId: 'asset-a',
      clientUuid: 'client-issue-a',
      payload: const {'client_uuid': 'client-issue-a', 'version': 1},
      photoPaths: const ['/private/ranch/photo.jpg'],
    );
    final item = (await database.pendingFieldMutations(scope)).single;
    expect(item.photoPathsJson, '["/private/ranch/photo.jpg"]');
    expect(item.payloadJson, contains('client-issue-a'));
  });
}
