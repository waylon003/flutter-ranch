import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

final ranchDatabaseProvider = Provider<RanchDatabase>(
  (ref) => throw StateError('Override ranchDatabaseProvider in the host app.'),
);

final ranchLocalSummaryProvider = StreamProvider.autoDispose
    .family<LocalSyncSummary, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchSyncSummary(scope),
    );

/// 只读呈现既有账号与牧场范围的缓存。
final ranchCachedZonesProvider = StreamProvider.autoDispose
    .family<List<LocalZone>, RanchScope>((ref, scope) {
      final database = ref.watch(ranchDatabaseProvider);
      return (database.select(database.localZones)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId),
          ))
          .watch();
    });

final ranchCachedDevicesProvider = StreamProvider.autoDispose
    .family<List<LocalDevice>, RanchScope>((ref, scope) {
      final database = ref.watch(ranchDatabaseProvider);
      return (database.select(database.localDevices)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.status.isNotValue('unbound'),
          ))
          .watch();
    });
