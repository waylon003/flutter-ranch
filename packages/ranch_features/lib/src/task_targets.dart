import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'ranch_database_provider.dart';

final farmTasksProvider = StreamProvider.autoDispose
    .family<List<Map<String, dynamic>>, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchTasks(scope),
    );
final _flocks = StreamProvider.autoDispose
    .family<Map<String, LocalFlock>, RanchScope>((ref, scope) {
      final db = ref.watch(ranchDatabaseProvider);
      return (db.select(db.localFlocks)..where(
            (f) =>
                f.accountId.equals(scope.userId) &
                f.ranchId.equals(scope.ranchId),
          ))
          .watch()
          .map((rows) => {for (final f in rows) f.flockId: f});
    });

// 设备任务保存的是云端 ID，本地设备表以序列号为键。只订阅目标相关的缓存。
final _targetCache = StreamProvider.autoDispose
    .family<Map<(String, String), _CachedTarget>, RanchScope>((ref, scope) {
      final db = ref.watch(ranchDatabaseProvider);
      return (db.select(db.contractCache)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.cacheKey.isIn([
                  'fixed-assets.v1',
                  'zone-map-summary:${scope.ranchId}',
                  'cloud:devices',
                  'cloud:flocks',
                  'cloud:fixed-assets',
                  'cloud:fixed_assets',
                ]),
          ))
          .watch()
          .map((rows) {
            final values = <(String, String), _CachedTarget>{};
            void add(String type, Object? items, {String? zoneId}) {
              if (items is! List) return;
              for (final item in items.whereType<Map>()) {
                final id = item['id'];
                if (id is! String ||
                    id.isEmpty ||
                    item['status'] == 'unbound') {
                  continue;
                }
                values[(type, id)] = (
                  name: item['name'] as String?,
                  zoneId: zoneId ?? item['zone_id'] as String?,
                  serial: item['device_sn'] as String?,
                  quantity: (item['quantity'] as num?)?.toInt(),
                );
              }
            }

            for (final row
                in rows..sort((a, b) => a.cachedAt.compareTo(b.cachedAt))) {
              final data = jsonDecode(row.json);
              if (row.cacheKey == 'fixed-assets.v1' && data is Map) {
                add('FIXED_ASSET', data['assets']);
                add('FLOCK', data['flocks']);
              } else if (row.cacheKey.startsWith('zone-map-summary:') &&
                  data is Map) {
                add('DEVICE', data['devices']);
                for (final zone
                    in (data['zones'] as List? ?? []).whereType<Map>()) {
                  add('FLOCK', zone['flocks'], zoneId: zone['id'] as String?);
                }
              } else {
                add(switch (row.cacheKey) {
                  'cloud:devices' => 'DEVICE',
                  'cloud:flocks' => 'FLOCK',
                  _ => 'FIXED_ASSET',
                }, data);
              }
            }
            return values;
          });
    });

typedef _CachedTarget = ({
  String? name,
  String? zoneId,
  String? serial,
  int? quantity,
});
typedef TaskTarget = ({String? name, String? zoneId, int? quantity});

/// 地图和任务清单共用当前账号、牧场的目标关系，不用名称猜测分区。
final taskTargetsProvider = Provider.autoDispose
    .family<Map<String, TaskTarget>, RanchScope>((ref, scope) {
      final member = ref.watch(activeRanchMembershipProvider);
      if (member == null ||
          !member.canReadTasks ||
          ref.watch(activeRanchScopeProvider) != scope) {
        return {};
      }
      final tasks = (ref.watch(farmTasksProvider(scope)).valueOrNull ?? [])
          .where((task) => member.canSeeTask(scope, task));
      final types = tasks.map((t) => t['target_type']).toSet();
      final flocks = types.contains('FLOCK')
          ? ref.watch(_flocks(scope)).valueOrNull
          : null;
      final devices = {
        if (types.contains('DEVICE'))
          for (final d
              in ref.watch(ranchCachedDevicesProvider(scope)).valueOrNull ??
                  const <LocalDevice>[])
            d.deviceSn: d,
      };
      final cache = types.any(const {'DEVICE', 'FLOCK', 'FIXED_ASSET'}.contains)
          ? ref.watch(_targetCache(scope)).valueOrNull
          : null;
      final targets = <String, TaskTarget>{};
      for (final task in tasks) {
        final type = task['target_type'];
        final id = task['target_id'];
        if (id is! String || id.isEmpty) continue;
        final cached = cache?[(type, id)];
        final flock = flocks?[id];
        final device = devices[cached?.serial ?? id];
        final TaskTarget? target = switch (type) {
          'ZONE' => (name: null, zoneId: id, quantity: null),
          'FLOCK' when flock != null => (
            name: cached?.name ?? flock.name,
            zoneId: cached?.zoneId ?? flock.zoneId,
            quantity: cached?.quantity ?? flock.quantity,
          ),
          'DEVICE' when device != null => (
            name: device.name,
            zoneId: device.zoneId,
            quantity: null,
          ),
          'FLOCK' || 'DEVICE' || 'FIXED_ASSET' => (
            name: cached?.name,
            zoneId: cached?.zoneId,
            quantity: cached?.quantity,
          ),
          _ => null,
        };
        if (target != null) targets[task['id'] as String] = target;
      }
      return targets;
    });

int taskOverdueDays(Map<String, dynamic> task, DateTime today) {
  final raw = task['planned_date'];
  final date = raw is String ? DateTime.tryParse(raw) : null;
  if (date == null) return 0;
  final planned = DateTime.utc(date.year, date.month, date.day);
  return today.isAfter(planned) ? today.difference(planned).inDays : 0;
}
