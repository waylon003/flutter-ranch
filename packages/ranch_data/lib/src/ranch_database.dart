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

/// 只读来源以云端批次和原绑定定位，不依赖当前设备或可再次使用的 SN。
class ArchivedWoolBatches extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get batchId => text()();
  TextColumn get deviceId => text()();
  TextColumn get deviceSn => text()();
  TextColumn get batchName => text()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, batchId};
}

class WoolRecords extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get recordId => text()();
  TextColumn get deviceSn => text().nullable()();
  TextColumn get archivedBatchId => text().nullable()();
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
    'CHECK((device_sn IS NULL) <> (archived_batch_id IS NULL))',
    'FOREIGN KEY(account_id,ranch_id,archived_batch_id) REFERENCES archived_wool_batches(account_id,ranch_id,batch_id)',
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

/// 牧场资产、畜群和任务的离线写入队列。照片文件以应用私有目录路径引用。
class OfflineFieldQueue extends Table {
  TextColumn get accountId => text()();
  TextColumn get ranchId => text()();
  TextColumn get mutationId => text()();
  TextColumn get kind => text()();
  TextColumn get targetId => text()();
  TextColumn get clientUuid => text()();
  TextColumn get payloadJson => text()();
  TextColumn get photoPathsJson => text().withDefault(const Constant('[]'))();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get errorCode => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  @override
  Set<Column<Object>> get primaryKey => {accountId, ranchId, mutationId};
  @override
  List<String> get customConstraints => [
    "CHECK(kind IN ('fixed_asset_issue','livestock_movement','task_update','finance_transaction','farm_note'))",
    "CHECK(status IN ('pending','synced','failed'))",
    'UNIQUE(account_id,ranch_id,client_uuid)',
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
    ArchivedWoolBatches,
    WoolRecords,
    AckQueue,
    CloudQueue,
    OfflineFieldQueue,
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

  void checkAccountWrite(String userId) => _checkAccountWrite(userId);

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
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async => migrator.createAll(),
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await transaction(() async {
          await migrator.createTable(archivedWoolBatches);
          await migrator.alterTable(
            TableMigration(
              woolRecords,
              newColumns: [woolRecords.archivedBatchId],
            ),
          );
        });
      }
      if (from < 3) await migrator.createTable(offlineFieldQueue);
      if (from >= 3 && from < 5) {
        await migrator.alterTable(TableMigration(offlineFieldQueue));
      }
      if (from < 6) {
        await migrator.alterTable(TableMigration(offlineFieldQueue));
      }
    },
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

    await _ensureLocalBatch(item);
    await _insertMeasurement(item);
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

  Future<void> _ensureLocalBatch(BoardImport item) async {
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
  }

  Future<void> _insertMeasurement(
    BoardImport item, {
    String? archivedBatchId,
  }) async {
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
        deviceSn: Value(archivedBatchId == null ? item.deviceSn : null),
        archivedBatchId: Value(archivedBatchId),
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
  }

  /// 仅供报告恢复事务调用。既有记录只换来源外键，保留测量、照片与本机队列。
  Future<void> restoreMeasurement(
    BoardImport item, {
    required String cloudBatchId,
    required String? archivedDeviceId,
    required bool exists,
    required bool hasCurrentBinding,
  }) async {
    final scope = item.scope;
    if (archivedDeviceId != null) {
      await into(archivedWoolBatches).insertOnConflictUpdate(
        ArchivedWoolBatchesCompanion.insert(
          accountId: scope.userId,
          ranchId: scope.ranchId,
          batchId: cloudBatchId,
          deviceId: archivedDeviceId,
          deviceSn: item.deviceSn,
          batchName: item.batchName,
        ),
      );
      if (exists) {
        await (update(woolRecords)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.recordId.equals(item.recordId),
            ))
            .write(
              WoolRecordsCompanion(
                deviceSn: const Value(null),
                archivedBatchId: Value(cloudBatchId),
              ),
            );
        // 只移除已无本机记录引用的旧映射，离线待传记录仍保留原始来源。
        final args = [
          Variable(scope.userId),
          Variable(scope.ranchId),
          Variable(item.deviceSn),
        ];
        await customUpdate(
          '''
          DELETE FROM local_batches WHERE account_id=? AND ranch_id=? AND device_sn=? AND source_batch_id=?
          AND NOT EXISTS (SELECT 1 FROM wool_records w WHERE w.account_id=local_batches.account_id
            AND w.ranch_id=local_batches.ranch_id AND w.device_sn=local_batches.device_sn
            AND w.source_batch_id=local_batches.source_batch_id)
        ''',
          variables: [...args, Variable(item.sourceBatchId)],
          updates: {localBatches},
        );
        if (!hasCurrentBinding) {
          // 旧手机可能只有板端导入的本地卡片，尚未缓存过设备列表。
          await (update(localDevices)..where(
                (r) =>
                    r.accountId.equals(scope.userId) &
                    r.ranchId.equals(scope.ranchId) &
                    r.deviceSn.equals(item.deviceSn) &
                    r.productType.equals('wool_analyzer'),
              ))
              .write(const LocalDevicesCompanion(status: Value('unbound')));
          await customUpdate(
            '''
            DELETE FROM local_devices WHERE account_id=? AND ranch_id=? AND device_sn=? AND status='unbound'
            AND NOT EXISTS (SELECT 1 FROM local_batches b WHERE b.account_id=local_devices.account_id
              AND b.ranch_id=local_devices.ranch_id AND b.device_sn=local_devices.device_sn)
          ''',
            variables: args,
            updates: {localDevices},
          );
        }
      }
    } else if (!exists) {
      await _ensureLocalBatch(item);
    }
    if (exists) return;
    await _insertMeasurement(
      item,
      archivedBatchId: archivedDeviceId == null ? null : cloudBatchId,
    );
    await into(cloudQueue).insert(
      CloudQueueCompanion.insert(
        accountId: scope.userId,
        ranchId: scope.ranchId,
        recordId: item.recordId,
        status: const Value('synced'),
      ),
    );
  }

  JoinedSelectStatement<HasResultSet, dynamic> _records(RanchScope scope) =>
      select(woolRecords).join([
          leftOuterJoin(
            localBatches,
            localBatches.accountId.equalsExp(woolRecords.accountId) &
                localBatches.ranchId.equalsExp(woolRecords.ranchId) &
                localBatches.deviceSn.equalsExp(woolRecords.deviceSn) &
                localBatches.sourceBatchId.equalsExp(woolRecords.sourceBatchId),
          ),
          leftOuterJoin(
            archivedWoolBatches,
            archivedWoolBatches.accountId.equalsExp(woolRecords.accountId) &
                archivedWoolBatches.ranchId.equalsExp(woolRecords.ranchId) &
                archivedWoolBatches.batchId.equalsExp(
                  woolRecords.archivedBatchId,
                ),
          ),
        ])
        ..where(
          woolRecords.accountId.equals(scope.userId) &
              woolRecords.ranchId.equals(scope.ranchId),
        )
        ..orderBy([OrderingTerm.asc(woolRecords.recordId)]);

  Future<LocalWoolRecord?> readRecord(RanchScope scope, String recordId) =>
      (_records(scope)..where(woolRecords.recordId.equals(recordId)))
          .map(_record)
          .getSingleOrNull();

  Future<List<LocalWoolRecord>> listRecords(
    RanchScope scope, {
    String? batchName,
    String? animalId,
    String? deviceSn,
  }) {
    final query = _records(scope);
    if (batchName != null && batchName.isNotEmpty) {
      query.where(
        localBatches.batchName.equals(batchName) |
            archivedWoolBatches.batchName.equals(batchName),
      );
    }
    if (animalId != null && animalId.isNotEmpty) {
      query.where(woolRecords.animalId.equals(animalId));
    }
    if (deviceSn != null && deviceSn.isNotEmpty) {
      query.where(
        woolRecords.deviceSn.equals(deviceSn) |
            archivedWoolBatches.deviceSn.equals(deviceSn),
      );
    }
    return query
        .map(_record)
        .get()
        .then(
          (rows) => animalId == null || animalId.isEmpty
              ? rows
              : rows.where((r) => r.isTagged).toList(),
        );
  }

  Stream<List<LocalWoolRecord>> watchRecords(RanchScope scope) =>
      _records(scope).map(_record).watch();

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

  Future<LocalSyncSummary> readSyncSummary(RanchScope scope) =>
      _summary(scope).getSingle();

  Stream<LocalSyncSummary> watchSyncSummary(RanchScope scope) =>
      _summary(scope).watchSingle();

  Selectable<LocalSyncSummary> _summary(RanchScope scope) {
    final parameters = <Variable<Object>>[];
    for (var index = 0; index < 6; index++) {
      parameters
        ..add(Variable<String>(scope.userId))
        ..add(Variable<String>(scope.ranchId));
    }
    return customSelect(
      '''WITH classified AS (
 SELECT *, CASE WHEN json_type(record_json,'\$.source')='integer'
 AND json_extract(record_json,'\$.animal_id')=animal_id AND json_extract(record_json,'\$.record_id')=record_id
 THEN json_extract(record_json,'\$.source') END AS src FROM wool_records WHERE account_id=? AND ranch_id=?
 ) SELECT
        (SELECT COUNT(*) FROM wool_records WHERE account_id = ? AND ranch_id = ?) AS record_count,
        (SELECT COUNT(DISTINCT animal_id) FROM classified WHERE src IN (0,1)) AS unique_animal_count,
        (SELECT COUNT(*) FROM classified WHERE src=2) AS temporary_count,
        (SELECT COUNT(*) FROM local_devices WHERE account_id = ? AND ranch_id = ? AND status <> 'unbound') AS device_count,
        (SELECT COUNT(*) FROM ack_queue JOIN wool_records USING (account_id, ranch_id, record_id, device_sn) WHERE account_id = ? AND ranch_id = ? AND status = 'pending') AS pending_ack_count,
        (SELECT COUNT(*) FROM ack_queue JOIN wool_records USING (account_id, ranch_id, record_id, device_sn) WHERE account_id = ? AND ranch_id = ? AND status = 'failed') AS failed_ack_count,
        (SELECT COUNT(*) FROM cloud_queue WHERE account_id = ? AND ranch_id = ? AND status <> 'synced') AS pending_cloud_count''',
      variables: parameters,
      readsFrom: {woolRecords, localDevices, ackQueue, cloudQueue},
    ).map((row) {
      return LocalSyncSummary(
        recordCount: row.read<int>('record_count'),
        temporaryCount: row.read<int>('temporary_count'),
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

  LocalWoolRecord _record(TypedResult result) {
    final row = result.readTable(woolRecords);
    final archive = result.readTableOrNull(archivedWoolBatches);
    return LocalWoolRecord(
      recordId: row.recordId,
      animalId: row.animalId,
      deviceSn: archive?.deviceSn ?? row.deviceSn!,
      archivedDeviceId: archive?.deviceId,
      cloudBatchId: row.archivedBatchId,
      batchId: row.sourceBatchId,
      batchName: archive?.batchName ?? result.readTable(localBatches).batchName,
      record: jsonDecode(row.recordJson) as Map<String, dynamic>,
      statsBins: (jsonDecode(row.statsBinsJson) as List).cast<int>(),
      distributionBins: (jsonDecode(row.distributionBinsJson) as List)
          .cast<int>(),
      binWidthUm: row.binWidthUm,
      originalCount: row.originalCount,
      detailsAvailable: row.detailsAvailable,
    );
  }

  Future<List<AckQueueData>> pendingAcks(RanchScope scope, String deviceSn) =>
      (select(ackQueue).join([
            // 解绑前的 ACK 证据留在本机，不得通过同 SN 的新绑定发送。
            innerJoin(
              woolRecords,
              woolRecords.accountId.equalsExp(ackQueue.accountId) &
                  woolRecords.ranchId.equalsExp(ackQueue.ranchId) &
                  woolRecords.recordId.equalsExp(ackQueue.recordId) &
                  woolRecords.deviceSn.equalsExp(ackQueue.deviceSn),
              useColumns: false,
            ),
          ])..where(
            ackQueue.accountId.equals(scope.userId) &
                ackQueue.ranchId.equals(scope.ranchId) &
                ackQueue.deviceSn.equals(deviceSn) &
                ackQueue.status.equals('pending'),
          ))
          .map((row) => row.readTable(ackQueue))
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
          .write(
            const CloudQueueCompanion(
              status: Value('synced'),
              errorCode: Value(null),
              attempts: Value(0),
              nextAttemptAt: Value(null),
            ),
          );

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
    required this.temporaryCount,
    required this.deviceCount,
    required this.pendingAckCount,
    required this.failedAckCount,
    required this.pendingCloudCount,
  });

  final int recordCount;
  final int uniqueAnimalCount;
  final int temporaryCount;
  final int deviceCount;
  final int pendingAckCount;
  final int failedAckCount;
  final int pendingCloudCount;
}
