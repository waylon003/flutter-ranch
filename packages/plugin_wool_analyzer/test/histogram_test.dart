import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  test('labels bins using the recorded power-of-two step', () {
    expect(distributionBinLabel(0, 2), '0–2 μm');
    expect(distributionBinLabel(8, 2), '16–18 μm');
    expect(distributionBinLabel(255, 8), '2040–2048 μm');
    expect(() => distributionBinLabel(0, 3), throwsArgumentError);
  });

  test('merges 256 bins only when each record has the same step', () {
    final bins = List<int>.filled(256, 0)..[3] = 2;
    final first = DistributionHistogram(binWidthUm: 2, bins: bins);
    final second = DistributionHistogram(
      binWidthUm: 2,
      bins: List<int>.filled(256, 0)..[3] = 5,
    );
    final merged = mergeDistributionHistograms([first, second]);
    expect(merged!.bins, hasLength(256));
    expect(merged.binWidthUm, 2);
    expect(merged.bins[3], 7);
    expect(merged.estimated, isTrue);
    expect(
      mergeDistributionHistograms([
        first,
        DistributionHistogram(binWidthUm: 4, bins: List<int>.filled(256, 0)),
      ]),
      isNull,
    );
  });

  test('长图按画布高度分页，31 条检测的独立分箱在每张图上均可见', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final records = List.generate(
      31,
      (i) => LocalWoolRecord(
        recordId:
            '8e23c140-3cd1-4b6a-ab76-212f1af953${i.toString().padLeft(2, '0')}',
        animalId: '000017-$i',
        deviceSn: 'WA-007',
        batchId: 7,
        batchName: '批次一',
        record: {
          'time': '2026-12-10 10:12:15',
          'stats': {'mean': 19.8, 'cv': 16.16},
        },
        statsBins: List<int>.filled(31, 0)..[i] = 10,
        distributionBins: List<int>.filled(256, 0)..[i] = 10,
        binWidthUm: 2,
        originalCount: 0,
        detailsAvailable: false,
      ),
    );
    final pages = await const WoolReportExporter().longImages(
      WoolReportDocument(title: '耳标历次检测', locale: 'zh-CN', records: records),
    );
    expect(pages, hasLength(3));
    var index = 0;
    for (final page in pages) {
      final codec = await ui.instantiateImageCodec(Uint8List.fromList(page));
      final image = (await codec.getNextFrame()).image;
      try {
        expect(image.width, 1080);
        expect(image.height, lessThanOrEqualTo(8192));
        expect((image.height - 190) % 560, 0);
        final pixels = (await image.toByteData())!;
        final bar = MoxtonReportStyle.bar.toARGB32();
        for (var y = 190; y < image.height; y += 560) {
          // 每条记录只有第 index 根柱非空，逐条检查画布底部和跨页顺序。
          final x = 56 + 30 * index + 10;
          final offset = ((y + 250) * image.width + x) * 4;
          expect(
            pixels.getUint32(offset) >> 8,
            bar & 0xffffff,
            reason: '记录 $index',
          );
          index++;
        }
      } finally {
        image.dispose();
        codec.dispose();
      }
    }
    expect(index, records.length);
  });
}
