import 'package:drift/drift.dart';
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:ranch_core/ranch_core.dart';
import 'board_import.dart';

part 'ranch_database.g.dart';

class ContractCache extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get cacheKey => text()();
  TextColumn get json => text()();
  DateTimeColumn get cachedAt => dateTime()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, cacheKey};
}

class LocalZones extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get zoneId => text()();
  TextColumn get name => text()();
  TextColumn get boundaryGeoJson => text().nullable()();
  IntColumn get version => integer()();
  DateTimeColumn get updatedAt => dateTime()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, zoneId};
}

class LocalFlocks extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get flockId => text()();
  TextColumn get number => text()();
  TextColumn get name => text()();
  TextColumn get flockType => text().nullable()();
  TextColumn get breed => text().nullable()();
  TextColumn get zoneId => text().nullable()();
  IntColumn get quantity => integer().nullable()();
  TextColumn get healthStatus => text().nullable()();
  TextColumn get status => text()();
  IntColumn get version => integer()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, flockId};
}

class LocalDevices extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get deviceSn => text()();
  TextColumn get productType => text()();
  TextColumn get name => text()();
  TextColumn get zoneId => text().nullable()();
  TextColumn get status => text()();
  DateTimeColumn get updatedAt => dateTime()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, deviceSn};
}

class LocalBatches extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get deviceSn => text()();
  IntColumn get sourceBatchId => integer()();
  TextColumn get batchName => text()();
  TextColumn get cloudBatchId => text().nullable()();
  TextColumn get zoneId => text().nullable()();
  TextColumn get flockId => text().nullable()();
  @override
  Set<Column<Object>> get primaryKey => {
    accountId,
    ranchId,
    deviceSn,
    sourceBatchId,
  };
  @override
  List<String> get customConstraints => [
    'UNIQUE(account_id,ranch_id,device_sn,batch_name)',
    'FOREIGN KEY(account_id,ranch_id,device_sn) REFERENCES local_devices(account_id,ranch_id,device_sn)',
    'FOREIGN KEY(account_id,ranch_id,zone_id) REFERENCES local_zones(account_id,ranch_id,zone_id)',
    'FOREIGN KEY(account_id,ranch_id,flock_id) REFERENCES local_flocks(account_id,ranch_id,flock_id)',
  ];
}

class LocalSheep extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get animalId => text()();
  TextColumn get flockId => text().nullable()();
  DateTimeColumn get firstSeenAt => dateTime().nullable()();
  DateTimeColumn get lastSeenAt => dateTime().nullable()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, animalId};
  @override
  List<String> get customConstraints => [
    'CHECK(length(animal_id) BETWEEN 1 AND 64)',
    'FOREIGN KEY(account_id,ranch_id,flock_id) REFERENCES local_flocks(account_id,ranch_id,flock_id)',
  ];
}

class WoolRecords extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get recordId => text()();
  TextColumn get deviceSn => text()();
  IntColumn get sourceBatchId => integer()();
  TextColumn get animalId => text()();
  TextColumn get recordJson => text()();
  TextColumn get statsBinsJson => text()();
  TextColumn get distributionBinsJson => text()();
  RealColumn get binWidthUm => real()();
  IntColumn get originalCount => integer()();
  BoolColumn get detailsAvailable => boolean()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, recordId};
  @override
  List<String> get customConstraints => [
    'FOREIGN KEY(account_id,ranch_id,device_sn,source_batch_id) REFERENCES local_batches(account_id,ranch_id,device_sn,source_batch_id)',
    'FOREIGN KEY(account_id,ranch_id,animal_id) REFERENCES local_sheep(account_id,ranch_id,animal_id)',
  ];
}

class AckQueue extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get deviceSn => text()();
  TextColumn get recordId => text()();
  IntColumn get sourceBatchId => integer()();
  TextColumn get payloadSha256 => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextAttemptAt => dateTime().nullable()();
  TextColumn get errorCode => text().nullable()();
  @override
  Set<Column<Object>> get primaryKey => {
    accountId,
    ranchId,
    deviceSn,
    recordId,
  };
  @override
  List<String> get customConstraints => [
    "CHECK(status IN ('pending','confirmed','failed'))",
    'FOREIGN KEY(account_id,ranch_id,record_id) REFERENCES wool_records(account_id,ranch_id,record_id)',
  ];
}

class CloudQueue extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get recordId => text()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextAttemptAt => dateTime().nullable()();
  TextColumn get errorCode => text().nullable()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, recordId};
  @override
  List<String> get customConstraints => [
    "CHECK(status IN ('pending','synced','conflict','blocked'))",
    'FOREIGN KEY(account_id,ranch_id,record_id) REFERENCES wool_records(account_id,ranch_id,record_id)',
  ];
}

class PhotoIndex extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get recordId => text()();
  IntColumn get photoIndex => integer()();
  TextColumn get variant => text()();
  TextColumn get tempPath => text().nullable()();
  TextColumn get localPath => text().nullable()();
  IntColumn get byteSize => integer().nullable()();
  TextColumn get sha256 => text().nullable()();
  TextColumn get downloadState =>
      text().withDefault(const Constant('not_cached'))();
  TextColumn get uploadState => text().withDefault(const Constant('pending'))();
  @override
  Set<Column<Object>> get primaryKey => {
    accountId,
    ranchId,
    recordId,
    photoIndex,
    variant,
  };
  @override
  List<String> get customConstraints => [
    'CHECK(photo_index >= 0)',
    "CHECK(variant IN ('preview','original'))",
    'FOREIGN KEY(account_id,ranch_id,record_id) REFERENCES wool_records(account_id,ranch_id,record_id)',
  ];
}

