import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_ui/ranch_ui.dart';

/// 小圆点与分区设备徽标均以至少 48dp 位图扩展触摸区域，统一 Moxton 深炭黑工业仪器视觉。
class ZoneMapBitmaps {
  final Map<String, Future<BitmapDescriptor>> _cache = {};

  Future<BitmapDescriptor> point({
    required bool start,
    required double ratio,
    Color color = MoxtonColors.accentBright,
  }) => _cached('point-$start-${color.toARGB32()}-$ratio', () async {
    const size = Size(48, 48);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    const center = Offset(24, 24);
    canvas.drawCircle(center, start ? 10 : 8, Paint()..color = color);
    canvas.drawCircle(
      center,
      start ? 7 : 5,
      Paint()..color = start ? color : MoxtonColors.textPrimary,
    );
    canvas.drawCircle(
      center,
      start ? 9 : 7,
      Paint()
        ..color = MoxtonColors.textPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    return _bitmap(recorder, size, ratio);
  });

  Future<BitmapDescriptor> distance(
    String label, {
    required double ratio,
    required TextScaler textScaler,
    Color color = MoxtonColors.accentBright,
  }) => _cached(
    'label-$label-${color.toARGB32()}-$ratio-${textScaler.scale(13)}',
    () async {
      final text = TextPainter(
        text: TextSpan(text: label, style: MoxtonType.tooltip),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      final size = Size(text.width + 20, text.height + 12);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(ratio);
      final shape = RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(MoxtonRadius.label),
      );
      canvas.drawRRect(shape, Paint()..color = MoxtonColors.overlay);
      canvas.drawRRect(
        shape.deflate(.75),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      text.paint(canvas, const Offset(10, 6));
      text.dispose();
      return _bitmap(recorder, size, ratio);
    },
  );

  Future<BitmapDescriptor> zoneNameBadge({
    required String name,
    required Color zoneColor,
    required bool selected,
    required double ratio,
    required TextScaler textScaler,
  }) => _cached(
    'name-$name-${zoneColor.toARGB32()}-$selected-$ratio-${textScaler.scale(13)}',
    () async {
      final text = TextPainter(
        text: TextSpan(text: name.trim(), style: MoxtonType.tooltip),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 144);
      final size = Size(
        math.max(48, text.width + 24),
        math.max(48, text.height + 16),
      );
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(ratio);
      final center = size.center(Offset.zero);
      final pill = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: center,
          width: text.width + 20,
          height: text.height + 10,
        ),
        const Radius.circular(MoxtonRadius.pill),
      );
      canvas.drawRRect(pill, Paint()..color = MoxtonColors.overlay);
      canvas.drawRRect(
        pill,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2 : 1
          ..color = zoneColor,
      );
      text.paint(canvas, center - Offset(text.width / 2, text.height / 2));
      text.dispose();
      return _bitmap(recorder, size, ratio);
    },
  );

