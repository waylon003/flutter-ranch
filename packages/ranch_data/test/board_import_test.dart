import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

const scope = RanchScope(userId: 'account', ranchId: 'ranch');
const recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

BoardImport boardImport({
  RanchScope targetScope = scope,
  String animalId = '000017',
  int bins = 31,
  int source = 0,
  String id = recordId,
  String? group,
}) => BoardImport.fromJson(
  scope: targetScope,
  deviceSn: 'WA-007',
  item: {
    'batch_name': '批次一',
    'delivery_state': 'MC_SYNC_PENDING',
    'availability': {'details_available': false, 'original_count': 0},
    'record': {
      'record_id': id,
      'batch_id': 7,
      'animal_id': animalId,
      'time': '2026-12-10 10:12:15',
      'measured_at': null,
      'mode': 0,
      'source': source,
      'unit': 'μm',
      'stats': {
        'mean': 19.8,
        'stddev': 3.2,
        'cv': 16.16,
        'minimum': 18,
        'maximum': 22,
        'median': 20,
        'points': 1,
        'bins': List.generate(bins, (index) => index == 19 ? 1 : 0),
      },
      'distribution': {
        'bin_width_um': 2,
        'bins': List.generate(256, (index) => index == 9 ? 1 : 0),
      },
      'complete': true,
      'requested': 1,
      'captured': 1,
      'analyzed': 1,
      'light': null,
      'comparison_id': '',
      'comparison_round': 0,
      'retest_group': group,
      'retest_number': 0,
    },
  },
);

