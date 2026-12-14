import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:ranch_data/ranch_data.dart';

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
          pw.Text(report.title, style: pw.TextStyle(fontSize: 20)),
          pw.SizedBox(height: 12),
          pw.Text(
            report.locale.startsWith('zh')
                ? '检测数：${report.records.length}  去重耳标数：${report.records.map((record) => record.animalId).toSet().length}'
                : 'Tests: ${report.records.length}  Unique ear tags: ${report.records.map((record) => record.animalId).toSet().length}',
          ),
          if (report.records.isEmpty)
            pw.Text(
              report.locale.startsWith('zh') ? '暂无检测记录' : 'No test records',
            ),
          for (final record in report.records) ...[
            pw.SizedBox(height: 16),
            pw.Text('${record.animalId} · ${record.batchName}'),
            pw.Text('${record.deviceSn} · ${record.record['time'] ?? '—'}'),
            if (record.record['measured_at'] == null)
              pw.Text(
                report.locale.startsWith('zh')
                    ? '设备时间未校准'
                    : 'Device time not calibrated',
              ),
            pw.Text(
              '${record.record['stats']['mean']} μm · CV ${record.record['stats']['cv']}%',
            ),
            pw.Text(
              '31 · 0–30 μm · ≥30 μm',
              style: const pw.TextStyle(fontSize: 9),
            ),
            _pdfBars(record.statsBins),
            pw.Text(
              '256 · 0–${record.binWidthUm * 256} μm · Δ ${record.binWidthUm} μm (2^k)',
              style: const pw.TextStyle(fontSize: 9),
            ),
            _pdfBars(record.distributionBins),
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
          if (report.missingPhotoCount > 0)
            pw.Text(
              report.locale.startsWith('zh')
                  ? '未下载图片'
                  : 'Images not downloaded',
              style: pw.TextStyle(color: PdfColors.grey700),
            ),
        ],
      ),
    );
    return document.save();
  }

  Future<List<List<int>>> longImages(WoolReportDocument report) async {
    await (_imageFontLoading ??=
        (FontLoader('MoxtonReport')..addFont(
              rootBundle.load(
                'packages/plugin_wool_analyzer/assets/fonts/NotoSansSC-Regular.ttf',
              ),
            ))
            .load());
    final pages = <List<int>>[];
    for (var start = 0; start < report.records.length; start += 30) {
      final end = (start + 30).clamp(0, report.records.length);
      pages.add(
        await _longImagePage(
          report,
          report.records.sublist(start, end),
          start ~/ 30,
        ),
      );
    }
    if (pages.isEmpty) pages.add(await _longImagePage(report, const [], 0));
    return pages;
  }

  Future<List<int>> _longImagePage(
    WoolReportDocument report,
    List<LocalWoolRecord> records,
    int pageIndex,
  ) async {
    const width = 1080.0;
    const recordHeight = 500.0;
    const headerHeight = 190.0;
    final height = headerHeight + recordHeight * records.length;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xFFF7F4EC), ui.BlendMode.src);
    _drawText(canvas, report.title, 48, 40, 36, const ui.Color(0xFF24332C));
    final uniqueTags = report.records.map((record) => record.animalId).toSet();
    final counts = report.locale.startsWith('zh')
        ? '检测数 ${report.records.length}  ·  去重耳标 ${uniqueTags.length}'
        : 'Tests ${report.records.length}  ·  Unique ear tags ${uniqueTags.length}';
    _drawText(canvas, counts, 48, 100, 22, const ui.Color(0xFF64736A));
    if (report.missingPhotoCount > 0) {
      _drawText(
        canvas,
        report.locale.startsWith('zh') ? '未下载图片' : 'Images not downloaded',
        48,
        142,
        20,
        const ui.Color(0xFF9C482E),
      );
    }
    if (report.records.length > records.length) {
      final page = '${pageIndex + 1}/${(report.records.length + 29) ~/ 30}';
      _drawText(canvas, page, 910, 100, 18, const ui.Color(0xFF64736A));
    }
    for (var index = 0; index < records.length; index++) {
      final record = records[index];
      final cardTop = headerHeight + recordHeight * index;
      final top = cardTop + 60;
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(32, cardTop, width - 64, recordHeight - 24),
          const ui.Radius.circular(12),
        ),
        ui.Paint()..color = const ui.Color(0xFFFFFEFA),
      );
      _drawText(
        canvas,
        '${record.batchName} · ${record.deviceSn}',
        56,
        cardTop + 18,
        20,
        const ui.Color(0xFF64736A),
      );
      final timeLabel = record.record['measured_at'] == null
          ? (report.locale.startsWith('zh')
                ? '设备时间未校准'
                : 'Device time not calibrated')
          : '';
      _drawText(
        canvas,
        '${record.record['time'] ?? '—'} $timeLabel',
        56,
        cardTop + 46,
        17,
        const ui.Color(0xFF64736A),
      );
      _drawText(
        canvas,
        record.animalId,
        56,
        top + 24,
        28,
        const ui.Color(0xFF24332C),
      );
      _drawText(
        canvas,
        '${record.record['stats']['mean']} μm  ·  CV ${record.record['stats']['cv']}%',
        56,
        top + 64,
        22,
        const ui.Color(0xFF64736A),
      );
      _drawBars(
        canvas,
        record.statsBins,
        ui.Rect.fromLTWH(56, top + 110, 930, 52),
      );
      _drawText(
        canvas,
        '31 · 0–30 μm · ≥30 μm',
        56,
        top + 166,
        17,
        const ui.Color(0xFF64736A),
      );
      _drawBars(
        canvas,
        record.distributionBins,
        ui.Rect.fromLTWH(56, top + 200, 930, 52),
      );
      _drawText(
        canvas,
        '256 · 0–${record.binWidthUm * 256} μm · Δ ${record.binWidthUm} μm (2^k)',
        56,
        top + 256,
        17,
        const ui.Color(0xFF64736A),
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
    final image = await picture.toImage(width.toInt(), height.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    image.dispose();
    return bytes!.buffer.asUint8List();
  }
}

pw.Widget _pdfBars(List<int> bins) {
  final peak = bins.fold<int>(
    0,
    (current, value) => value > current ? value : current,
  );
  return pw.SizedBox(
    height: 54,
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        for (final count in bins)
          pw.Expanded(
            child: pw.Container(
              height: peak == 0 ? 0 : 50 * count / peak,
              margin: const pw.EdgeInsets.only(right: 1),
              color: PdfColor.fromInt(0xFF326B55),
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
  final paint = ui.Paint()..color = const ui.Color(0xFF326B55);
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
  ui.Color color,
) {
  final builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(
      fontFamily: 'MoxtonReport',
      fontSize: fontSize,
      maxLines: 1,
      ellipsis: '…',
    ),
  )..pushStyle(ui.TextStyle(color: color));
  builder.addText(value);
  final paragraph = builder.build()
    ..layout(const ui.ParagraphConstraints(width: 980));
  canvas.drawParagraph(paragraph, ui.Offset(x, y));
}
