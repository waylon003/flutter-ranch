import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

Future<void>? _imageFontLoading;

class WoolReportDocument {
  const WoolReportDocument({
    required this.title,
    required this.locale,
    required this.records,
    this.missingPhotoCount = 0,
    this.photosByRecordId = const {},
  });

  final String title;
  final String locale;
  final List<LocalWoolRecord> records;
  final int missingPhotoCount;
  final Map<String, List<Uint8List>> photosByRecordId;
}

class WoolReportExporter {
  const WoolReportExporter();

  Future<List<int>> pdf(WoolReportDocument report) async {
    final strings = await RanchStrings.loadLocale(report.locale);
    final fontData = await rootBundle.load(
      'packages/plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
    );
    final font = pw.Font.ttf(fontData);
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: pw.ThemeData.withFont(base: font, bold: font),
        build: (context) => [
          pw.Text(
            report.title,
            style: const pw.TextStyle(fontSize: MoxtonReportStyle.pdfTitle),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            strings.text('exportCounts', {
              'tests': report.records.length,
              'temporary': report.records.temporaryCount,
              'tags': report.records.earTags.length,
            }),
          ),
          if (report.missingPhotoCount > 0)
            pw.Container(
              margin: const pw.EdgeInsets.only(top: MoxtonSpacing.iconGap),
              padding: const pw.EdgeInsets.all(MoxtonSpacing.iconGap),
              color: PdfColor.fromInt(MoxtonReportStyle.surface.toARGB32()),
              child: pw.Text(
                strings.text('imagesNotDownloaded'),
                style: pw.TextStyle(
                  color: PdfColor.fromInt(MoxtonReportStyle.warning.toARGB32()),
                ),
              ),
            ),
          if (report.records.isEmpty) pw.Text(strings.text('exportNoRecords')),
          for (final record in report.records) ...[
            _pdfMeasurement(strings, record),
            for (final photo in report.photosByRecordId[record.recordId] ?? [])
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 8),
                child: pw.Image(
                  pw.MemoryImage(photo),
                  height: 180,
                  fit: pw.BoxFit.contain,
                ),
              ),
          ],
        ],
      ),
    );
    return document.save();
  }

  /// 空报告仍生成标题页。设备连单条记录都无法完整绘制时返回空列表。
  Future<List<List<int>>> longImages(WoolReportDocument report) async {
    await (_imageFontLoading ??=
        (FontLoader('MoxtonReport')..addFont(
              rootBundle.load(
                'packages/plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
              ),
            ))
            .load());
    const capacity =
        (MoxtonReportStyle.imageMaxHeight -
            MoxtonReportStyle.imageHeaderHeight) ~/
        MoxtonReportStyle.imageRecordHeight;
    final count = report.records.length;
    // 部分设备会静默缩小输出画布。若实际尺寸不足，重新分页以保持页码和记录一致。
    for (var size = capacity; size > 0; size ~/= 2) {
      final total = max(1, (count + size - 1) ~/ size);
      final pages = <List<int>>[];
      for (var i = 0; i < total; i++) {
        final start = i * size;
        final bytes = await _longImagePage(
          report,
          report.records.sublist(start, min(start + size, count)),
          i,
          total,
        );
        if (bytes == null) break;
        pages.add(bytes);
      }
      if (pages.length == total) return pages;
    }
    return const [];
  }

  Future<List<int>?> _longImagePage(
    WoolReportDocument report,
    List<LocalWoolRecord> records,
    int pageIndex,
    int pageCount,
  ) async {
    final strings = await RanchStrings.loadLocale(report.locale);
    const width = MoxtonReportStyle.imageWidth;
    const recordHeight = MoxtonReportStyle.imageRecordHeight;
    const headerHeight = MoxtonReportStyle.imageHeaderHeight;
    final height = headerHeight + recordHeight * records.length;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(MoxtonReportStyle.paper, ui.BlendMode.src);
    _drawText(
      canvas,
      report.title,
      48,
      40,
      MoxtonReportStyle.imageTitle,
      MoxtonReportStyle.ink,
    );
    final uniqueTags = report.records.earTags;
    final counts = strings.text('exportCounts', {
      'tests': report.records.length,
      'tags': uniqueTags.length,
      'temporary': report.records.temporaryCount,
    });
    _drawText(
      canvas,
      counts,
      48,
      100,
      MoxtonReportStyle.imageBody,
      MoxtonReportStyle.secondary,
    );
    if (report.missingPhotoCount > 0) {
      canvas.drawRect(
        const ui.Rect.fromLTWH(32, 136, width - 64, 40),
        ui.Paint()..color = MoxtonReportStyle.surface,
      );
      _drawText(
        canvas,
        strings.text('imagesNotDownloaded'),
        48,
        142,
        MoxtonReportStyle.imageLabel,
        MoxtonReportStyle.warning,
      );
    }
    if (pageCount > 1) {
      final page = '${pageIndex + 1}/$pageCount';
      _drawText(
        canvas,
        page,
        910,
        100,
        MoxtonReportStyle.imageCaption,
        MoxtonReportStyle.secondary,
      );
    }
    for (var index = 0; index < records.length; index++) {
      final record = records[index];
      final cardTop = headerHeight + recordHeight * index;
      final top = cardTop + 120;
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(32, cardTop, width - 64, recordHeight - 24),
          const ui.Radius.circular(MoxtonReportStyle.radius),
        ),
        ui.Paint()..color = MoxtonReportStyle.surface,
      );
      _drawText(
        canvas,
        '${record.batchName} · ${record.deviceSn}',
        56,
        cardTop + 18,
        MoxtonReportStyle.imageLabel,
        MoxtonReportStyle.secondary,
      );
      final timeLabel = record.record['measured_at'] == null
          ? strings.text('exportUncalibrated')
          : '';
      _drawText(
        canvas,
        "${record.record['time'] ?? '—'} $timeLabel  ·  ${strings.text('reportRecordId', {'id': record.recordId})}",
        56,
        cardTop + 46,
        MoxtonReportStyle.imageCaption,
        MoxtonReportStyle.secondary,
      );
      _drawText(
        canvas,
        strings.text(record.sourceLabel),
        56,
        cardTop + 76,
        MoxtonReportStyle.imageLabel,
        MoxtonReportStyle.secondary,
      );
      _drawText(
        canvas,
        record.animalId,
        56,
        cardTop + 104,
        MoxtonReportStyle.imageBody,
        MoxtonReportStyle.ink,
        lines: 2,
      );
      _drawText(
        canvas,
        _reading(strings, record),
        56,
        top + 64,
        MoxtonReportStyle.imageBody,
        MoxtonReportStyle.ink,
      );
      _drawBars(
        canvas,
        record.statsBins,
        ui.Rect.fromLTWH(56, top + 110, 930, 52),
      );
      _drawText(
        canvas,
        strings.text('exportOverviewBins'),
        56,
        top + 166,
        MoxtonReportStyle.imageCaption,
        MoxtonReportStyle.secondary,
      );
      _drawBars(
        canvas,
        record.distributionBins,
        ui.Rect.fromLTWH(56, top + 200, 930, 52),
      );
      _drawText(
        canvas,
        _distributionLabel(strings, record),
        56,
        top + 256,
        MoxtonReportStyle.imageCaption,
        MoxtonReportStyle.secondary,
      );
      for (final bytes in report.photosByRecordId[record.recordId] ?? []) {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 460);
        final frame = await codec.getNextFrame();
        final image = frame.image;
        final scale = min(430 / image.width, 115 / image.height);
        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          ui.Rect.fromLTWH(
            56,
            top + 290,
            image.width * scale,
            image.height * scale,
          ),
          ui.Paint(),
        );
        image.dispose();
        codec.dispose();
        break;
      }
    }
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width.toInt(), height.toInt());
      try {
        if (image.width != width || image.height != height) return null;
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        return bytes!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}

