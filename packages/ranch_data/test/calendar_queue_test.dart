import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

void main() {
  test(
    'persists queued note, leave, and rainfall payloads in ranch scope',
    () async {
      final db = RanchDatabase.memory();
      addTearDown(db.close);
      const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
      for (final entry in [
        {'note_type': 'NOTE', 'title': 'Gate check'},
        {'note_type': 'LEAVE', 'title': 'Annual leave'},
        {'note_type': 'RAINFALL', 'rainfall_mm': 0.0},
      ]) {
        await db.queueFieldMutation(
          scope,
          mutationId: 'mutation-${entry['note_type']}',
          kind: 'farm_note',
          targetId: 'new',
          clientUuid: 'client-${entry['note_type']}',
          payload: {'note_date': '2026-12-24', 'content': '', ...entry},
        );
      }
      final rows = await db.pendingFieldMutations(scope);
      expect(rows, hasLength(3));
      expect(
        rows.map((row) => jsonDecode(row.payloadJson)['note_type']),
        containsAll(['NOTE', 'LEAVE', 'RAINFALL']),
      );
      await db.finishFieldMutation(
        scope,
        rows.first.mutationId,
        status: 'synced',
      );
      expect(await db.pendingFieldMutations(scope), hasLength(2));
    },
  );
}
