import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_ui/ranch_ui.dart';

/// 单次转场反馈。只裁切数字区域，保留停药期、设备和分区名称。
class ZoneHeadRoll {
  const ZoneHeadRoll(this.before, this.delta, this.progress);
  final int before, delta;
  final double progress;
  int get after => math.max(0, before + delta);
  double get pulse => delta > 0 ? math.sin(math.pi * progress) : 0;

  void paint(Canvas canvas, Rect slot, String unit, TextScaler scaler) {
    final t = Curves.easeInOut.transform(
      ((progress - .12) / .55).clamp(0.0, 1.0),
    );
    final distance = slot.height * (delta > 0 ? -1 : 1);
    canvas.save();
    canvas.clipRect(slot);
    for (final (value, offset) in [(before, t), (after, t - 1)]) {
      final text = TextPainter(
        text: TextSpan(text: '$value$unit', style: MoxtonType.tooltip),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      text.paint(
        canvas,
        Offset(slot.left, slot.center.dy - text.height / 2 + distance * offset),
      );
      text.dispose();
    }
    canvas.restore();
  }

  void paintDelta(Canvas canvas, Rect pill) {
    final alpha = ((1 - progress) * 4).clamp(0.0, 1.0);
    final text = TextPainter(
      text: TextSpan(
        text: delta > 0 ? '+$delta' : '$delta',
        style: MoxtonType.tooltip.copyWith(
          color: (delta > 0 ? MoxtonColors.success : MoxtonColors.warning)
              .withValues(alpha: alpha),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final box = Rect.fromCenter(
      center: Offset(pill.center.dx, pill.top - 14 - progress * 12),
      width: text.width + MoxtonSpacing.tight,
      height: text.height + MoxtonSpacing.inline,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(MoxtonRadius.control)),
      Paint()..color = MoxtonColors.canvas.withValues(alpha: alpha),
    );
    text.paint(canvas, box.center - Offset(text.width / 2, text.height / 2));
    text.dispose();
  }
}

/// 绘制对齐 Web 后台 2D 地图风格的简洁羊头矢量图标，确保无外部字体依赖且在小尺寸下清晰锐利。
void paintLivestockBadgeIcon(
  Canvas canvas,
  Offset center,
  double size,
  Color color,
) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  final scale = size / 20.5;
  canvas.scale(scale);
  canvas.translate(-12.0, -11.4);

  final head = Path()
    ..moveTo(6, 10)
    ..quadraticBezierTo(2, 10, 3, 6)
    ..quadraticBezierTo(5, 4, 7, 6)
    ..cubicTo(8, 1, 16, 1, 17, 6)
    ..quadraticBezierTo(20, 4, 21, 6)
    ..quadraticBezierTo(22, 10, 18, 10)
    ..lineTo(16, 18)
    ..quadraticBezierTo(12, 23, 8, 18)
    ..close();

  canvas.drawPath(
    head,
    Paint()
      ..color = color.withValues(alpha: 0.24)
      ..style = PaintingStyle.fill,
  );
  final stroke = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.9
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  canvas.drawPath(head, stroke);

  final eyePaint = Paint()..color = color;
  canvas.drawCircle(const Offset(9.3, 11.5), 1.05, eyePaint);
  canvas.drawCircle(const Offset(14.7, 11.5), 1.05, eyePaint);
  canvas.drawLine(
    const Offset(10.8, 15.8),
    const Offset(13.2, 15.8),
    stroke..strokeWidth = 1.7,
  );
  canvas.restore();
}

/// V2.1 分区中心紧凑现场状态气泡：畜群图标与总头数 + 红底 W 停药期角标 + 设备数小标 + 分区名称。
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

  /// V2.1 分区中心紧凑现场状态气泡：畜群图标与总头数 + 红底 W 停药期角标 + 设备数小标 + 分区名称。
  Future<BitmapDescriptor> zoneFieldStatusBadge({
    required int headcount,
    required bool hasWithholding,
    required int deviceCount,
    required Color zoneColor,
    required bool selected,
    required double ratio,
    required TextScaler textScaler,
    String? zoneLabel,
    String headUnit = 'hd',
    ZoneHeadRoll? roll,
  }) {
    final safeHead = math.max(0, headcount);
    final shortLabel = zoneLabel?.trim();
    if (roll == null &&
        safeHead <= 0 &&
        !hasWithholding &&
        deviceCount <= 0 &&
        shortLabel != null &&
        shortLabel.isNotEmpty) {
      return zoneNameBadge(
        name: shortLabel,
        zoneColor: zoneColor,
        selected: selected,
        ratio: ratio,
        textScaler: textScaler,
      );
    }
    final showLivestock = roll != null || safeHead > 0;
    final devText = deviceCount > 99 ? '99+' : '$deviceCount';
    final headText = roll == null
        ? '$safeHead'
        : '${math.max(roll.before, roll.after)}';
    final key =
        'zone-status-v2-$headText-$headUnit-$showLivestock-$hasWithholding-$devText-${zoneColor.toARGB32()}-$selected-${shortLabel ?? ''}-$ratio-${textScaler.scale(11)}-${textScaler.scale(13)}';
    Future<BitmapDescriptor> render() async {
      final clampedScaler = textScaler.clamp(
        minScaleFactor: 1.0,
        maxScaleFactor: 1.25,
      );

      TextPainter? headPainter;
      if (showLivestock || (deviceCount == 0 && !hasWithholding)) {
        headPainter = TextPainter(
          text: TextSpan(
            children: [
              TextSpan(
                text: headText,
                style: const TextStyle(
                  fontFeatures: MoxtonType.figures,
                  fontSize: 12.5,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  color: MoxtonColors.textPrimary,
                ),
              ),
              if (headUnit.isNotEmpty)
                TextSpan(
                  text: ' $headUnit',
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.0,
                    fontWeight: FontWeight.w500,
                    color: MoxtonColors.textSecondary,
                  ),
                ),
            ],
          ),
          textDirection: TextDirection.ltr,
          textScaler: clampedScaler,
        )..layout();
      }

      final rollUnit = headUnit.isEmpty ? '' : ' $headUnit';
      double rollTextWidth = 0;
      double rollTextHeight = 0;
      if (roll != null) {
        final maxVal = math.max(roll.before, roll.after);
        final measure = TextPainter(
          text: TextSpan(text: '$maxVal$rollUnit', style: MoxtonType.tooltip),
          textDirection: TextDirection.ltr,
          textScaler: clampedScaler,
        )..layout();
        rollTextWidth = measure.width;
        rollTextHeight = measure.height;
        measure.dispose();
      }

      TextPainter? withholdingPainter;
      if (hasWithholding) {
        withholdingPainter = TextPainter(
          text: const TextSpan(
            text: 'W',
            style: TextStyle(
              fontSize: 11,
              height: 1.0,
              fontWeight: FontWeight.w800,
              color: Color(0xFFFFFFFF),
            ),
          ),
          textDirection: TextDirection.ltr,
          textScaler: clampedScaler,
        )..layout();
      }

      TextPainter? devicePainter;
      if (deviceCount > 0) {
        devicePainter = TextPainter(
          text: TextSpan(
            text: devText,
            style: TextStyle(
              fontFeatures: MoxtonType.figures,
              fontSize: 10.5,
              height: 1.0,
              fontWeight: FontWeight.w700,
              color: zoneColor,
            ),
          ),
          textDirection: TextDirection.ltr,
          textScaler: clampedScaler,
        )..layout();
      }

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

      const livestockIconSize = 14.0;
      const livestockIconGap = 4.5;
      const gap = 5.0;
      const hPad = 9.0;
      final wBadgeSize = withholdingPainter == null
          ? 0.0
          : math.max(18.0, withholdingPainter.height + 6);
      final devChipWidth = devicePainter == null
          ? 0.0
          : 12.0 + devicePainter.width + 6;
      final devChipHeight = devicePainter == null
          ? 0.0
          : math.max(18.0, devicePainter.height + 5);

      final headWidth = roll == null
          ? (headPainter?.width ?? 0)
          : math.max(headPainter?.width ?? 0, rollTextWidth + 2);
      final hasHeadSection = headPainter != null;
      final headSectionWidth = hasHeadSection
          ? (showLivestock ? livestockIconSize + livestockIconGap : 0.0) +
                headWidth
          : 0.0;

      final segmentWidths = <double>[
        if (hasHeadSection) headSectionWidth,
        if (withholdingPainter != null) wBadgeSize,
        if (devicePainter != null) devChipWidth,
      ];
      final contentWidth = segmentWidths.isEmpty
          ? 0.0
          : segmentWidths.reduce((a, b) => a + b) +
                gap * (segmentWidths.length - 1);

      final pillWidth = contentWidth + hPad * 2;
      final pillHeight = math.max(
        26.0,
        math.max(
          showLivestock ? livestockIconSize + 10 : 0.0,
          math.max(
            math.max(headPainter?.height ?? 0, rollTextHeight) + 10,
            math.max(wBadgeSize + 6, devChipHeight + 6),
          ),
        ),
      );
      final labelBoxWidth = labelPainter == null
          ? 0.0
          : labelPainter.width + 14;
      final labelBoxHeight = labelPainter == null
          ? 0.0
          : labelPainter.height + 6;
      final canvasWidth = math.max(
        48.0,
        math.max(pillWidth + 10, labelBoxWidth + 8),
      );
      final totalContentHeight =
          pillHeight + (labelPainter == null ? 0 : labelBoxHeight + 4);
      final canvasHeight =
          math.max(48.0, totalContentHeight + 10) + (roll == null ? 0 : 72);
      final size = Size(canvasWidth, canvasHeight);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(ratio);

      final topOffset = (canvasHeight - totalContentHeight) / 2;
      final pillRect = Rect.fromLTWH(
        (canvasWidth - pillWidth) / 2,
        topOffset,
        pillWidth,
        pillHeight,
      );
      final pillRRect = RRect.fromRectAndRadius(
        pillRect,
        Radius.circular(pillHeight / 2),
      );

      if (selected) {
        canvas.drawRRect(
          pillRRect.inflate(3),
          Paint()..color = zoneColor.withValues(alpha: 0.34),
        );
      }

      canvas.drawRRect(pillRRect, Paint()..color = MoxtonColors.overlay);
      canvas.drawRRect(
        pillRRect.deflate(0.9),
        Paint()
          ..color = hasWithholding ? const Color(0xFFE0483E) : zoneColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2.2 : 1.6,
      );

      var cursorX = pillRect.left + hPad;
      final centerY = pillRect.center.dy;
      var hasPaintedSegment = false;

      void advanceSegmentGap() {
        if (hasPaintedSegment) cursorX += gap;
        hasPaintedSegment = true;
      }

      // 1. 畜群矢量图标 + 总头数（无畜群时不绘制空图标）
      if (hasHeadSection) {
        advanceSegmentGap();
        if (showLivestock) {
          paintLivestockBadgeIcon(
            canvas,
            Offset(cursorX + livestockIconSize / 2, centerY),
            livestockIconSize,
            zoneColor,
          );
          cursorX += livestockIconSize + livestockIconGap;
        }
        if (roll == null) {
          headPainter.paint(
            canvas,
            Offset(cursorX, centerY - headPainter.height / 2),
          );
        } else {
          roll.paint(
            canvas,
            Rect.fromLTWH(cursorX, pillRect.top + 2, headWidth, pillHeight - 4),
            rollUnit,
            clampedScaler,
          );
          roll.paintDelta(canvas, pillRect);
        }
        cursorX += headWidth;
        headPainter.dispose();
      }

      // 2. 红底 W 停药期角标
      if (withholdingPainter != null) {
        advanceSegmentGap();
        final wCenter = Offset(cursorX + wBadgeSize / 2, centerY);
        canvas.drawCircle(
          wCenter,
          wBadgeSize / 2,
          Paint()..color = const Color(0xFFD9382E),
        );
        withholdingPainter.paint(
          canvas,
          Offset(
            wCenter.dx - withholdingPainter.width / 2,
            wCenter.dy - withholdingPainter.height / 2,
          ),
        );
        withholdingPainter.dispose();
        cursorX += wBadgeSize;
      }

      // 3. 设备数小标
      if (devicePainter != null) {
        advanceSegmentGap();
        final devRect = Rect.fromLTWH(
          cursorX,
          centerY - devChipHeight / 2,
          devChipWidth,
          devChipHeight,
        );
        final devRRect = RRect.fromRectAndRadius(
          devRect,
          Radius.circular(devChipHeight / 2),
        );
        canvas.drawRRect(devRRect, Paint()..color = MoxtonColors.surfaceRaised);
        canvas.drawRRect(
          devRRect.deflate(0.5),
          Paint()
            ..color = zoneColor.withValues(alpha: 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        // 微型硬件信号点
        canvas.drawCircle(
          Offset(devRect.left + 6.5, centerY),
          2.2,
          Paint()..color = zoneColor,
        );
        devicePainter.paint(
          canvas,
          Offset(devRect.left + 11.5, centerY - devicePainter.height / 2),
        );
        devicePainter.dispose();
      }

      // 4. 分区名称胶囊
      if (labelPainter != null) {
        final labelRect = Rect.fromCenter(
          center: Offset(
            canvasWidth / 2,
            pillRect.bottom + 4 + labelBoxHeight / 2,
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
    }

    // 临时帧不挤占静态标记缓存。
    return roll == null ? _cached(key, render) : render();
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
