import 'dart:convert';
import 'dart:math' as math;

/// WGS84 坐标；GeoJSON 顺序始终为经度、纬度。
class ZoneVertex {
  const ZoneVertex(this.longitude, this.latitude);
  final double longitude;
  final double latitude;
  List<double> toJson() => [longitude, latitude];
  bool get valid =>
      longitude.isFinite &&
      latitude.isFinite &&
      longitude >= -180 &&
      longitude <= 180 &&
      latitude >= -90 &&
      latitude <= 90;
  @override
  bool operator ==(Object other) =>
      other is ZoneVertex &&
      longitude == other.longitude &&
      latitude == other.latitude;
  @override
  int get hashCode => Object.hash(longitude, latitude);
}

class ZoneGeometry {
  const ZoneGeometry._();

  /// 编辑器保留不重复的顶点；提交时才补上闭合点。
  static Map<String, Object> polygon(List<ZoneVertex> vertices) {
    final result = <String, Object>{
      'type': 'Polygon',
      'coordinates': [
        [
          ...vertices.map((p) => p.toJson()),
          if (vertices.isNotEmpty) vertices.first.toJson(),
        ],
      ],
    };
    if (read(result) == null) throw const FormatException('Invalid polygon');
    return result;
  }

  /// 仅接受合法的单外环，不将洞、多环或未闭合数据伪装修复为缓存边界。
  static List<ZoneVertex>? read(Object? value) {
    try {
      final json = value is String ? jsonDecode(value) : value;
      if (json is! Map || json['type'] != 'Polygon') return null;
      final rings = json['coordinates'];
      if (rings is! List || rings.length != 1) return null;
      final ring = rings.single;
      if (ring is! List || ring.length < 4 || ring.length > 1000) return null;
      final points = <ZoneVertex>[];
      for (final coordinate in ring) {
        if (coordinate is! List ||
            coordinate.length != 2 ||
            coordinate[0] is! num ||
            coordinate[1] is! num) {
          return null;
        }
        final p = ZoneVertex(
          (coordinate[0] as num).toDouble(),
          (coordinate[1] as num).toDouble(),
        );
        if (!p.valid) return null;
        points.add(p);
      }
      if (points.first != points.last) return null;
      points.removeLast();
      if (points.toSet().length != points.length || points.length < 3) {
        return null;
      }
      // 平移到首点附近再计算，减少大经纬度下的浮点抵消。
      var area = 0.0;
      for (var i = 1; i < points.length - 1; i++) {
        area += _cross(points.first, points[i], points[i + 1]);
      }
      if (area.abs() <= 1e-14) return null;
      for (var i = 0; i < points.length; i++) {
        final a = points[i], b = points[(i + 1) % points.length];
        final c = points[(i + 2) % points.length];
        // 相邻边允许同向共线，但不允许折返后重叠。
        if (_orientation(a, b, c) == 0 && _dot(b, a, c) > 0) return null;
        for (var j = i + 1; j < points.length; j++) {
          if (j == i + 1 || (i == 0 && j == points.length - 1)) continue;
          if (_intersects(a, b, points[j], points[(j + 1) % points.length])) {
            return null;
          }
        }
      }
      return List.unmodifiable(points);
    } on Object {
      return null;
    }
  }

  static double _cross(ZoneVertex a, ZoneVertex b, ZoneVertex c) =>
      (b.longitude - a.longitude) * (c.latitude - a.latitude) -
      (b.latitude - a.latitude) * (c.longitude - a.longitude);
  static double _dot(ZoneVertex origin, ZoneVertex a, ZoneVertex b) =>
      (a.longitude - origin.longitude) * (b.longitude - origin.longitude) +
      (a.latitude - origin.latitude) * (b.latitude - origin.latitude);
  static int _orientation(ZoneVertex a, ZoneVertex b, ZoneVertex c) {
    final cross = _cross(a, b, c);
    return cross.abs() <= 1e-14 ? 0 : cross.sign.toInt();
  }

  static bool _onSegment(ZoneVertex a, ZoneVertex b, ZoneVertex p) =>
      p.longitude >= math.min(a.longitude, b.longitude) &&
      p.longitude <= math.max(a.longitude, b.longitude) &&
      p.latitude >= math.min(a.latitude, b.latitude) &&
      p.latitude <= math.max(a.latitude, b.latitude);
  static bool _intersects(
    ZoneVertex a,
    ZoneVertex b,
    ZoneVertex c,
    ZoneVertex d,
  ) {
    final o1 = _orientation(a, b, c),
        o2 = _orientation(a, b, d),
        o3 = _orientation(c, d, a),
        o4 = _orientation(c, d, b);
    if (o1 * o2 < 0 && o3 * o4 < 0) return true;
    return (o1 == 0 && _onSegment(a, b, c)) ||
        (o2 == 0 && _onSegment(a, b, d)) ||
        (o3 == 0 && _onSegment(c, d, a)) ||
        (o4 == 0 && _onSegment(c, d, b));
  }
}