@DriftDatabase(
  tables: [
    ContractCache,
    LocalZones,
    LocalFlocks,
    LocalDevices,
    LocalBatches,
    LocalSheep,
    WoolRecords,
    AckQueue,
    CloudQueue,
    PhotoIndex,
  ],
)
class RanchDatabase extends _$RanchDatabase {
  RanchDatabase() : super(driftDatabase(name: 'moxton_ranch'));
  RanchDatabase.memory() : super(NativeDatabase.memory());
  RanchDatabase.open(File file) : super(NativeDatabase(file));
  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async => migrator.createAll(),
    beforeOpen: (_) async => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<ImportOutcome> persistBoardImport(
    BoardImport item,
  ) => transaction(() async {
    final existing =
        await (select(woolRecords)..where(
              (row) =>
                  row.accountId.equals(item.scope.userId) &
                  row.ranchId.equals(item.scope.ranchId) &
                  row.recordId.equals(item.recordId),
            ))
            .getSingleOrNull();
    if (existing != null) {
      if (existing.deviceSn != item.deviceSn ||
          existing.sourceBatchId != item.sourceBatchId ||
          !_jsonEqual(jsonDecode(existing.recordJson), item.record)) {
        throw const RanchFailure(FailureKind.conflict, code: 'RECORD_CONFLICT');
      }
      return ImportOutcome.duplicate;
    }

    await into(localDevices).insert(
      LocalDevicesCompanion.insert(
        accountId: item.scope.userId,
        ranchId: item.scope.ranchId,
        deviceSn: item.deviceSn,
        productType: 'wool_analyzer',
        name: item.deviceSn,
        status: 'active',
        updatedAt: DateTime.now().toUtc(),
      ),
      mode: InsertMode.insertOrIgnore,
    );
    await into(localBatches).insert(
      LocalBatchesCompanion.insert(
        accountId: item.scope.userId,
        ranchId: item.scope.ranchId,
        deviceSn: item.deviceSn,
        sourceBatchId: item.sourceBatchId,
        batchName: item.batchName,
      ),
      mode: InsertMode.insertOrIgnore,
    );
    await into(localSheep).insert(
      LocalSheepCompanion.insert(
        accountId: item.scope.userId,
        ranchId: item.scope.ranchId,
        animalId: item.animalId,
      ),
      mode: InsertMode.insertOrIgnore,
    );
    final stats = item.record['stats'] as Map<String, dynamic>;
    final distribution = item.record['distribution'] as Map<String, dynamic>;
    await into(woolRecords).insert(
      WoolRecordsCompanion.insert(
        accountId: item.scope.userId,
        ranchId: item.scope.ranchId,
        recordId: item.recordId,
        deviceSn: item.deviceSn,
        sourceBatchId: item.sourceBatchId,
        animalId: item.animalId,
        recordJson: jsonEncode(item.record),
        statsBinsJson: jsonEncode(stats['bins']),
        distributionBinsJson: jsonEncode(distribution['bins']),
        binWidthUm: (distribution['bin_width_um'] as num).toDouble(),
        originalCount: item.availability['original_count'] as int,
        detailsAvailable: item.availability['details_available'] as bool,
      ),
    );
    await into(ackQueue).insert(
      AckQueueCompanion.insert(
        accountId: item.scope.userId,
        ranchId: item.scope.ranchId,
        deviceSn: item.deviceSn,
        recordId: item.recordId,
        sourceBatchId: item.sourceBatchId,
        payloadSha256: Value(item.payloadSha256),
      ),
    );
    await into(cloudQueue).insert(
      CloudQueueCompanion.insert(
        accountId: item.scope.userId,
        ranchId: item.scope.ranchId,
        recordId: item.recordId,
      ),
    );
    return ImportOutcome.inserted;
  });

  Future<LocalWoolRecord?> readRecord(RanchScope scope, String recordId) async {
    final row =
        await (select(woolRecords)..where(
              (record) =>
                  record.accountId.equals(scope.userId) &
                  record.ranchId.equals(scope.ranchId) &
                  record.recordId.equals(recordId),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    return LocalWoolRecord(
      recordId: row.recordId,
      animalId: row.animalId,
      statsBins: (jsonDecode(row.statsBinsJson) as List).cast<int>(),
      distributionBins: (jsonDecode(row.distributionBinsJson) as List)
          .cast<int>(),
      binWidthUm: row.binWidthUm,
      originalCount: row.originalCount,
    );
  }

  Future<List<AckQueueData>> pendingAcks(RanchScope scope, String deviceSn) =>
      (select(ackQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.deviceSn.equals(deviceSn) &
                row.status.equals('pending'),
          ))
          .get();

  Future<void> markAckConfirmed(
    RanchScope scope,
    String deviceSn,
    String recordId,
  ) =>
      (update(ackQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.deviceSn.equals(deviceSn) &
                row.recordId.equals(recordId),
          ))
          .write(const AckQueueCompanion(status: Value('confirmed')));

  Future<void> markCloudSynced(RanchScope scope, String recordId) =>
      (update(cloudQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.recordId.equals(recordId),
          ))
          .write(const CloudQueueCompanion(status: Value('synced')));

  static bool _jsonEqual(Object? left, Object? right) {
    if (left is num && right is num) return left == right;
    if (left is Map && right is Map) {
      if (left.length != right.length ||
          !left.keys.toSet().containsAll(right.keys)) {
        return false;
      }
      return left.keys.every((key) => _jsonEqual(left[key], right[key]));
    }
    if (left is List && right is List) {
      if (left.length != right.length) return false;
      for (var index = 0; index < left.length; index++) {
        if (!_jsonEqual(left[index], right[index])) return false;
      }
      return true;
    }
    return left == right;
  }
}
