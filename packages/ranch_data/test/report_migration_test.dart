import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_data/ranch_data.dart';

import 'board_import_test.dart' show boardImport, recordId, scope;

void main() {
  test(
    'v1 upgrade retains local measurements, ACK, upload and original photo references',
    () async {
      final dir = await Directory.systemTemp.createTemp('ranch-v1-');
      final file = File('${dir.path}/v1.sqlite');
      final old = RanchDatabase.open(file);
      try {
        await old.persistBoardImport(boardImport());
        await old.saveBoardPhotoManifest(scope, recordId, [
          {
            'photo_index': 0,
            'variant': 'original',
            'available': true,
            'byte_size': 3,
            'sha256': 'a' * 64,
          },
        ]);
        await old.markPhotoCached(
          scope: scope,
          recordId: recordId,
          photoIndex: 0,
          variant: 'original',
          path: 'saved.jpg',
          byteSize: 3,
          sha256: 'a' * 64,
        );
        // 用升级前的列、主键及两条外键重建 v1 记录表，其余表结构不变。
        await old.customStatement('PRAGMA foreign_keys = OFF');
        await old.customStatement('''
        CREATE TABLE v1_records (
          account_id TEXT NOT NULL, ranch_id TEXT NOT NULL, record_id TEXT NOT NULL,
          device_sn TEXT NOT NULL, source_batch_id INTEGER NOT NULL, animal_id TEXT NOT NULL,
          record_json TEXT NOT NULL, stats_bins_json TEXT NOT NULL, distribution_bins_json TEXT NOT NULL,
          bin_width_um REAL NOT NULL, original_count INTEGER NOT NULL, details_available INTEGER NOT NULL,
          PRIMARY KEY(account_id,ranch_id,record_id),
          FOREIGN KEY(account_id,ranch_id,device_sn,source_batch_id) REFERENCES local_batches(account_id,ranch_id,device_sn,source_batch_id),
          FOREIGN KEY(account_id,ranch_id,animal_id) REFERENCES local_sheep(account_id,ranch_id,animal_id))
      ''');
        await old.customStatement(
          '''INSERT INTO v1_records SELECT account_id,ranch_id,record_id,device_sn,
        source_batch_id,animal_id,record_json,stats_bins_json,distribution_bins_json,bin_width_um,
        original_count,details_available FROM wool_records''',
        );
        await old.customStatement('DROP TABLE wool_records');
        await old.customStatement(
          'ALTER TABLE v1_records RENAME TO wool_records',
        );
        await old.customStatement('DROP TABLE archived_wool_batches');
        await old.customStatement('PRAGMA user_version = 1');
      } finally {
        await old.close();
      }
      final upgraded = RanchDatabase.open(file);
      try {
        expect(
          (await upgraded.readRecord(scope, recordId))!.record,
          boardImport().record,
        );
        expect(
          (await upgraded.pendingAcks(scope, 'WA-007')).single.recordId,
          recordId,
        );
        expect((await upgraded.cloudTasks(scope)).single.status, 'pending');
        expect(
          (await upgraded.listPhotos(scope, recordId)).single.localPath,
          'saved.jpg',
        );
        expect(
          (await upgraded.pendingAccountBackup(scope.userId)).originals,
          1,
        );
        expect(
          await upgraded.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
      } finally {
        await upgraded.close();
        await file.delete();
        await dir.delete();
      }
    },
  );
}