String _reading(RanchStrings strings, LocalWoolRecord record) => strings.text(
  'exportReading',
  {'mean': record.record['stats']['mean'], 'cv': record.record['stats']['cv']},
);

String _distributionLabel(RanchStrings strings, LocalWoolRecord record) =>
    strings.text('exportDistributionBins', {
      'end': record.binWidthUm * 256,
      'step': record.binWidthUm,
    });

// 单条检测的编号、读数和两幅分布图同页，数量不固定的照片可另起一页。
pw.Widget _pdfMeasurement(RanchStrings strings, LocalWoolRecord record) {
  const caption = pw.TextStyle(fontSize: MoxtonReportStyle.pdfCaption);
  return pw.Inseparable(
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(height: MoxtonSpacing.regular),
        pw.Text(
          '${strings.text(record.sourceLabel)} · ${record.animalId} · ${record.batchName}',
        ),
        pw.Text('${record.deviceSn} · ${record.record['time'] ?? '—'}'),
        pw.Text(strings.text('reportRecordId', {'id': record.recordId})),
        if (record.record['measured_at'] == null)
          pw.Text(strings.text('exportUncalibrated')),
        pw.Text(_reading(strings, record)),
        pw.Text(strings.text('exportOverviewBins'), style: caption),
        _pdfBars(record.statsBins),
        pw.Text(_distributionLabel(strings, record), style: caption),
        _pdfBars(record.distributionBins),
      ],
    ),
  );
}

pw.Widget _pdfBars(List<int> bins) {
  const height = MoxtonReportStyle.pdfChartHeight;
  final peak = bins.fold<int>(
    0,
    (current, value) => value > current ? value : current,
  );
  return pw.SizedBox(
    height: height,
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        for (final count in bins)
          pw.Expanded(
            child: pw.Container(
              height: peak == 0
                  ? 0
                  : (height - MoxtonSpacing.inline) * count / peak,
              margin: const pw.EdgeInsets.only(right: 1),
              color: PdfColor.fromInt(MoxtonReportStyle.bar.toARGB32()),
            ),
          ),
      ],
    ),
  );
}

void _drawBars(ui.Canvas canvas, List<int> bins, ui.Rect bounds) {
  final peak = bins.fold<int>(
    0,
    (current, value) => value > current ? value : current,
  );
  final paint = ui.Paint()..color = MoxtonReportStyle.bar;
  final step = bounds.width / bins.length;
  for (var index = 0; index < bins.length; index++) {
    final height = peak == 0 ? 0.0 : bounds.height * bins[index] / peak;
    canvas.drawRect(
      ui.Rect.fromLTWH(
        bounds.left + index * step,
        bounds.bottom - height,
        step * .8,
        height,
      ),
      paint,
    );
  }
}

void _drawText(
  ui.Canvas canvas,
  String value,
  double x,
  double y,
  double fontSize,
  ui.Color color, {
  int lines = 1,
}) {
  final builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(
      fontFamily: 'MoxtonReport',
      fontSize: fontSize,
      maxLines: lines,
      ellipsis: '…',
    ),
  )..pushStyle(ui.TextStyle(color: color));
  builder.addText(value);
  final paragraph = builder.build()
    ..layout(const ui.ParagraphConstraints(width: 980));
  canvas.drawParagraph(paragraph, ui.Offset(x, y));
}
