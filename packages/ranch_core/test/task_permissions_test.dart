import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';

void main() {
  test('任务以 effective_perms 为准，assigned_only 只允许当前账号的任务', () {
    const scope = RanchScope(userId: 'a', ranchId: 'r');
    RanchMembership member(String level, String scope) =>
        RanchMembership.fromJson({
          'ranch': {'id': 'r'},
          'role': 'admin',
          'effective_perms': {
            'task': {'level': level, 'scope': scope},
          },
        });
    const mine = {'ranch_id': 'r', 'assignee_user_id': 'a'};
    const other = {'ranch_id': 'r', 'assignee_user_id': 'b'};
    final operator = member('operate', 'assigned_only');
    expect(operator.canOperateTasks, isTrue);
    expect(operator.canSeeTask(scope, mine), isTrue);
    expect(operator.canSeeTask(scope, other), isFalse);
    expect(operator.canSeeTask(scope, {'ranch_id': 'r'}), isFalse);
    expect(operator.canSeeTask(scope, {...mine, 'ranch_id': 's'}), isFalse);
    expect(member('read', 'all').canSeeTask(scope, other), isTrue);
    expect(member('read', 'all').canOperateTasks, isFalse);
    expect(member('none', 'all').canReadTasks, isFalse);
    expect(member('none', 'all').canSeeTask(scope, mine), isFalse);
  });
}
