import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_ui/ranch_ui.dart';

/// 小圆点使用透明的 48dp 位图扩展触摸区域，图形不再使用定位图钉。
class ZoneMapBitmaps {
  final Map<String, Future<BitmapDescriptor>> _cache = {};

  Future<BitmapDescriptor> point({
    required bool start,
    required double ratio,
  }) => _cached('point-$start-$ratio', () async {
    const size = Size(48, 48);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    const center = Offset(24, 24);
    canvas.drawCircle(
      center,
      start ? 10 : 8,
      Paint()..color = MoxtonColors.accentBright,
    );
    canvas.drawCircle(
      center,
      start ? 7 : 5,
      Paint()
        ..color = start ? MoxtonColors.accentBright : MoxtonColors.textPrimary,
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
  }) => _cached('label-$label-$ratio-${textScaler.scale(13)}', () async {
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: MoxtonColors.textPrimary,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    final size = Size(text.width + 20, text.height + 12);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(7),
    );
    canvas.drawRRect(
      shape,
      Paint()..color = MoxtonColors.surface.withValues(alpha: .96),
    );
    canvas.drawRRect(
      shape.deflate(.75),
      Paint()
        ..color = MoxtonColors.accentBright
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    text.paint(canvas, const Offset(10, 6));
    text.dispose();
    return _bitmap(recorder, size, ratio);
  });

  Future<BitmapDescriptor> _cached(
    String key,
    Future<BitmapDescriptor> Function() create,
  ) {
    if (_cache.length > 160) _cache.remove(_cache.keys.first);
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
