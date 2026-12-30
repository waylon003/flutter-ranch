import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:ranch_core/ranch_core.dart';

import 'ranch_database.dart';

typedef AssetRows = List<Map<String, dynamic>>;

class AssetSnapshot {
  const AssetSnapshot(this.assets, this.flocks, this.zones, this.enterprises);

  final AssetRows assets, flocks, zones, enterprises;

  String encode() => jsonEncode({
    'assets': [
      for (final row in assets)
        {
          ...row,
          // 仅保留持久对象键，禁止缓存临时链接。
          'photos': (row['photos'] as List? ?? const [])
              .map(photoObjectKey)
              .whereType<String>()
              .where((key) => !key.contains('://') && !key.contains('?'))
              .toList(),
        },
    ],
    'flocks': flocks,
    'zones': zones,
    'enterprises': enterprises,
  });

  factory AssetSnapshot.decode(String value) {
    final json = jsonDecode(value) as Map;
    AssetRows rows(String name) =>
        (json[name] as List).cast<Map<String, dynamic>>().toList();
    return AssetSnapshot(
      rows('assets'),
      rows('flocks'),
      rows('zones'),
      rows('enterprises'),
    );
  }
}

String? photoObjectKey(Object? raw) {
  final key = raw is Map ? raw['object_key'] ?? raw['url'] : raw;
  return key is String && key.isNotEmpty ? key : null;
}

const _assetKey = 'fixed-assets.v1';

extension AssetSnapshotStore on RanchDatabase {
  Future<AssetSnapshot?> readAssets(RanchScope scope) async {
    final row =
        await (select(contractCache)..where(
              (c) =>
                  c.accountId.equals(scope.userId) &
                  c.ranchId.equals(scope.ranchId) &
                  c.cacheKey.equals(_assetKey),
            ))
            .getSingleOrNull();
    return row == null ? null : AssetSnapshot.decode(row.json);
  }

  Future<void> saveAssets(RanchScope scope, AssetSnapshot snapshot) async {
    checkAccountWrite(scope.userId);
    await into(contractCache).insertOnConflictUpdate(
      ContractCacheCompanion.insert(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        cacheKey: _assetKey,
        json: snapshot.encode(),
        cachedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<void> clearAssets(String accountId, {String? ranchId}) async {
    await (delete(contractCache)..where(
          (c) =>
              c.accountId.equals(accountId) &
              c.cacheKey.equals(_assetKey) &
              (ranchId == null
                  ? const Constant(true)
                  : c.ranchId.equals(ranchId)),
        ))
        .go();
  }
}
