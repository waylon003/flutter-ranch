import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'ranch_calendar_page.dart' show parseRanchCalendarResponse;
import 'ranch_database_provider.dart';

class RanchCalendarRepository {
  RanchCalendarRepository(this.database, this.client, this._sync);
  final RanchFieldMutationSync _sync;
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
      final response = await client.request(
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

  Future<OfflineFieldQueueData?> add(
    RanchScope scope,
    Map<String, dynamic> body,
  ) => _sync.submit(
    scope,
    kind: 'farm_note',
    targetId: 'new',
    clientUuid: newFieldUuid(),
    payload: body,
  );

  Future<void> update(RanchScope scope, String id, Map<String, dynamic> body) =>
      client.request(
        'PATCH',
        '${_path(scope)}/notes/${Uri.encodeComponent(id)}',
        scope: scope,
        body: body,
      );

  Future<void> delete(RanchScope scope, String id) => client.request(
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
    ref.watch(ranchFieldMutationSyncProvider),
  ),
);
