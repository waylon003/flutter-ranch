import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_data/ranch_data.dart';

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

  test('long image export splits reports at the safe page size', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final record = LocalWoolRecord(
      recordId: '8e23c140-3cd1-4b6a-ab76-212f1af95328',
      animalId: '000017',
      deviceSn: 'WA-007',
      batchId: 7,
      batchName: '批次一',
      record: {
        'time': '2026-12-10 10:12:15',
        'stats': {'mean': 19.8, 'cv': 16.16},
      },
      statsBins: List<int>.filled(31, 0),
      distributionBins: List<int>.filled(256, 0),
      binWidthUm: 2,
      originalCount: 0,
      detailsAvailable: false,
    );
    final pages = await const WoolReportExporter().longImages(
      WoolReportDocument(
        title: '耳标历次检测',
        locale: 'zh-CN',
        records: List.filled(31, record),
      ),
    );
    expect(pages, hasLength(2));
    expect(pages.every((page) => page.length > 1000), isTrue);
    expect(pages.every((page) => page[0] == 0x89 && page[1] == 0x50), isTrue);
  });
}
