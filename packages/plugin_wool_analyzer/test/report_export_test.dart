import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_data/ranch_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('三条已校时记录的缺图提示与检测数据在同一页', () async {
    final records = List.generate(3, (i) {
      final id = '8e23c140-3cd1-4b6a-ab76-212f1af9532$i';
      final tag = '00000000000000$i';
      return LocalWoolRecord(
        recordId: id,
        animalId: tag,
        deviceSn: 'MOXTON-WOOL-SIM-01',
        batchId: 13,
        batchName: '北栏复测',
        record: {
          'record_id': id,
          'animal_id': tag,
          'source': i,
          'time': '2026-01-15 10:0$i:00',
          'measured_at': '2026-01-15T10:0$i:00Z',
          'stats': {'mean': 19.8, 'cv': 16.16},
        },
        statsBins: [2450, ...List.filled(30, 0)],
        distributionBins: [2450, ...List.filled(255, 0)],
        binWidthUm: 2,
        originalCount: 1,
        detailsAvailable: true,
      );
    });
    for (final locale in ['zh-CN', 'en-AU']) {
      final bytes = await const WoolReportExporter().pdf(
        WoolReportDocument(
          title: '北栏复测',
          locale: locale,
          records: records,
          missingPhotoCount: 3,
        ),
      );
      final pages = RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes));
      expect(pages, hasLength(1), reason: locale);
    }
  });

  test('creates an offline PDF with bundled Chinese-capable fonts', () async {
    final bytes = await const WoolReportExporter().pdf(
      WoolReportDocument(
        title: '批次报告',
        locale: 'zh-CN',
        records: const [],
        missingPhotoCount: 1,
      ),
    );

    expect(utf8.decode(bytes.take(4).toList()), '%PDF');
    expect(bytes.length, greaterThan(1000));
  });

  test('long image keeps the missing-photo notice inside the canvas', () async {
    final pages = await const WoolReportExporter().longImages(
      const WoolReportDocument(
        title: '批次报告',
        locale: 'zh-CN',
        records: [],
        missingPhotoCount: 1,
      ),
    );
    final codec = await ui.instantiateImageCodec(
      Uint8List.fromList(pages.single),
    );
    final frame = await codec.getNextFrame();
    final pixels = (await frame.image.toByteData())!.buffer.asUint8List();
    var warningPixels = 0;
    for (var offset = 0; offset < pixels.length; offset += 4) {
      if (pixels[offset] == 0x9c &&
          pixels[offset + 1] == 0x48 &&
          pixels[offset + 2] == 0x2e) {
        warningPixels++;
      }
    }
    frame.image.dispose();
    codec.dispose();
    expect(warningPixels, greaterThan(0));
  });

  test(
    'exports populated bilingual reports without network or photos',
    () async {
      final record = LocalWoolRecord(
        recordId: '8e23c140-3cd1-4b6a-ab76-212f1af95328',
        animalId: '000017',
        deviceSn: 'WA-007',
        batchId: 7,
        batchName: '批次一',
        record: {
          'record_id': '8e23c140-3cd1-4b6a-ab76-212f1af95328',
          'batch_id': 7,
          'animal_id': '000017',
          'source': 0,
          'time': '2026-12-10 10:12:15',
          'stats': {'mean': 19.8, 'cv': 16.16, 'points': 30},
        },
        statsBins: List.generate(
          31,
          (index) => index >= 17 && index <= 22 ? 5 : 0,
        ),
        distributionBins: List.generate(
          256,
          (index) => index >= 8 && index <= 13 ? 5 : 0,
        ),
        binWidthUm: 2,
        originalCount: 1,
        detailsAvailable: true,
      );
      final temporary = LocalWoolRecord(
        recordId: 'b745aa85-3131-48be-9111-5ddcc00b4275',
        animalId: 'TMP-1710000000-2',
        deviceSn: 'WA-007',
        batchId: 7,
        batchName: '批次一',
        record: {
          ...record.record,
          'record_id': 'b745aa85-3131-48be-9111-5ddcc00b4275',
          'animal_id': 'TMP-1710000000-2',
          'source': 2,
          'retest_group': record.recordId,
          'retest_number': 1,
        },
        statsBins: record.statsBins,
        distributionBins: record.distributionBins,
        binWidthUm: 2,
        originalCount: 1,
        detailsAvailable: true,
      );
      expect([record, temporary].earTags, {'000017'});
      expect([record, temporary].temporaryCount, 1);
      final directory = await Directory(
        'build/test_exports',
      ).create(recursive: true);
      for (final locale in ['zh-CN', 'en-AU']) {
        final report = WoolReportDocument(
          title: locale.startsWith('en') ? 'Batch report' : '批次报告',
          locale: locale,
          records: [record, temporary],
          missingPhotoCount: 1,
        );
        expect(
          record.statsBins.fold<int>(0, (sum, count) => sum + count),
          record.record['stats']['points'],
        );
        expect(
          record.distributionBins.fold<int>(0, (sum, count) => sum + count),
          record.record['stats']['points'],
        );
        expect(
          temporary.statsBins.fold<int>(0, (sum, count) => sum + count),
          temporary.record['stats']['points'],
        );
        expect(
          temporary.distributionBins.fold<int>(0, (sum, count) => sum + count),
          temporary.record['stats']['points'],
        );
        final pdf = await const WoolReportExporter().pdf(report);
        final images = await const WoolReportExporter().longImages(report);
        expect(utf8.decode(pdf.take(4).toList()), '%PDF');
        expect(images.single.take(4), [137, 80, 78, 71]);
        await File('${directory.path}/report-$locale.pdf').writeAsBytes(pdf);
        await File(
          '${directory.path}/report-$locale.png',
        ).writeAsBytes(images.single);
      }
      final largePdf = await const WoolReportExporter().pdf(
        WoolReportDocument(
          title: '批次报告',
          locale: 'zh-CN',
          records: List.filled(100, record),
          missingPhotoCount: 100,
        ),
      );
      expect(utf8.decode(largePdf.take(4).toList()), '%PDF');
    },
  );
}
