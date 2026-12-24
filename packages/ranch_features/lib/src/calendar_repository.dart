import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'field_photo.dart';
import 'ranch_calendar_page.dart' show parseRanchCalendarResponse;
import 'ranch_database_provider.dart';

class RanchCalendarRepository {
  RanchCalendarRepository(this.database, this.client);
  final RanchDatabase database;
  final CloudHttpClient client;

  String _path(RanchScope scope) =>
      '/ranches/${Uri.encodeComponent(scope.ranchId)}';

  Future<List<Map<String, dynamic>>> load(
    RanchScope scope,
    DateTime from,
    DateTime to,
  ) async {
    final key = 'calendar.${_day(from)}.${_day(to)}';
    try {
      final response = await client.requestV2(
        'GET',
        '${_path(scope)}/calendar?from=${_day(from)}&to=${_day(to)}',
        scope: scope,
      );
      final rows = parseRanchCalendarResponse(jsonDecode(response.body));
      await database.putCloudCache(scope, key, rows);
      return rows;
    } on RanchFailure {
      final cached = await database.readCloudCache(scope, key);
      if (cached is List) return cached.cast<Map<String, dynamic>>();
      rethrow;
    }
  }

  Future<void> add(RanchScope scope, Map<String, dynamic> body) async {
    await database.queueFieldMutation(
      scope,
      mutationId: newFieldUuid(),
      kind: 'farm_note',
      targetId: 'new',
      clientUuid: newFieldUuid(),
      payload: body,
    );
    await sync(scope);
  }

  Future<void> sync(RanchScope scope) async {
    for (final row in (await database.pendingFieldMutations(
      scope,
    )).where((item) => item.kind == 'farm_note')) {
      try {
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final notes =
            (jsonDecode(
                      (await client.requestV2(
                        'GET',
                        '${_path(scope)}/notes',
                        scope: scope,
                      )).body,
                    )
                    as List)
                .cast<Map<String, dynamic>>();
        final exists = notes.any(
          (note) =>
              note['note_date'] == payload['note_date'] &&
              note['note_type'] == payload['note_type'] &&
              note['title'] == (payload['title'] ?? '') &&
              note['content'] == (payload['content'] ?? '') &&
              note['rainfall_mm'] == payload['rainfall_mm'] &&
              note['related_user_id'] == payload['related_user_id'],
        );
        if (!exists) {
          await client.requestV2(
            'POST',
            '${_path(scope)}/notes',
            scope: scope,
            body: payload,
          );
        }
        await database.finishFieldMutation(
          scope,
          row.mutationId,
          status: 'synced',
        );
      } on Object catch (error) {
        await database.recordFieldRetry(
          scope,
          row.mutationId,
          error is RanchFailure
              ? error.code ?? 'NOTE_SYNC_RETRY'
              : 'NOTE_SYNC_RETRY',
        );
        return;
      }
    }
  }

  Future<void> update(RanchScope scope, String id, Map<String, dynamic> body) =>
      client.requestV2(
        'PATCH',
        '${_path(scope)}/notes/${Uri.encodeComponent(id)}',
        scope: scope,
        body: body,
      );

  Future<void> delete(RanchScope scope, String id) => client.requestV2(
    'DELETE',
    '${_path(scope)}/notes/${Uri.encodeComponent(id)}',
    scope: scope,
  );

  String _day(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

final ranchCalendarRepositoryProvider = Provider(
  (ref) => RanchCalendarRepository(
    ref.watch(ranchDatabaseProvider),
    ref.watch(cloudHttpClientProvider),
  ),
);
