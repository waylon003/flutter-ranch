import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_features/src/ranch_calendar_page.dart';

void main() {
  test('formats ranch calendar dates by locale while API dates stay ISO', () {
    final date = DateTime(2026, 3, 4);
    expect(ranchCalendarDate(date, 'en'), '04/03/2026');
    expect(ranchCalendarDate(date, 'zh'), '2026-03-04');
    expect(
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      '2026-03-04',
    );
  });

  test('filters calendar event types and retains all when unset', () {
    final events = [
      {'type': 'TASK', 'date': '2026-03-04'},
      {'type': 'RAINFALL', 'date': '2026-03-03'},
      {'type': 'NOTE', 'date': '2026-03-02'},
    ];
    expect(filterCalendarEvents(events, null), hasLength(3));
    expect(filterCalendarEvents(events, RanchCalendarType.rainfall), [
      events[1],
    ]);
  });

  test('parses calendar event envelopes and rejects malformed responses', () {
    expect(
      parseRanchCalendarResponse([
        {
          'type': 'TASK',
          'date': '2026-03-04',
          'item': {'id': 'task-1'},
        },
      ]).single['type'],
      'TASK',
    );
    expect(
      () => parseRanchCalendarResponse({'type': 'TASK'}),
      throwsFormatException,
    );
  });

  test('shows quick entry only with task or asset operate permission', () {
    RanchMembership member(Map<String, dynamic> perms) => RanchMembership(
      ranch: const {'id': 'ranch-a', 'name': 'Ranch'},
      role: RanchRole.viewer,
      effectivePerms: perms,
    );
    expect(canCreateRanchCalendarEntry(null), isFalse);
    expect(
      canCreateRanchCalendarEntry(
        member({
          'task': {'level': 'read'},
        }),
      ),
      isFalse,
    );
    expect(
      canCreateRanchCalendarEntry(
        member({
          'task': {'level': 'operate'},
        }),
      ),
      isTrue,
    );
    expect(
      canCreateRanchCalendarEntry(
        member({
          'asset': {'level': 'admin'},
        }),
      ),
      isTrue,
    );
  });
}
