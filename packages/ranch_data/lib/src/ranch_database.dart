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
  final Set<String> _leavingAccounts = {};
  final Map<String, int> _accountWriteEpochs = {};
  int accountWriteEpoch(String userId) => _accountWriteEpochs[userId] ?? 0;
  void checkAccountWriteEpoch(String userId, int epoch) {
    _checkAccountWrite(userId);
    if (epoch != accountWriteEpoch(userId)) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'ACCOUNT_OPERATION_CANCELLED',
      );
    }
  }

  void _checkAccountWrite(String userId) {
    if (_leavingAccounts.contains(userId)) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'ACCOUNT_DEPARTURE_IN_PROGRESS',
      );
    }
  }

  Future<void Function()> beginAccountDeparture(String userId) async {
    if (!_leavingAccounts.add(userId)) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'ACCOUNT_DEPARTURE_IN_PROGRESS',
      );
    }
    _accountWriteEpochs[userId] = accountWriteEpoch(userId) + 1;
    try {
      // 排在已发出的事务之后；后续导入在事务入口被拦截。
      await transaction(() async {});
      return () => _leavingAccounts.remove(userId);
    } catch (_) {
      _leavingAccounts.remove(userId);
      rethrow;
    }
  }

  RanchDatabase() : super(driftDatabase(name: 'moxton_ranch'));
  RanchDatabase.memory({bool closeStreamsSynchronously = true})
    : super(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: closeStreamsSynchronously,
        ),
      );
  RanchDatabase.open(File file) : super(NativeDatabase(file));
  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async => migrator.createAll(),
    beforeOpen: (_) async => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<ImportOutcome> persistBoardImport(
    BoardImport item, {
    int? expectedWriteEpoch,
  }) => transaction(() async {
    _checkAccountWrite(item.scope.userId);
    if (expectedWriteEpoch != null) {
      checkAccountWriteEpoch(item.scope.userId, expectedWriteEpoch);
    }
    // 来源以设备与整数批次 ID 定位；可编辑的云端显示名不参与不可变身份比较。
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
      await into(ackQueue).insertOnConflictUpdate(
        AckQueueCompanion.insert(
          accountId: item.scope.userId,
          ranchId: item.scope.ranchId,
          deviceSn: item.deviceSn,
          recordId: item.recordId,
          sourceBatchId: item.sourceBatchId,
          payloadSha256: Value(item.payloadSha256),
        ),
      );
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
    final batch =
        await (select(localBatches)..where(
              (value) =>
                  value.accountId.equals(scope.userId) &
                  value.ranchId.equals(scope.ranchId) &
                  value.deviceSn.equals(row.deviceSn) &
                  value.sourceBatchId.equals(row.sourceBatchId),
            ))
            .getSingle();
    return _record(row, batch);
  }

  Future<List<LocalWoolRecord>> listRecords(
    RanchScope scope, {
    String? batchName,
    String? animalId,
    String? deviceSn,
  }) async {
    final query =
        select(woolRecords).join([
          innerJoin(
            localBatches,
            localBatches.accountId.equalsExp(woolRecords.accountId) &
                localBatches.ranchId.equalsExp(woolRecords.ranchId) &
                localBatches.deviceSn.equalsExp(woolRecords.deviceSn) &
                localBatches.sourceBatchId.equalsExp(woolRecords.sourceBatchId),
          ),
        ])..where(
          woolRecords.accountId.equals(scope.userId) &
              woolRecords.ranchId.equals(scope.ranchId),
        );
    if (batchName != null && batchName.isNotEmpty) {
      query.where(localBatches.batchName.equals(batchName));
    }
    if (animalId != null && animalId.isNotEmpty) {
      query.where(woolRecords.animalId.equals(animalId));
    }
    if (deviceSn != null && deviceSn.isNotEmpty) {
      query.where(woolRecords.deviceSn.equals(deviceSn));
    }
    query.orderBy([OrderingTerm.asc(woolRecords.recordId)]);
    final rows = await query.get();
    return rows
        .map(
          (row) =>
              _record(row.readTable(woolRecords), row.readTable(localBatches)),
        )
        .toList(growable: false);
  }

  Stream<List<LocalWoolRecord>> watchRecords(RanchScope scope) {
    final query =
        select(woolRecords).join([
          innerJoin(
            localBatches,
            localBatches.accountId.equalsExp(woolRecords.accountId) &
                localBatches.ranchId.equalsExp(woolRecords.ranchId) &
                localBatches.deviceSn.equalsExp(woolRecords.deviceSn) &
                localBatches.sourceBatchId.equalsExp(woolRecords.sourceBatchId),
          ),
        ])..where(
          woolRecords.accountId.equals(scope.userId) &
              woolRecords.ranchId.equals(scope.ranchId),
        );
    query.orderBy([OrderingTerm.asc(woolRecords.recordId)]);
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => _record(
              row.readTable(woolRecords),
              row.readTable(localBatches),
            ),
          )
          .toList(growable: false),
    );
  }

  Future<String?> loadBoardSyncCursor(
    RanchScope scope,
    String deviceSn, {
    bool includeDelivered = false,
  }) async {
    final key = _cursorKey(deviceSn, includeDelivered);
    final entry =
        await (select(contractCache)..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId) &
                  row.cacheKey.equals(key),
            ))
            .getSingleOrNull();
    if (entry == null) return null;
    return (jsonDecode(entry.json) as Map<String, dynamic>)['cursor']
        as String?;
  }

  Future<void> saveBoardSyncCursor(
    RanchScope scope,
    String deviceSn,
    String? cursor, {
    bool includeDelivered = false,
  }) async {
    final key = _cursorKey(deviceSn, includeDelivered);
    if (cursor == null) {
      await (delete(contractCache)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.cacheKey.equals(key),
          ))
          .go();
      return;
    }
    await into(contractCache).insertOnConflictUpdate(
      ContractCacheCompanion.insert(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        cacheKey: key,
        json: jsonEncode({'cursor': cursor}),
        cachedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<void> saveBoardPhotoManifest(
    RanchScope scope,
    String recordId,
    List<Map<String, dynamic>> photos,
  ) async {
    await transaction(() async {
      for (final photo in photos) {
        final available = photo['available'] == true;
        final index = photo['photo_index'] as int;
        final variant = photo['variant'] as String;
        final digest = photo['sha256'] as String?;
        final existing =
            await (select(photoIndex)..where(
                  (row) =>
                      row.accountId.equals(scope.userId) &
                      row.ranchId.equals(scope.ranchId) &
                      row.recordId.equals(recordId) &
                      row.photoIndex.equals(index) &
                      row.variant.equals(variant),
                ))
                .getSingleOrNull();
        if (existing?.downloadState == 'cached' &&
            (!available || existing?.sha256 == digest) &&
            existing?.localPath != null) {
          continue;
        }
        await into(photoIndex).insertOnConflictUpdate(
          PhotoIndexCompanion.insert(
            accountId: scope.userId,
            ranchId: scope.ranchId,
            recordId: recordId,
            photoIndex: index,
            variant: variant,
            sha256: Value(digest),
            byteSize: Value(photo['byte_size'] as int?),
            downloadState: Value(available ? 'not_cached' : 'unavailable'),
          ),
        );
      }
    });
  }

  Future<void> markPhotoCached({
    required RanchScope scope,
    required String recordId,
    required int photoIndex,
    required String variant,
    required String path,
    required int byteSize,
    required String sha256,
    int? expectedWriteEpoch,
  }) async {
    _checkAccountWrite(scope.userId);
    if (expectedWriteEpoch != null) {
      checkAccountWriteEpoch(scope.userId, expectedWriteEpoch);
    }
    final updated =
        await (update(this.photoIndex)..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId) &
                  row.recordId.equals(recordId) &
                  row.photoIndex.equals(photoIndex) &
                  row.variant.equals(variant),
            ))
            .write(
              PhotoIndexCompanion(
                localPath: Value(path),
                byteSize: Value(byteSize),
                sha256: Value(sha256),
                downloadState: const Value('cached'),
              ),
            );
    if (updated != 1) {
      throw const RanchFailure(
        FailureKind.notFound,
        code: 'PHOTO_MANIFEST_ENTRY_MISSING',
      );
    }
  }

  Future<List<PhotoIndexData>> listPhotos(RanchScope scope, String recordId) =>
      (select(photoIndex)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.recordId.equals(recordId),
          ))
          .get();

  Future<void> markAckFailed(
    RanchScope scope,
    String deviceSn,
    String recordId,
    String errorCode,
  ) =>
      (update(ackQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.deviceSn.equals(deviceSn) &
                row.recordId.equals(recordId),
          ))
          .write(
            AckQueueCompanion(
              status: const Value('failed'),
              errorCode: Value(errorCode),
            ),
          );

  Future<int> retryFailedAcks(RanchScope scope, String deviceSn) =>
      (update(ackQueue)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.deviceSn.equals(deviceSn) &
                row.status.equals('failed'),
          ))
          .write(
            const AckQueueCompanion(
              status: Value('pending'),
              errorCode: Value(null),
              nextAttemptAt: Value(null),
            ),
          );

  Future<LocalSyncSummary> readSyncSummary(RanchScope scope) async {
    final records =
        await (select(woolRecords)..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId),
            ))
            .get();
    final devices =
        await (select(localDevices)..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId),
            ))
            .get();
    final acks =
        await (select(ackQueue)..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId),
            ))
            .get();
    final cloud =
        await (select(cloudQueue)..where(
              (row) =>
                  row.accountId.equals(scope.userId) &
                  row.ranchId.equals(scope.ranchId),
            ))
            .get();
    return LocalSyncSummary(
      recordCount: records.length,
      uniqueAnimalCount: records.map((row) => row.animalId).toSet().length,
      deviceCount: devices.length,
      pendingAckCount: acks.where((row) => row.status == 'pending').length,
      failedAckCount: acks.where((row) => row.status == 'failed').length,
      pendingCloudCount: cloud.where((row) => row.status != 'synced').length,
    );
  }

  Stream<LocalSyncSummary> watchSyncSummary(RanchScope scope) {
    final parameters = <Variable<Object>>[];
    for (var index = 0; index < 6; index++) {
      parameters
        ..add(Variable<String>(scope.userId))
        ..add(Variable<String>(scope.ranchId));
    }
    return customSelect(
      '''SELECT
        (SELECT COUNT(*) FROM wool_records WHERE account_id = ? AND ranch_id = ?) AS record_count,
        (SELECT COUNT(DISTINCT animal_id) FROM wool_records WHERE account_id = ? AND ranch_id = ?) AS unique_animal_count,
        (SELECT COUNT(*) FROM local_devices WHERE account_id = ? AND ranch_id = ?) AS device_count,
        (SELECT COUNT(*) FROM ack_queue WHERE account_id = ? AND ranch_id = ? AND status = 'pending') AS pending_ack_count,
        (SELECT COUNT(*) FROM ack_queue WHERE account_id = ? AND ranch_id = ? AND status = 'failed') AS failed_ack_count,
        (SELECT COUNT(*) FROM cloud_queue WHERE account_id = ? AND ranch_id = ? AND status <> 'synced') AS pending_cloud_count''',
      variables: parameters,
      readsFrom: {woolRecords, localDevices, ackQueue, cloudQueue},
    ).watch().map((rows) {
      final row = rows.single;
      return LocalSyncSummary(
        recordCount: row.read<int>('record_count'),
        uniqueAnimalCount: row.read<int>('unique_animal_count'),
        deviceCount: row.read<int>('device_count'),
        pendingAckCount: row.read<int>('pending_ack_count'),
        failedAckCount: row.read<int>('failed_ack_count'),
        pendingCloudCount: row.read<int>('pending_cloud_count'),
      );
    });
  }

  static String _cursorKey(String deviceSn, bool includeDelivered) =>
      'board-sync:$deviceSn:${includeDelivered ? 'delivered' : 'pending'}';

  static LocalWoolRecord _record(WoolRecord row, LocalBatche batch) =>
      LocalWoolRecord(
        recordId: row.recordId,
        animalId: row.animalId,
        deviceSn: row.deviceSn,
        batchId: row.sourceBatchId,
        batchName: batch.batchName,
        record: jsonDecode(row.recordJson) as Map<String, dynamic>,
        statsBins: (jsonDecode(row.statsBinsJson) as List).cast<int>(),
        distributionBins: (jsonDecode(row.distributionBinsJson) as List)
            .cast<int>(),
        binWidthUm: row.binWidthUm,
        originalCount: row.originalCount,
        detailsAvailable: row.detailsAvailable,
      );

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

  static bool immutableRecordsEqual(
    Map<String, dynamic> left,
    Map<String, dynamic> right,
  ) => _jsonEqual(left, right);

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

class LocalSyncSummary {
  const LocalSyncSummary({
    required this.recordCount,
    required this.uniqueAnimalCount,
    required this.deviceCount,
    required this.pendingAckCount,
    required this.failedAckCount,
    required this.pendingCloudCount,
  });

  final int recordCount;
  final int uniqueAnimalCount;
  final int deviceCount;
  final int pendingAckCount;
  final int failedAckCount;
  final int pendingCloudCount;
}
