import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_core/ranch_core.dart';
import 'zone_geometry.dart';

enum RanchMapLayerMode { zone, enterprise, landUse, stocking }

/// 镜头与底图属于牧场浏览上下文，刷新列表不会重置用户正在看的位置。
class RanchMapView {
  CameraPosition? camera;
  MapType type = MapType.satellite;
  RanchMapLayerMode layerMode = RanchMapLayerMode.zone;
  bool showTransfers = false;
  bool showFacilities = false;
  bool fittedZones = false;
  bool loadedNativeOnce = false;
}

final ranchMapViewProvider = Provider.family<RanchMapView, RanchScope>(
  (ref, scope) => RanchMapView(),
);

class ZoneDrawing {
  ZoneDrawing([Iterable<ZoneVertex> initial = const []])
    : points = [...initial];
  final List<ZoneVertex> points;
  final List<ZoneVertex> _undone = [];
  bool get canRedo => _undone.isNotEmpty;
  bool get canClose {
    try {
      ZoneGeometry.polygon(points);
      return true;
    } on FormatException {
      return false;
    }
  }

  bool add(ZoneVertex point) {
    if (!point.valid || points.contains(point) || points.length >= 999) {
      return false;
    }
    points.add(point);
    _undone.clear();
    return true;
  }

  void move(int index, ZoneVertex point) {
    if (index < 0 || index >= points.length || !point.valid) return;
    points[index] = point;
    _undone.clear();
  }

  void undo() {
    if (points.isNotEmpty) _undone.add(points.removeLast());
  }

  void redo() {
    if (_undone.isNotEmpty) points.add(_undone.removeLast());
  }

  void clear() {
    points.clear();
    _undone.clear();
  }

  double get perimeterMeters {
    if (points.length < 2) return 0;
    var distance = 0.0;
    for (var i = 1; i < points.length; i++) {
      distance += _distance(points[i - 1], points[i]);
    }
    if (points.length >= 3) distance += _distance(points.last, points.first);
    return distance;
  }

  List<ZoneEdge> edges({bool closed = false}) {
    if (points.length < 2) return const [];
    return [
      for (var i = 1; i < points.length; i++)
        ZoneEdge(points[i - 1], points[i]),
      if (closed && points.length >= 3) ZoneEdge(points.last, points.first),
    ];
  }

  double get hectares {
    if (points.length < 3) return 0;
    var sum = 0.0;
    for (var i = 0; i < points.length; i++) {
      final a = points[i], b = points[(i + 1) % points.length];
      var delta = (b.longitude - a.longitude) * math.pi / 180;
      if (delta > math.pi) delta -= 2 * math.pi;
      if (delta < -math.pi) delta += 2 * math.pi;
      sum +=
          delta *
          (2 +
              math.sin(a.latitude * math.pi / 180) +
              math.sin(b.latitude * math.pi / 180));
    }
    return (sum * 6378137 * 6378137 / 2).abs() / 10000;
  }

  static double _distance(ZoneVertex a, ZoneVertex b) {
    final lat1 = a.latitude * math.pi / 180, lat2 = b.latitude * math.pi / 180;
    final dlat = lat2 - lat1,
        dlon = (b.longitude - a.longitude) * math.pi / 180;
    final h =
        math.pow(math.sin(dlat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dlon / 2), 2);
    return 6378137 * 2 * math.asin(math.sqrt(h.clamp(0, 1)));
  }
}

/// 每条线独立持有端点，异步生成标签后不会误用新一轮绘制的索引。
class ZoneEdge {
  const ZoneEdge(this.from, this.to);
  final ZoneVertex from;
  final ZoneVertex to;
  double get meters => ZoneDrawing._distance(from, to);
  ZoneVertex get midpoint {
    // 在 Mercator 直线的中点放置标签，与原生平面线段保持一致。
    var longitude = to.longitude - from.longitude;
    if (longitude > 180) longitude -= 360;
    if (longitude < -180) longitude += 360;
    var middle = from.longitude + longitude / 2;
    if (middle > 180) middle -= 360;
    if (middle < -180) middle += 360;
    double projected(double lat) =>
        math.log(math.tan(math.pi / 4 + lat.clamp(-85, 85) * math.pi / 360));
    final y = (projected(from.latitude) + projected(to.latitude)) / 2;
    return ZoneVertex(
      middle,
      (2 * math.atan(math.exp(y)) - math.pi / 2) * 180 / math.pi,
    );
  }
}