  /// 卫星地图上的分区关联设备可视化图标 + 数量徽标（所有设备类型汇总）。
  Future<BitmapDescriptor> zoneDeviceBadge({
    required int count,
    required Color zoneColor,
    required bool selected,
    required double ratio,
    required TextScaler textScaler,
    String? zoneLabel,
  }) {
    final badgeText = count > 99 ? '99+' : '$count';
    final shortLabel = zoneLabel?.trim();
    if (count <= 0 && shortLabel != null && shortLabel.isNotEmpty) {
      return zoneNameBadge(
        name: shortLabel,
        zoneColor: zoneColor,
        selected: selected,
        ratio: ratio,
        textScaler: textScaler,
      );
    }
    final key =
        'zone-dev-$badgeText-${zoneColor.toARGB32()}-$selected-${shortLabel ?? ''}-$ratio-${textScaler.scale(11)}';
    return _cached(key, () async {
      final countPainter = TextPainter(
        text: TextSpan(
          text: badgeText,
          style: const TextStyle(
            fontFeatures: MoxtonType.figures,
            fontSize: 11,
            height: 1.0,
            fontWeight: FontWeight.w700,
            color: MoxtonColors.accentOn,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: textScaler.clamp(minScaleFactor: 1.0, maxScaleFactor: 1.25),
      )..layout();

      TextPainter? labelPainter;
      if (shortLabel != null && shortLabel.isNotEmpty) {
        labelPainter = TextPainter(
          text: TextSpan(text: shortLabel, style: MoxtonType.tooltip),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
          textScaler: textScaler,
        )..layout(maxWidth: 144);
      }

      const tileSize = 32.0;
      final pillHeight = math.max(18.0, countPainter.height + 6);
      final pillWidth = math.max(pillHeight, countPainter.width + 10);
      final coreWidth = tileSize + pillWidth * 0.55;
      final labelBoxWidth = labelPainter == null
          ? 0.0
          : labelPainter.width + 14;
      final labelBoxHeight = labelPainter == null
          ? 0.0
          : labelPainter.height + 6;
      final canvasWidth = math.max(
        48.0,
        math.max(coreWidth + 10, labelBoxWidth + 8),
      );
      final canvasHeight = math.max(
        48.0,
        tileSize + 14 + (labelPainter == null ? 0 : labelBoxHeight + 4),
      );
      final size = Size(canvasWidth, canvasHeight);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(ratio);

      final tileLeft = (canvasWidth - tileSize) / 2 - 4;
      final tileTop = labelPainter == null
          ? (canvasHeight - tileSize) / 2 + 2
          : 8.0;
      final tileRect = Rect.fromLTWH(tileLeft, tileTop, tileSize, tileSize);
      final tileRRect = RRect.fromRectAndRadius(
        tileRect,
        const Radius.circular(10),
      );

      // 选中态外环微亮光晕，提升卫星底图识别度。
      if (selected) {
        canvas.drawRRect(
          tileRRect.inflate(3),
          Paint()..color = zoneColor.withValues(alpha: 0.34),
        );
      }

      // 深炭黑机身容器 + 分区专属色边框。
      canvas.drawRRect(tileRRect, Paint()..color = MoxtonColors.overlay);
      canvas.drawRRect(
        tileRRect.deflate(1),
        Paint()
          ..color = zoneColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2.4 : 1.8,
      );

      // 中央精准绘制硬件设备/传感枢纽图标（高对比暖白线条）。
      final iconPaint = Paint()
        ..color = MoxtonColors.textPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.75
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final cx = tileRect.center.dx;
      final cy = tileRect.center.dy;
      // 硬件终端外框
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy + 1), width: 12, height: 14),
          const Radius.circular(2.5),
        ),
        iconPaint,
      );
      // 屏幕横线 + 底部指示点
      canvas.drawLine(
        Offset(cx - 3, cy - 2),
        Offset(cx + 3, cy - 2),
        iconPaint,
      );
      canvas.drawCircle(Offset(cx, cy + 4.5), 1.1, Paint()..color = zoneColor);
      // 顶部无线信号弧
      canvas.drawArc(
        Rect.fromCenter(center: Offset(cx, cy - 5.5), width: 10, height: 6),
        math.pi * 1.18,
        math.pi * 0.64,
        false,
        iconPaint..strokeWidth = 1.5,
      );

      // 右上角数量徽标（分区专属高对比色 + 深黑分隔边）。
      final pillCenter = Offset(tileRect.right + 1, tileRect.top + 2);
      final pillRect = Rect.fromCenter(
        center: pillCenter,
        width: pillWidth,
        height: pillHeight,
      );
      final pillRRect = RRect.fromRectAndRadius(
        pillRect,
        Radius.circular(pillHeight / 2),
      );
      canvas.drawRRect(
        pillRRect.inflate(1.5),
        Paint()..color = MoxtonColors.canvas,
      );
      canvas.drawRRect(pillRRect, Paint()..color = zoneColor);
      countPainter.paint(
        canvas,
        Offset(
          pillRect.center.dx - countPainter.width / 2,
          pillRect.center.dy - countPainter.height / 2,
        ),
      );
      countPainter.dispose();

      // 设备数量与分区名称一起绘制。
      if (labelPainter != null) {
        final labelRect = Rect.fromCenter(
          center: Offset(
            canvasWidth / 2,
            tileRect.bottom + 4 + labelBoxHeight / 2,
          ),
          width: labelBoxWidth,
          height: labelBoxHeight,
        );
        final labelRRect = RRect.fromRectAndRadius(
          labelRect,
          const Radius.circular(6),
        );
        canvas.drawRRect(labelRRect, Paint()..color = MoxtonColors.overlay);
        canvas.drawRRect(
          labelRRect.deflate(0.5),
          Paint()
            ..color = zoneColor.withValues(alpha: 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        labelPainter.paint(
          canvas,
          Offset(
            labelRect.center.dx - labelPainter.width / 2,
            labelRect.center.dy - labelPainter.height / 2,
          ),
        );
        labelPainter.dispose();
      }

      return _bitmap(recorder, size, ratio);
    });
  }

  Future<BitmapDescriptor> _cached(
    String key,
    Future<BitmapDescriptor> Function() create,
  ) {
    if (_cache.length > 240) _cache.remove(_cache.keys.first);
    return _cache.putIfAbsent(key, create);
  }

  Future<BitmapDescriptor> _bitmap(
    ui.PictureRecorder recorder,
    Size size,
    double ratio,
  ) async {
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (size.width * ratio).ceil(),
      (size.height * ratio).ceil(),
    );
    picture.dispose();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('Map annotation rendering failed');
      return BitmapDescriptor.bytes(
        bytes.buffer.asUint8List(),
        width: size.width,
        height: size.height,
      );
    } finally {
      image.dispose();
    }
  }
}