void main() {
  late RanchDatabase database;
  setUp(() => database = RanchDatabase.memory());
  tearDown(() => database.close());

  test('temporary retest and mixed sources preserve tags and UUIDs', () async {
    for (var i = 0; i < 5; i++) {
      final item = boardImport(
        id: i == 0 ? recordId : '${recordId.substring(0, 35)}$i',
        source: i < 3 ? 2 : i - 3,
        animalId: i == 2 ? 'TMP-2' : '000017',
        group: i == 1 ? recordId : null,
      );
      await database.persistBoardImport(item);
      await database.persistBoardImport(item);
      final summary = await database.readSyncSummary(scope);
      expect(summary.recordCount, i + 1);
      if (i >= 2) expect(summary.temporaryCount, 3);
      if (i >= 2) expect(summary.uniqueAnimalCount, i == 2 ? 0 : 1);
    }
    expect(await database.listRecords(scope, animalId: '000017'), hasLength(2));
  });

  test(
    'historical source uncertainty is visible and excluded from ear-tag totals',
    () async {
      await database.persistBoardImport(boardImport());
      await database.customStatement(
        "UPDATE wool_records SET record_json=json_remove(record_json,'\$.source')",
      );
      final record = (await database.listRecords(scope)).single;
      expect(record.identity, WoolIdentity.review);
      expect(record.animalId, '000017');
      final summary = await database.readSyncSummary(scope);
      expect(summary.recordCount, 1);
      expect(summary.uniqueAnimalCount, 0);
      expect(summary.temporaryCount, 0);
      expect((await database.select(database.localSheep).get()), hasLength(1));
    },
  );

  test('remote photo cleanup preserves the validated local cache', () async {
    await database.persistBoardImport(boardImport());
    await database.saveBoardPhotoManifest(scope, recordId, [
      {
        'photo_index': 0,
        'variant': 'preview',
        'available': true,
        'sha256': '0' * 64,
        'byte_size': 123,
      },
    ]);
    await database.markPhotoCached(
      scope: scope,
      recordId: recordId,
      photoIndex: 0,
      variant: 'preview',
      path: 'photo.jpg',
      byteSize: 123,
      sha256: '0' * 64,
    );
    await database.saveBoardPhotoManifest(scope, recordId, [
      {'photo_index': 0, 'variant': 'preview', 'available': false},
    ]);
    final photo = (await database.listPhotos(scope, recordId)).single;
    expect(photo.downloadState, 'cached');
    expect(photo.localPath, 'photo.jpg');
    expect(photo.sha256, '0' * 64);
    expect(photo.byteSize, 123);
  });

  test('failed queue write rolls back import and never exposes an ACK', () async {
    await database.customStatement(
      'CREATE TRIGGER fail_cloud BEFORE INSERT ON cloud_queue BEGIN SELECT RAISE(ABORT, "write failed"); END',
    );
    await expectLater(
      database.persistBoardImport(boardImport()),
      throwsA(isA<Exception>()),
    );
    expect(await database.pendingAcks(scope, 'WA-007'), isEmpty);
    expect(await database.select(database.cloudQueue).get(), isEmpty);
    expect(await database.select(database.localBatches).get(), isEmpty);
    expect(await database.select(database.localSheep).get(), isEmpty);
    expect(await database.select(database.woolRecords).get(), isEmpty);
  });

  test(
    'duplicate UUID is idempotent and conflicting immutable content is rejected',
    () async {
      expect(
        await database.persistBoardImport(boardImport()),
        ImportOutcome.inserted,
      );
      expect(
        await database.persistBoardImport(boardImport()),
        ImportOutcome.duplicate,
      );
      expect(await database.select(database.localBatches).get(), hasLength(1));
      expect(await database.select(database.localSheep).get(), hasLength(1));
      expect(await database.pendingAcks(scope, 'WA-007'), hasLength(1));
      expect(await database.select(database.cloudQueue).get(), hasLength(1));
      await expectLater(
        database.persistBoardImport(boardImport(animalId: '000018')),
        throwsA(
          isA<RanchFailure>().having((e) => e.code, 'code', 'RECORD_CONFLICT'),
        ),
      );
    },
  );

  test(
    'keeps leading zero ear tags, 31/256 bins and account isolation',
    () async {
      await database.persistBoardImport(boardImport());
      final sheep = await database.select(database.localSheep).getSingle();
      final record = await database.readRecord(scope, recordId);
      expect(sheep.animalId, '000017');
      expect(record!.statsBins, hasLength(31));
      expect(record.distributionBins, hasLength(256));
      expect(record.binWidthUm, 2);
      expect(
        await database.readRecord(
          const RanchScope(userId: 'other', ranchId: 'ranch'),
          recordId,
        ),
        isNull,
      );
      expect(() => boardImport(bins: 30), throwsFormatException);
      expect(() => boardImport(animalId: ' 000017'), throwsFormatException);
    },
  );

  test(
    'failed ACKs can be retried and update the local sync summary',
    () async {
      await database.persistBoardImport(boardImport());
      await database.markAckFailed(scope, 'WA-007', recordId, 'DEVICE_BUSY');
      final failed = await database.readSyncSummary(scope);
      expect(failed.failedAckCount, 1);
      expect(failed.recordCount, 1);
      expect(failed.uniqueAnimalCount, 1);
      expect(await database.retryFailedAcks(scope, 'WA-007'), 1);
      expect(await database.pendingAcks(scope, 'WA-007'), hasLength(1));
      final retry = await database.readSyncSummary(scope);
      expect(retry.failedAckCount, 0);
      expect(retry.pendingAckCount, 1);
    },
  );

  test(
    'cached photo index requires a matching committed manifest entry',
    () async {
      await database.persistBoardImport(boardImport());
      await expectLater(
        database.markPhotoCached(
          scope: scope,
          recordId: recordId,
          photoIndex: 0,
          variant: 'preview',
          path: 'photo.jpg',
          byteSize: 1,
          sha256: '0' * 64,
        ),
        throwsA(
          isA<RanchFailure>().having(
            (failure) => failure.code,
            'code',
            'PHOTO_MANIFEST_ENTRY_MISSING',
          ),
        ),
      );
      expect(await database.listPhotos(scope, recordId), isEmpty);
    },
  );

  test(
    'server rejection keeps ACK retryable without changing the record',
    () async {
      await database.persistBoardImport(boardImport());
      final failureSummary = database
          .watchSyncSummary(scope)
          .firstWhere((summary) => summary.failedAckCount == 1);
      await database.markAckFailed(scope, 'WA-007', recordId, 'DEVICE_BUSY');
      expect((await failureSummary).pendingAckCount, 0);
      final before = await database.readRecord(scope, recordId);
      final retrySummary = database
          .watchSyncSummary(scope)
          .firstWhere((summary) => summary.failedAckCount == 0);
      expect(await database.retryFailedAcks(scope, 'WA-007'), 1);
      final updated = await retrySummary;
      expect(updated.pendingAckCount, 1);
      expect(await database.pendingAcks(scope, 'WA-007'), hasLength(1));
      final after = await database.readRecord(scope, recordId);
      expect(after!.record, before!.record);
      expect(after.animalId, '000017');
    },
  );

  test(
    'accepts unknown fields, uppercase payload_sha256 and normalizes um unit',
    () {
      final parsed = BoardImport.fromJson(
        scope: scope,
        deviceSn: 'WA-007',
        item: {
          'batch_name': '批次一',
          'delivery_state': 'MC_SYNC_PENDING',
          'payload_sha256': 'ABCDEF' * 10 + '1234',
          'extra_top': true,
          'availability': {
            'details_available': false,
            'original_count': 0,
            'extra_avail': 1,
          },
          'record': {
            'record_id': recordId,
            'batch_id': 7,
            'animal_id': '000017',
            'time': '2026-12-10 10:12:15',
            'measured_at': null,
            'mode': 0,
            'source': 0,
            'unit': 'um',
            'extra_record': 'ignored',
            'stats': {
              'mean': 19.8,
              'stddev': 3.2,
              'cv': 16.16,
              'minimum': 18,
              'maximum': 22,
              'median': 20,
              'points': 1,
              'bins': List.generate(31, (index) => index == 19 ? 1 : 0),
              'extra_stats': 0,
            },
            'distribution': {
              'bin_width_um': 2,
              'bins': List.generate(256, (index) => index == 9 ? 1 : 0),
              'extra_dist': 0,
            },
            'complete': true,
            'requested': 1,
            'captured': 1,
            'analyzed': 1,
            'light': null,
            'comparison_id': '',
            'comparison_round': 0,
            'retest_group': null,
            'retest_number': 0,
          },
        },
      );
      expect(parsed.record['unit'], 'μm');
      expect(parsed.payloadSha256, 'ABCDEF' * 10 + '1234');
    },
  );
}
