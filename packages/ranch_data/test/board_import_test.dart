import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

const scope = RanchScope(userId: 'account', ranchId: 'ranch');
const recordId = '8e23c140-3cd1-4b6a-ab76-212f1af95328';

BoardImport boardImport({String animalId = '000017', int bins = 31}) =>
    BoardImport.fromJson(
      scope: scope,
      deviceSn: 'WA-007',
      item: {
        'batch_name': '批次一',
        'delivery_state': 'MC_SYNC_PENDING',
        'availability': {'details_available': false, 'original_count': 0},
        'record': {
          'record_id': recordId,
          'batch_id': 7,
          'animal_id': animalId,
          'time': '2026-12-10 10:12:15',
          'measured_at': null,
          'mode': 0,
          'source': 0,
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
          'retest_group': null,
          'retest_number': 0,
        },
      },
    );

void main() {
  late RanchDatabase database;
  setUp(() => database = RanchDatabase.memory());
  tearDown(() => database.close());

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
}
