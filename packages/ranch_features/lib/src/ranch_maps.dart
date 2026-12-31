import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'farm_tasks_page.dart';
import 'field_mutation_feedback.dart';
import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'identity_pages.dart';
import 'inventory_application_sheet.dart';
import 'ranch_database_provider.dart';
import 'ranch_pages.dart';
import 'ranch_day.dart';
import 'task_targets.dart';
import 'task_templates.dart';
import 'zone_geometry.dart';
import 'zone_repository.dart';
import 'map_interaction.dart';
import 'zone_map_bitmaps.dart';

part 'ranch_map_workspace.dart';
part 'ranch_map_search.dart';
part 'map_pins.dart';
part 'zone_editor.dart';

// 只投影本账号、本牧场待同步的整群转场。缓存已反映该移动时不重复扣减。
typedef _PendingMove = ({String flock, String from, String to});
final _pendingMoves = StreamProvider.autoDispose
    .family<List<_PendingMove>, RanchScope>((ref, scope) {
      final db = ref.watch(ranchDatabaseProvider);
      return (db.select(db.offlineFieldQueue)..where(
            (r) =>
                r.accountId.equals(scope.userId) &
                r.ranchId.equals(scope.ranchId) &
                r.kind.equals('livestock_movement') &
                r.status.equals('pending'),
          ))
          .watch()
          .map((rows) {
            rows.sort((a, b) => a.createdAt.compareTo(b.createdAt));
            final moves = <_PendingMove>[];
            for (final row in rows) {
              try {
                if (jsonDecode(row.payloadJson) case {
                  'event_type': 'TRANSFER',
                  'from_zone_id': String from,
                  'to_zone_id': String to,
                } when from != to) {
                  moves.add((flock: row.targetId, from: from, to: to));
                }
              } on FormatException {
                // 损坏的历史记录由同步队列处理。
              }
            }
            return moves;
          });
    });

ZoneMapSummary? _withPendingMoves(
  ZoneMapSummary? summary,
  List<_PendingMove> moves,
) {
  if (summary == null || moves.isEmpty) return summary;
  final zones = {for (final zone in summary.zones) zone.id: zone};
  for (final move in moves) {
    final source = zones[move.from], target = zones[move.to];
    if (source == null || target == null) continue;
    final flock = source.flocks.where((f) => f.id == move.flock).firstOrNull;
    if (flock == null) continue;
    for (final zone in [source, target]) {
      final flocks = [...zone.flocks];
      if (zone == source) {
        flocks.remove(flock);
      } else {
        flocks.add(flock);
      }
      final dse = flocks.fold<double>(
        0,
        (sum, f) => sum + (f.quantity ?? 0) * (f.dsePerHead ?? 0),
      );
      zones[zone.id] = ZoneMapZoneSummary(
        id: zone.id,
        name: zone.name,
        areaHa: zone.areaHa,
        targetDsePerHa: zone.targetDsePerHa,
        lastGrazedAt: zone.lastGrazedAt,
        zoneWithholdingUntil: zone.zoneWithholdingUntil,
        flocks: flocks,
        totalHead: flocks.fold<int>(0, (sum, f) => sum + (f.quantity ?? 0)),
        totalDse: dse,
        dsePerHa: (zone.areaHa ?? 0) > 0 ? dse / zone.areaHa! : null,
      );
    }
  }
  return ZoneMapSummary(
    zones: zones.values.toList(),
    devices: summary.devices,
    pins: summary.pins,
    pendingTransferTasks: summary.pendingTransferTasks,
    recentTransfers: summary.recentTransfers,
  );
}

const _unassignedMapColor = MoxtonColors.mapUnassigned;
const _withholdingBadgeRed = Color(0xFFD9382E);
const _enterpriseCategoryColors = <String, Color>{
  'SHEEP': Color(0xFFF39A50),
  'CATTLE': Color(0xFFE05A47),
  'CROP': Color(0xFF5BD196),
  'FODDER': Color(0xFFA8D85B),
  'PASTURE': Color(0xFF4FD1D9),
  'OVERHEAD': Color(0xFFB58BFF),
};

bool _manager(WidgetRef ref, RanchScope scope) =>
    ref.watch(ranchAuthSessionProvider)?.userId == scope.userId &&
    ref
        .watch(ranchMembershipsProvider)
        .any((r) => r.id == scope.ranchId && r.role.canManageDevices);

bool _canOperateAssets(WidgetRef ref, RanchScope scope) {
  if (ref.watch(ranchAuthSessionProvider)?.userId != scope.userId) return false;
  final membership = ref
      .watch(ranchMembershipsProvider)
      .where((r) => r.id == scope.ranchId)
      .firstOrNull;
  if (membership == null) return false;
  final assetLevel =
      (membership.effectivePerms['asset'] as Map?)?['level'] as String?;
  return const {'operate', 'admin'}.contains(assetLevel);
}

/// 按 V2.1 图层模式计算分区着色（与 Web coloring.ts 保持同口径同色带）。
Map<String, Color> computeRanchZoneColors({
  required RanchMapLayerMode mode,
  required List<LocalZone> zones,
  required Map<String, List<ZoneVertex>> boundaries,
  ZoneMapSummary? summary,
  ZoneMapContext? context,
}) {
  if (mode == RanchMapLayerMode.zone) {
    return _zoneColors(zones);
  }
  if (mode == RanchMapLayerMode.enterprise) {
    final zoneEnt = context?.zoneEnterpriseIds ?? const <String, String>{};
    final entCat = context?.enterpriseCategories ?? const <String, String>{};
    final distinctEnterpriseIds = zoneEnt.values.toSet().toList()..sort();
    return {
      for (final zone in zones)
        zone.zoneId: () {
          final entId = zoneEnt[zone.zoneId];
          if (entId == null || entId.isEmpty) return _unassignedMapColor;
          final cat = entCat[entId];
          if (cat != null && _enterpriseCategoryColors.containsKey(cat)) {
            return _enterpriseCategoryColors[cat]!;
          }
          final idx = distinctEnterpriseIds.indexOf(entId);
          return idx >= 0
              ? MoxtonColors.zonePalette[idx % MoxtonColors.zonePalette.length]
              : _unassignedMapColor;
        }(),
    };
  }
  if (mode == RanchMapLayerMode.landUse) {
    return {
      for (final zone in zones)
        zone.zoneId:
            MoxtonColors.landUsePalette[context?.zoneLandUses[zone.zoneId]] ??
            _unassignedMapColor,
    };
  }
  final byZone = {
    for (final item in summary?.zones ?? const <ZoneMapZoneSummary>[])
      item.id: item,
  };
  return {
    for (final zone in zones)
      zone.zoneId: () {
        final item = byZone[zone.zoneId];
        double? dsePerHa = item?.dsePerHa;
        if (dsePerHa == null && item != null) {
          final pts = boundaries[zone.zoneId];
          final areaHa = (item.areaHa != null && item.areaHa! > 0)
              ? item.areaHa!
              : (pts != null && pts.length >= 3
                    ? ZoneDrawing(pts).hectares
                    : 0.0);
          if (areaHa > 0) {
            dsePerHa = item.totalDse / areaHa;
          }
        }
        return stockingDensityColor(dsePerHa);
      }(),
  };
}

/// 放牧密度（DSE/ha）5 档热力着色，与 Web coloring.ts 严格对齐。
Color stockingDensityColor(double? dsePerHa) {
  if (dsePerHa == null || !dsePerHa.isFinite) return _unassignedMapColor;
  if (dsePerHa <= 0) return const Color(0xFF60A5FA);
  if (dsePerHa < 8) return const Color(0xFF4ADE80);
  if (dsePerHa < 15) return const Color(0xFFFACC15);
  if (dsePerHa < 22) return const Color(0xFFFB923C);
  return const Color(0xFFEF4444);
}

List<LatLng> _curvedTransferPoints(LatLng from, LatLng to, int curveIndex) {
  final dLat = to.latitude - from.latitude;
  final dLng = to.longitude - from.longitude;
  final midLat = (from.latitude + to.latitude) / 2;
  final midLng = (from.longitude + to.longitude) / 2;
  final cosLat = math.cos(midLat * math.pi / 180).abs().clamp(0.15, 1.0);
  final dx = dLng * cosLat;
  final dy = dLat;
  final dist = math.sqrt(dx * dx + dy * dy);
  if (dist < 1e-8) return [from, to];
  final bendSign = curveIndex.isEven ? 1.0 : -1.0;
  final bendMag = dist * (0.14 + (curveIndex ~/ 2) * 0.07);
  final perpX = -dy / dist * bendMag * bendSign;
  final perpY = dx / dist * bendMag * bendSign;
  final ctrlLat = midLat + perpY;
  final ctrlLng = midLng + perpX / cosLat;

  const steps = 12;
  return [
    for (var i = 0; i <= steps; i++)
      () {
        final t = i / steps;
        final inv = 1 - t;
        final lat =
            inv * inv * from.latitude +
            2 * inv * t * ctrlLat +
            t * t * to.latitude;
        final lng =
            inv * inv * from.longitude +
            2 * inv * t * ctrlLng +
            t * t * to.longitude;
        return LatLng(lat, lng);
      }(),
  ];
}

List<LatLng> _transferArrowhead(List<LatLng> curve) {
  if (curve.length < 2) return const [];
  final tip = curve.last;
  final prev = curve[curve.length - 2];
  final cosLat = math.cos(tip.latitude * math.pi / 180).abs().clamp(0.15, 1.0);
  final dx = (tip.longitude - prev.longitude) * cosLat;
  final dy = tip.latitude - prev.latitude;
  final segLen = math.sqrt(dx * dx + dy * dy);
  if (segLen < 1e-9) return const [];
  final totalDx = (curve.last.longitude - curve.first.longitude) * cosLat;
  final totalDy = curve.last.latitude - curve.first.latitude;
  final totalLen = math.sqrt(totalDx * totalDx + totalDy * totalDy);
  final headLen = totalLen * 0.15;
  final ux = dx / segLen;
  final uy = dy / segLen;
  const wingAngle = 0.52; // ~30 deg
  final cosA = math.cos(wingAngle);
  final sinA = math.sin(wingAngle);
  final leftX = -(ux * cosA - uy * sinA) * headLen;
  final leftY = -(ux * sinA + uy * cosA) * headLen;
  final rightX = -(ux * cosA + uy * sinA) * headLen;
  final rightY = -(-ux * sinA + uy * cosA) * headLen;
  return [
    LatLng(tip.latitude + leftY, tip.longitude + leftX / cosLat),
    tip,
    LatLng(tip.latitude + rightY, tip.longitude + rightX / cosLat),
  ];
}

/// 将近 72h 畜群转场记录构造成静态分段箭头，留出两端头数标签的空间，深色衬线保证对比。
Set<Polyline> buildTransferPolylines({
  required List<ZoneMapTransferSummary> transfers,
  required Map<String, List<ZoneVertex>> boundaries,
}) {
  final result = <Polyline>{};
  final pairCounts = <String, int>{};
  for (final transfer in transfers) {
    final fromId = transfer.fromZoneId;
    final toId = transfer.toZoneId;
    if (fromId == null || fromId.isEmpty || fromId == toId) continue;
    final fromPts = boundaries[fromId];
    final toPts = boundaries[toId];
    if (fromPts == null || toPts == null) continue;
    final pairKey = '$fromId->$toId';
    final curveIndex = pairCounts[pairKey] ?? 0;
    pairCounts[pairKey] = curveIndex + 1;
    final curve = _curvedTransferPoints(
      _visualCenter(fromPts),
      _visualCenter(toPts),
      curveIndex,
    );
    final isCamera = transfer.sourceRefType == 'CAMERA_SESSION';
    if (curve.length < 11) continue;
    final color = isCamera ? MoxtonColors.info : MoxtonColors.accentBright;
    final shaft = curve.sublist(2, 11);
    final head = _transferArrowhead(shaft);
    void segment(
      String key,
      List<LatLng> points,
      Color shade,
      int width,
      int z,
    ) {
      if (points.isEmpty) return;
      result.add(
        Polyline(
          polylineId: PolylineId('transfer-$key-${transfer.id}'),
          points: points,
          color: shade,
          width: width,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          zIndex: z,
        ),
      );
    }

    segment('outline', shaft, MoxtonColors.canvas, 8, 3);
    segment('wings', head, MoxtonColors.canvas, 9, 3);
    segment('line', shaft.sublist(0, 4), MoxtonColors.textPrimary, 4, 4);
    segment(
      'middle',
      shaft.sublist(3, 7),
      Color.lerp(MoxtonColors.textPrimary, color, .55)!,
      4,
      4,
    );
    segment('end', shaft.sublist(6), color, 5, 4);
    segment('arrow', head, color, 5, 5);
  }
  return result;
}

Map<String, int> _resolveDeviceCounts(
  Map<String, int> fallback,
  ZoneMapSummary? summary,
) {
  if (summary == null || (summary.devices.isEmpty && fallback.isNotEmpty)) {
    return fallback;
  }
  final counts = <String, int>{};
  for (final device in summary.devices) {
    final zoneId = device.zoneId;
    if (zoneId != null && zoneId.isNotEmpty) {
      counts[zoneId] = (counts[zoneId] ?? 0) + 1;
    }
  }
  return counts;
}

Map<String, List<ZoneVertex>> _boundaries(List<LocalZone> zones) {
  final result = <String, List<ZoneVertex>>{};
  for (final zone in zones) {
    final points = ZoneGeometry.read(zone.boundaryGeoJson);
    if (points != null) result[zone.zoneId] = points;
  }
  return result;
}

LatLng _center(Iterable<ZoneVertex> vertices) {
  final points = vertices.toList();
  if (points.isEmpty) return const LatLng(-25.2744, 133.7751);
  return LatLng(
    points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length,
    points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length,
  );
}

Map<String, Color> _zoneColors(List<LocalZone> zones) {
  final ids = zones.map((z) => z.zoneId).toList(growable: false);
  return {
    for (final z in zones) z.zoneId: MoxtonColors.zoneColor(z.zoneId, ids),
  };
}

bool _pointInPolygon(ZoneVertex p, List<ZoneVertex> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final xi = polygon[i].longitude, yi = polygon[i].latitude;
    final xj = polygon[j].longitude, yj = polygon[j].latitude;
    final intersects =
        ((yi > p.latitude) != (yj > p.latitude)) &&
        (p.longitude <
            (xj - xi) *
                    (p.latitude - yi) /
                    ((yj - yi) == 0 ? 1e-12 : (yj - yi)) +
                xi);
    if (intersects) inside = !inside;
  }
  return inside;
}

/// 计算多边形视觉中心：优先面积加权质心，凹多边形质心落在外部时回退最长内弦中点。
LatLng _visualCenter(List<ZoneVertex> points) {
  if (points.isEmpty) return const LatLng(-25.2744, 133.7751);
  if (points.length < 3) return _center(points);
  var area2 = 0.0;
  var cx = 0.0;
  var cy = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i], b = points[(i + 1) % points.length];
    final cross = a.longitude * b.latitude - b.longitude * a.latitude;
    area2 += cross;
    cx += (a.longitude + b.longitude) * cross;
    cy += (a.latitude + b.latitude) * cross;
  }
  if (area2.abs() > 1e-14) {
    final centroid = ZoneVertex(cx / (3 * area2), cy / (3 * area2));
    if (centroid.valid && _pointInPolygon(centroid, points)) {
      return LatLng(centroid.latitude, centroid.longitude);
    }
  }
  final minY = points.map((p) => p.latitude).reduce(math.min);
  final maxY = points.map((p) => p.latitude).reduce(math.max);
  final midY = (minY + maxY) / 2;
  final xs = <double>[];
  for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
    final a = points[i], b = points[j];
    if ((a.latitude > midY) != (b.latitude > midY)) {
      final t = (midY - a.latitude) / (b.latitude - a.latitude);
      xs.add(a.longitude + t * (b.longitude - a.longitude));
    }
  }
  if (xs.length >= 2) {
    xs.sort();
    var bestX = (xs[0] + xs[1]) / 2;
    var bestSpan = xs[1] - xs[0];
    for (var i = 2; i + 1 < xs.length; i += 2) {
      final span = xs[i + 1] - xs[i];
      if (span > bestSpan) {
        bestSpan = span;
        bestX = (xs[i] + xs[i + 1]) / 2;
      }
    }
    return LatLng(midY, bestX);
  }
  return _center(points);
}

Set<Polygon> _polygons(
  Map<String, List<ZoneVertex>> boundaries,
  Set<String> selectedIds, {
  Map<String, Color> zoneColors = const {},
  Map<String, ZoneHeadRoll> rolls = const {},
  ValueChanged<String>? onSelected,
}) => {
  for (final entry in boundaries.entries)
    Polygon(
      polygonId: PolygonId(entry.key),
      points: entry.value.map((p) => LatLng(p.latitude, p.longitude)).toList(),
      strokeColor: Color.lerp(
        zoneColors[entry.key] ?? MoxtonColors.accentBright,
        MoxtonColors.textPrimary,
        rolls[entry.key]?.pulse ?? 0,
      )!,
      fillColor: (zoneColors[entry.key] ?? MoxtonColors.accentBright)
          .withValues(
            alpha: selectedIds.contains(entry.key)
                ? .22
                : selectedIds.isEmpty
                ? .15
                : .10,
          ),
      strokeWidth:
          (selectedIds.contains(entry.key) ? 3 : 2) +
          ((rolls[entry.key]?.pulse ?? 0) * 3).round(),
      consumeTapEvents: onSelected != null,
      onTap: onSelected == null ? null : () => onSelected(entry.key),
    ),
};

/// 原生地图仅在联网且平台确认配置密钥后构造；其余状态使用应用自绘轮廓。
class RanchMapCard extends ConsumerStatefulWidget {
  const RanchMapCard({
    required this.scope,
    required this.zones,
    this.selectedZoneId,
    this.selectedZoneIds = const {},
    this.deviceCounts = const {},
    this.zoneColors = const {},
    this.fitAllTrigger = 0,
    this.panelExpansion = 0.5,
    this.statusToast,
    this.onSelected,
    this.onFitAll,
    this.height = 240,
    super.key,
  });
  final RanchScope scope;
  final List<LocalZone> zones;
  final String? selectedZoneId;
  final Set<String> selectedZoneIds;
  final Map<String, int> deviceCounts;
  final Map<String, Color> zoneColors;
  final int fitAllTrigger;
  final double panelExpansion;
  final String? statusToast;
  final ValueChanged<String>? onSelected;
  final VoidCallback? onFitAll;
  final double height;
  @override
  ConsumerState<RanchMapCard> createState() => _RanchMapCardState();
}

class _RanchMapCardState extends ConsumerState<RanchMapCard> {
  GoogleMapController? _map;
  LatLng? _outlineCenter;
  bool _restoringCamera = false;
  bool _manualRefreshing = false;
  final _bitmaps = ZoneMapBitmaps();
  Set<Marker> _deviceMarkers = {};
  int _markerEpoch = 0;
  String? _markerSignature;

  Future<void> _refreshSummary() async {
    if (_manualRefreshing) return;
    setState(() {
      _manualRefreshing = true;
    });
    try {
      await ref.read(ranchZoneListRefreshProvider(widget.scope))();
    } finally {
      if (mounted) {
        setState(() {
          _manualRefreshing = false;
        });
      }
    }
  }

  Set<String> get _selectedIds => {
    if (widget.selectedZoneId != null && widget.selectedZoneId!.isNotEmpty)
      widget.selectedZoneId!,
    ...widget.selectedZoneIds,
  };

  Map<String, Color> get _resolvedColors => widget.zoneColors.isNotEmpty
      ? widget.zoneColors
      : _zoneColors(widget.zones);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleMarkerRefresh(
      colors: _resolvedColors,
      zoneSummaries: const {},
      headUnit: RanchStrings.of(context).text('mapHeadUnit'),
    );
  }

  @override
  void didUpdateWidget(covariant RanchMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSelected = {
      if (oldWidget.selectedZoneId != null &&
          oldWidget.selectedZoneId!.isNotEmpty)
        oldWidget.selectedZoneId!,
      ...oldWidget.selectedZoneIds,
    };
    final newSelected = _selectedIds;
    if (oldWidget.scope != widget.scope) {
      _map = null;
      _markerSignature = null;
      _deviceMarkers = {};
    } else if (oldWidget.fitAllTrigger != widget.fitAllTrigger) {
      if (!_restoringCamera) unawaited(_fitAll());
    } else if (!setEquals(oldSelected, newSelected)) {
      if (!_restoringCamera) unawaited(_fitSelection());
    } else if ((oldWidget.panelExpansion - widget.panelExpansion).abs() >=
        0.18) {
      if (!_restoringCamera) unawaited(_fitSelection());
    } else if (_boundaries(oldWidget.zones).isEmpty &&
        _boundaries(widget.zones).isNotEmpty &&
        !ref.read(ranchMapViewProvider(widget.scope)).fittedZones) {
      unawaited(_fitSelection());
    }
  }

  @override
  void dispose() {
    _markerEpoch++;
    super.dispose();
  }

  Set<String> _visibleMarkerZoneIds(
    Map<String, List<ZoneVertex>> boundaries,
    Set<String> selectedIds,
  ) {
    if (boundaries.length <= 1) return boundaries.keys.toSet();
    if (selectedIds.length == 1 && boundaries.containsKey(selectedIds.single)) {
      return selectedIds;
    }
    return const {};
  }

  void _scheduleMarkerRefresh({
    required Map<String, Color> colors,
    required Map<String, ZoneMapZoneSummary> zoneSummaries,
    required String headUnit,
  }) {
    final boundaries = _boundaries(widget.zones);
    final selectedIds = _selectedIds;
    final visibleIds = _visibleMarkerZoneIds(boundaries, selectedIds);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final sortedSelected = selectedIds.toList()..sort();
    final sortedVisible = visibleIds.toList()..sort();
    final parts = <String>[
      '$ratio',
      '${scaler.scale(11)}',
      '${scaler.scale(13)}',
      headUnit,
      sortedSelected.join(','),
      sortedVisible.join(','),
      for (final zone in widget.zones)
        if (visibleIds.contains(zone.zoneId) &&
            boundaries.containsKey(zone.zoneId))
          () {
            final summary = zoneSummaries[zone.zoneId];
            final head = summary?.totalHead ?? 0;
            final whp = summary?.flocks.any((f) => f.inWithholding) ?? false;
            return '${zone.zoneId}:${zone.name}:$head:$whp:${colors[zone.zoneId]?.toARGB32()}:${zone.boundaryGeoJson}';
          }(),
    ];
    final sig = parts.join('|');
    if (sig == _markerSignature) return;
    _markerSignature = sig;
    unawaited(
      _rebuildDeviceMarkers(
        boundaries,
        visibleIds,
        colors,
        selectedIds,
        zoneSummaries,
        headUnit,
        ratio,
        scaler,
      ),
    );
  }

  Future<void> _rebuildDeviceMarkers(
    Map<String, List<ZoneVertex>> boundaries,
    Set<String> visibleIds,
    Map<String, Color> colors,
    Set<String> selectedIds,
    Map<String, ZoneMapZoneSummary> zoneSummaries,
    String headUnit,
    double ratio,
    TextScaler scaler,
  ) async {
    final epoch = ++_markerEpoch;
    final entries =
        <
          ({
            LocalZone zone,
            List<ZoneVertex> points,
            int headcount,
            bool hasWithholding,
          })
        >[
          for (final zone in widget.zones)
            if (visibleIds.contains(zone.zoneId))
              if (boundaries[zone.zoneId] case final points?)
                () {
                  final summary = zoneSummaries[zone.zoneId];
                  return (
                    zone: zone,
                    points: points,
                    headcount: summary?.totalHead ?? 0,
                    hasWithholding:
                        summary?.flocks.any((f) => f.inWithholding) ?? false,
                  );
                }(),
        ];
    if (entries.isEmpty) {
      if (mounted && _deviceMarkers.isNotEmpty) {
        setState(() => _deviceMarkers = {});
      }
      return;
    }
    try {
      final icons = await Future.wait([
        for (final entry in entries)
          _bitmaps.zoneFieldStatusBadge(
            headcount: entry.headcount,
            hasWithholding: entry.hasWithholding,
            zoneLabel: entry.zone.name,
            headUnit: headUnit,
            zoneColor: colors[entry.zone.zoneId] ?? MoxtonColors.accentBright,
            selected: selectedIds.contains(entry.zone.zoneId),
            ratio: ratio,
            textScaler: scaler,
          ),
      ]);
      if (!mounted || epoch != _markerEpoch) return;
      setState(() {
        _deviceMarkers = {
          for (var i = 0; i < entries.length; i++)
            Marker(
              markerId: MarkerId('zone-devices-${entries[i].zone.zoneId}'),
              position: _visualCenter(entries[i].points),
              icon: icons[i],
              anchor: const Offset(.5, .5),
              infoWindow: InfoWindow(title: entries[i].zone.name),
              consumeTapEvents: widget.onSelected != null,
              onTap: widget.onSelected == null
                  ? null
                  : () => widget.onSelected!(entries[i].zone.zoneId),
              zIndexInt: selectedIds.contains(entries[i].zone.zoneId) ? 3 : 2,
            ),
        };
      });
    } on Object {
      /* 图标位图渲染失败时保留原生多边形交互，不阻塞地图浏览。 */
    }
  }

  Future<void> _fitAll() async {
    final animate = !mounted || !MediaQuery.disableAnimationsOf(context);
    final allPoints = _boundaries(
      widget.zones,
    ).values.expand((p) => p).toList();
    final pad = widget.height < 180 ? 12.0 : 18.0;
    if (_map != null && allPoints.isNotEmpty) {
      ref.read(ranchMapViewProvider(widget.scope)).fittedZones = true;
      await _fitMap(_map, allPoints, padding: pad, animate: animate);
      return;
    }
    if (_map != null) {
      try {
        final update = CameraUpdate.newCameraPosition(
          _defaultRanchCamera(ref, widget.scope),
        );
        if (animate) {
          await _map!.animateCamera(update);
        } else {
          await _map!.moveCamera(update);
        }
      } on Object {
        /* 离开页面后不再操纵已释放的原生控制器。 */
      }
    }
  }

  Future<void> _fitSelection() {
    final selectedIds = _selectedIds;
    if (selectedIds.isEmpty) return _fitAll();
    final boundaries = _boundaries(widget.zones);
    final selectedPoints = <ZoneVertex>[
      for (final id in selectedIds)
        if (boundaries[id] case final pts?) ...pts,
    ];
    if (selectedPoints.isEmpty) return Future.value();
    final animate = !mounted || !MediaQuery.disableAnimationsOf(context);
    final pad = widget.height < 180 ? 12.0 : 18.0;
    if (_map != null) {
      ref.read(ranchMapViewProvider(widget.scope)).fittedZones = true;
    }
    return _fitMap(_map, selectedPoints, padding: pad, animate: animate);
  }

  void _handleFitAllTap() {
    if (widget.onFitAll != null) {
      widget.onFitAll!();
      return;
    }
    if (_selectedIds.isNotEmpty) {
      widget.onSelected?.call('');
    }
    unawaited(_fitAll());
  }

  Future<void> _expand() async {
    final scope = widget.scope;
    final selectedIds = _selectedIds;
    final selected = await Navigator.of(context, rootNavigator: true)
        .push<String>(
          MaterialPageRoute(
            builder: (_) => RanchMapWorkspacePage(
              scope: widget.scope,
              selectedZoneId: selectedIds.length == 1
                  ? selectedIds.single
                  : null,
            ),
          ),
        );
    if (!mounted || widget.scope != scope) return;
    _restoringCamera = true;
    if (selected != null) widget.onSelected?.call(selected);
    final camera = ref.read(ranchMapViewProvider(scope)).camera;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _restoringCamera = false;
    });
    setState(() {});
    if (camera != null && _map != null) {
      try {
        await _map!.moveCamera(CameraUpdate.newCameraPosition(camera));
      } on Object {
        /* 全屏返回期间原生地图可能已释放。 */
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context), scope = widget.scope;
    final refresh = ref.watch(ranchHomeZoneRefreshProvider(scope));
    final issue = refresh.error as ZoneRefreshIssue?;
    final mapSummary = _withPendingMoves(
      ref.watch(ranchZoneMapSummaryProvider(scope)).valueOrNull,
      ref.watch(_pendingMoves(scope)).valueOrNull ?? const [],
    );
    final mapContext = ref
        .watch(ranchZoneMapContextProvider(scope))
        .valueOrNull;
    final internet = ref.watch(ranchInternetProvider),
        online = internet.valueOrNull == true,
        configured = ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final view = ref.read(ranchMapViewProvider(scope));
    if (online && configured) view.loadedNativeOnce = true;
    final showNative = configured && (online || view.loadedNativeOnce);
    final canPin = _canOperateAssets(ref, scope);
    final pins =
        mapSummary?.pins
            .where((p) => p.visible(facilities: view.showFacilities))
            .toList() ??
        <ZoneMapPin>[];
    void openPin(ZoneMapPin pin) => _openPin(context, ref, scope, pin, canPin);
    final compact = widget.height < 216;
    final showLegend = view.layerMode == RanchMapLayerMode.landUse;
    final offlineNotice = online && configured
        ? null
        : Text(
            strings.text(showNative ? 'mapOfflineCached' : 'mapOffline'),
            style: Theme.of(context).textTheme.labelSmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          );
    final boundaries = _boundaries(widget.zones);
    final zoneSummaries = {
      for (final z in mapSummary?.zones ?? const <ZoneMapZoneSummary>[])
        z.id: z,
    };
    final effectiveDeviceCounts = _resolveDeviceCounts(
      widget.deviceCounts,
      mapSummary,
    );
    final colors = view.layerMode == RanchMapLayerMode.zone
        ? _resolvedColors
        : computeRanchZoneColors(
            mode: view.layerMode,
            zones: widget.zones,
            boundaries: boundaries,
            summary: mapSummary,
            context: mapContext,
          );
    final header = showLegend
        ? _LandUseLegend(
            compact: true,
            notice: offlineNotice,
            hasUnset: colors.containsValue(MoxtonColors.mapUnassigned),
          )
        : offlineNotice == null
        ? null
        : MoxtonMapControl(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.tight,
                vertical: MoxtonSpacing.iconGap,
              ),
              child: offlineNotice,
            ),
          );
    final selectedIds = _selectedIds;
    final headUnit = strings.text('mapHeadUnit');
    final transferPolylines = view.showTransfers && mapSummary != null
        ? buildTransferPolylines(
            transfers: mapSummary.recentTransfers,
            boundaries: boundaries,
          )
        : const <Polyline>{};
    if (showNative) {
      _scheduleMarkerRefresh(
        colors: colors,
        zoneSummaries: zoneSummaries,
        headUnit: headUnit,
      );
    }
    final mapCameraPadding = MoxtonMapCameraMath.unoccludedMapPadding(
      topChrome: compact ? 12 : 16,
      bottomPanelHeight: compact ? 12 : 16,
      horizontal: compact ? 44 : 52,
      extraBottom: 0,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(MoxtonRadius.card),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: showNative
                  ? GoogleMap(
                      key: ValueKey(scope),
                      initialCameraPosition: _ranchCamera(
                        ref,
                        scope,
                        boundaries.values.expand((p) => p),
                      ),
                      mapType: view.type,
                      padding: mapCameraPadding,
                      gestureRecognizers: {
                        Factory<OneSequenceGestureRecognizer>(
                          () => EagerGestureRecognizer(),
                        ),
                      },
                      myLocationButtonEnabled: false,
                      mapToolbarEnabled: false,
                      zoomControlsEnabled: false,
                      compassEnabled: false,
                      onMapCreated: (controller) {
                        _map = controller;
                        if (!view.fittedZones) unawaited(_fitSelection());
                      },
                      onCameraMove: (camera) => view.camera = camera,
                      polygons: _polygons(
                        boundaries,
                        selectedIds,
                        zoneColors: colors,
                        onSelected: widget.onSelected,
                      ),
                      polylines: transferPolylines,
                      markers: {
                        ..._deviceMarkers,
                        ..._pinMarkers(context, ref, pins, openPin),
                      },
                    )
                  : ColoredBox(
                      color: MoxtonColors.surface,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              MoxtonSpacing.tight,
                              MoxtonSpacing.tight,
                              MoxtonSpacing.tight,
                              0,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child:
                                  issue == ZoneRefreshIssue.unauthorized &&
                                      online
                                  ? const SizedBox(
                                      height: kMinInteractiveDimension,
                                    )
                                  : header,
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding:
                                  EdgeInsets.symmetric(
                                    horizontal: compact
                                        ? MoxtonSpacing.tight +
                                              kMinInteractiveDimension +
                                              MoxtonSpacing.inline
                                        : MoxtonSpacing.tight,
                                  ).copyWith(
                                    bottom: compact
                                        ? MoxtonSpacing.inline
                                        : MoxtonSpacing.mapActionOffset,
                                  ),
                              child: RanchOfflineOutline(
                                pins: pins,
                                onPin: openPin,
                                onCenter: canPin
                                    ? (center) => _outlineCenter = center
                                    : null,
                                boundaries: boundaries,
                                selectedZoneId: selectedIds.length == 1
                                    ? selectedIds.single
                                    : null,
                                selectedZoneIds: selectedIds,
                                panelExpansion: widget.panelExpansion,
                                compactLabels: true,
                                zoneColors: colors,
                                deviceCounts: effectiveDeviceCounts,
                                zoneSummaries: zoneSummaries,
                                transfers:
                                    mapSummary?.recentTransfers ?? const [],
                                showTransfers: view.showTransfers,
                                headUnit: headUnit,
                                zoneNames: {
                                  for (final z in widget.zones)
                                    z.zoneId: z.name,
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            if (showNative &&
                header != null &&
                issue != ZoneRefreshIssue.unauthorized)
              Positioned(
                top: MoxtonSpacing.tight,
                left: MoxtonSpacing.tight,
                right: MoxtonSpacing.mapActionOffset,
                child: Align(alignment: Alignment.centerLeft, child: header),
              ),
            () {
              final double edgePad;
              final double gap;
              final double secondarySize;
              final double coreSize;
              if (!showNative) {
                edgePad = MoxtonSpacing.tight;
                gap = MoxtonSpacing.iconGap;
                secondarySize = kMinInteractiveDimension;
                coreSize = kMinInteractiveDimension;
              } else if (widget.height >= 176) {
                edgePad = MoxtonSpacing.iconGap;
                gap = MoxtonSpacing.iconGap;
                secondarySize = kMinInteractiveDimension;
                coreSize = kMinInteractiveDimension;
              } else if (widget.height >= 152) {
                edgePad = MoxtonSpacing.inline;
                gap = ((widget.height - 144) / 2).clamp(4.0, 6.0);
                secondarySize = 44;
                coreSize = kMinInteractiveDimension;
              } else {
                edgePad = 2;
                gap = 2;
                secondarySize = 44;
                coreSize = 44;
              }
              final actionColumn = Column(
                key: const ValueKey('home-map-right-actions'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MapAction(
                    key: const ValueKey('home-map-layers-btn'),
                    icon: Icons.layers_outlined,
                    label: strings.text('mapLayers'),
                    size: secondarySize,
                    active:
                        view.layerMode != RanchMapLayerMode.zone ||
                        view.showTransfers ||
                        view.showFacilities,
                    onPressed: () => _showMapLayers(
                      context,
                      view,
                      native: showNative,
                      count: mapSummary?.recentTransfers.length ?? 0,
                      updateMap: setState,
                    ),
                  ),
                  SizedBox(height: gap),
                  if (showNative) ...[
                    _MapAction(
                      key: const ValueKey('home-map-fit-all-btn'),
                      icon: Icons.center_focus_strong,
                      label: strings.text('mapFitAll'),
                      size: secondarySize,
                      onPressed: _handleFitAllTap,
                    ),
                    SizedBox(height: gap),
                  ],
                  _MapAction(
                    key: const ValueKey('home-map-fullscreen-btn'),
                    icon: Icons.fullscreen,
                    label: strings.text('mapExpand'),
                    size: coreSize,
                    onPressed: _expand,
                  ),
                ],
              );
              return Positioned(
                top: edgePad,
                bottom: edgePad,
                right: MoxtonSpacing.tight,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: widget.height < 152 && showNative
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.bottomRight,
                          child: actionColumn,
                        )
                      : actionColumn,
                ),
              );
            }(),
            if (showNative && canPin)
              const Center(
                child: IgnorePointer(
                  child: Icon(Icons.add, color: MoxtonColors.textPrimary),
                ),
              ),
            Positioned(
              left: MoxtonSpacing.tight,
              bottom: MoxtonSpacing.tight,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (online && !configured && !compact)
                    Text(
                      strings.text('mapMissingKey'),
                      style: Theme.of(context).textTheme.labelSmall,
                    )
                  else if (!(online && configured) &&
                      !internet.isLoading &&
                      (!canPin || !compact))
                    _MapAction(
                      icon: Icons.refresh,
                      label: strings.text(
                        configured ? 'mapRetry' : 'mapMissingKey',
                      ),
                      onPressed: () => ref.invalidate(ranchInternetProvider),
                    ),
                  if (canPin)
                    MoxtonMapControl(
                      child: TextButton.icon(
                        key: const ValueKey('home-add-pin'),
                        icon: const Icon(Icons.add_location_alt_outlined),
                        label: Text(strings.text('pinAdd')),
                        onPressed: () => _addPin(
                          context,
                          ref,
                          scope,
                          (!showNative ? _outlineCenter : null) ??
                              _ranchCamera(
                                ref,
                                scope,
                                boundaries.values.expand((p) => p),
                              ).target,
                          setState,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (widget.statusToast != null && widget.statusToast!.isNotEmpty)
              Positioned(
                bottom: canPin
                    ? MoxtonSpacing.mapActionOffset
                    : MoxtonSpacing.tight,
                left: MoxtonSpacing.tight,
                right: MoxtonSpacing.mapActionOffset,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: MoxtonMapStatusToast(
                    visible: online && configured,
                    label: widget.statusToast!,
                    onTap: _handleFitAllTap,
                  ),
                ),
              ),
            if (issue != null && online)
              Positioned(
                top: showLegend && issue != ZoneRefreshIssue.unauthorized
                    ? MoxtonSpacing.mapActionOffset
                    : MoxtonSpacing.tight,
                left: MoxtonSpacing.tight,
                right: MoxtonSpacing.mapActionOffset,
                child: issue == ZoneRefreshIssue.unauthorized
                    ? const _LoginBanner()
                    : MoxtonMapControl(
                        child: TextButton(
                          onPressed: _refreshSummary,
                          child: Text(strings.text(issue.messageKey)),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class RanchOfflineOutline extends StatefulWidget {
  const RanchOfflineOutline({
    required this.boundaries,
    this.selectedZoneId,
    this.selectedZoneIds = const {},
    this.panelExpansion = 0.5,
    this.pins = const [],
    this.onPin,
    this.onCenter,
    this.bottomOcclusion = 0.0,
    this.compactLabels = false,
    this.zoneColors = const {},
    this.deviceCounts = const {},
    this.zoneNames = const {},
    this.zoneSummaries = const {},
    this.transfers = const [],
    this.rolls = const {},
    this.showTransfers = false,
    this.headUnit = 'hd',
    super.key,
  });
  final Map<String, List<ZoneVertex>> boundaries;
  final String? selectedZoneId;
  final Set<String> selectedZoneIds;
  final double panelExpansion;
  final List<ZoneMapPin> pins;
  final ValueChanged<ZoneMapPin>? onPin;
  final ValueChanged<LatLng?>? onCenter;
  final double bottomOcclusion;
  final bool compactLabels;
  final Map<String, Color> zoneColors;
  final Map<String, int> deviceCounts;
  final Map<String, String> zoneNames;
  final Map<String, ZoneMapZoneSummary> zoneSummaries;
  final List<ZoneMapTransferSummary> transfers;
  final Map<String, ZoneHeadRoll> rolls;
  final bool showTransfers;
  final String headUnit;

  @override
  State<RanchOfflineOutline> createState() => _RanchOfflineOutlineState();
}

class _RanchOfflineOutlineState extends State<RanchOfflineOutline> {
  Offset _pan = Offset.zero;
  @override
  void didUpdateWidget(RanchOfflineOutline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedZoneId != widget.selectedZoneId ||
        !setEquals(oldWidget.selectedZoneIds, widget.selectedZoneIds) ||
        !setEquals(
          oldWidget.boundaries.keys.toSet(),
          widget.boundaries.keys.toSet(),
        )) {
      _pan = Offset.zero;
      widget.onCenter?.call(null);
    }
  }

  Set<String> get _selectedIds => {
    if (widget.selectedZoneId != null && widget.selectedZoneId!.isNotEmpty)
      widget.selectedZoneId!,
    ...widget.selectedZoneIds,
  };

  @override
  Widget build(BuildContext context) {
    final selectedIds = _selectedIds;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final targetFocus = selectedIds.isNotEmpty ? 1.0 : 0.0;
    final targetZoom = MoxtonMapCameraMath.outlineZoomFactor(
      panelExpansion: widget.panelExpansion,
      hasSelection: selectedIds.isNotEmpty,
    );
    return Semantics(
      label: [
        RanchStrings.of(context).text('mapOffline'),
        for (final id in widget.boundaries.keys)
          if (widget.zoneNames[id] != null) widget.zoneNames[id]!,
      ].join(', '),
      child: widget.boundaries.isEmpty && widget.pins.isEmpty
          ? Center(
              child: Padding(
                padding: MoxtonSpacing.cardPadding,
                child: Text(
                  RanchStrings.of(context).text('mapEmpty'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : TweenAnimationBuilder<double>(
              tween: Tween<double>(end: targetFocus),
              duration: duration,
              curve: Curves.easeOutCubic,
              builder: (context, focusT, _) => TweenAnimationBuilder<double>(
                tween: Tween<double>(end: targetZoom),
                duration: duration,
                curve: Curves.easeOutCubic,
                builder: (context, zoomT, _) => TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: widget.bottomOcclusion),
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  builder: (context, occlusionT, _) => LayoutBuilder(
                    builder: (context, box) {
                      final painter = _BoundaryPainter(
                        widget.boundaries,
                        selectedIds,
                        widget.zoneColors,
                        widget.deviceCounts,
                        widget.zoneNames,
                        MediaQuery.textScalerOf(context),
                        zoneSummaries: widget.zoneSummaries,
                        transfers: widget.transfers,
                        rolls: widget.rolls,
                        showTransfers: widget.showTransfers,
                        headUnit: widget.headUnit,
                        focusBlend: focusT,
                        zoomFactor: zoomT,
                        pan: _pan,
                        crosshair: widget.onCenter != null,
                        pins: widget.pins,
                        bottomOcclusion: occlusionT,
                        compactLabels: widget.compactLabels,
                      );
                      final size = box.biggest;
                      final projection = painter.projection(size);
                      widget.onCenter?.call(projection.center);
                      return ClipRect(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onPanUpdate: widget.onCenter == null
                              ? null
                              : (drag) => setState(() => _pan += drag.delta),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(painter: painter),
                              if (widget.onCenter != null)
                                const Center(
                                  child: IgnorePointer(
                                    child: Icon(
                                      Icons.add,
                                      color: MoxtonColors.textPrimary,
                                    ),
                                  ),
                                ),
                              for (final pin in widget.pins)
                                Positioned.fromRect(
                                  rect: Rect.fromCenter(
                                    center: projection.project(
                                      pin.lng,
                                      pin.lat,
                                    ),
                                    width: kMinInteractiveDimension,
                                    height: kMinInteractiveDimension,
                                  ),
                                  child: IconButton(
                                    key: ValueKey('map-pin-${pin.id}'),
                                    tooltip: pin.name,
                                    icon: CircleAvatar(
                                      radius: MoxtonSpacing.regular,
                                      backgroundColor: MoxtonColors.overlay,
                                      child: Icon(
                                        pin.type.icon,
                                        color: pin.type.color,
                                      ),
                                    ),
                                    onPressed: () => widget.onPin?.call(pin),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
    );
  }
}

class _BoundaryPainter extends CustomPainter {
  const _BoundaryPainter(
    this.boundaries,
    this.selectedZoneIds,
    this.zoneColors,
    this.deviceCounts,
    this.zoneNames,
    this.textScaler, {
    this.zoneSummaries = const {},
    this.transfers = const [],
    this.rolls = const {},
    this.showTransfers = false,
    this.headUnit = 'hd',
    required this.pan,
    required this.crosshair,
    required this.pins,
    this.focusBlend = 0.0,
    this.zoomFactor = 1.0,
    this.bottomOcclusion = 0.0,
    this.compactLabels = false,
  });
  final Map<String, List<ZoneVertex>> boundaries;
  final Set<String> selectedZoneIds;
  final Map<String, Color> zoneColors;
  final Map<String, int> deviceCounts;
  final Map<String, String> zoneNames;
  final Map<String, ZoneMapZoneSummary> zoneSummaries;
  final List<ZoneMapTransferSummary> transfers;
  final Map<String, ZoneHeadRoll> rolls;
  final bool showTransfers;
  final String headUnit;
  final TextScaler textScaler;
  final double focusBlend;
  final double zoomFactor;
  final double bottomOcclusion;
  final bool compactLabels;
  final Offset pan;
  final bool crosshair;
  final List<ZoneMapPin> pins;
  ({
    double usableHeight,
    Offset Function(double, double) project,
    LatLng center,
  })
  projection(Size size) {
    final all = [
      ...boundaries.values.expand((p) => p),
      for (final p in pins) ZoneVertex(p.lng, p.lat),
    ];
    if (all.length == 1) {
      all.addAll([
        ZoneVertex(all.first.longitude - .002, all.first.latitude - .002),
        ZoneVertex(all.first.longitude + .002, all.first.latitude + .002),
      ]);
    }
    final usableHeight = math.max(
      40.0,
      size.height - bottomOcclusion.clamp(0.0, size.height * 0.65),
    );
    final allMinX = all.map((p) => p.longitude).reduce(math.min),
        allMaxX = all.map((p) => p.longitude).reduce(math.max);
    final allMinY = all.map((p) => p.latitude).reduce(math.min),
        allMaxY = all.map((p) => p.latitude).reduce(math.max);
    final selectedPts = <ZoneVertex>[
      for (final id in selectedZoneIds)
        if (boundaries[id] case final pts?) ...pts,
    ];
    final targetPts = selectedPts.isNotEmpty ? selectedPts : all;
    final selMinX = targetPts.map((p) => p.longitude).reduce(math.min),
        selMaxX = targetPts.map((p) => p.longitude).reduce(math.max);
    final selMinY = targetPts.map((p) => p.latitude).reduce(math.min),
        selMaxY = targetPts.map((p) => p.latitude).reduce(math.max);
    final blend = focusBlend.clamp(0.0, 1.0);
    final minX = allMinX + (selMinX - allMinX) * blend;
    final maxX = allMaxX + (selMaxX - allMaxX) * blend;
    final minY = allMinY + (selMinY - allMinY) * blend;
    final maxY = allMaxY + (selMaxY - allMaxY) * blend;
    final longitudeScale = math
        .cos((minY + maxY) / 2 * math.pi / 180)
        .abs()
        .clamp(.01, 1.0);
    final width = math.max((maxX - minX) * longitudeScale, 1e-8),
        height = math.max(maxY - minY, 1e-8);
    final baseScale = math.min(
      (size.width - 24) / width,
      (usableHeight - 24) / height,
    );
    final scale = math.max(1.0, baseScale * zoomFactor.clamp(0.92, 1.26));
    final origin =
        pan +
        Offset(
          (size.width - width * scale) / 2,
          (usableHeight - height * scale) / 2,
        );
    Offset project(double lng, double lat) => Offset(
      origin.dx + (lng - minX) * longitudeScale * scale,
      origin.dy + (maxY - lat) * scale,
    );
    return (
      usableHeight: usableHeight,
      project: project,
      center: LatLng(
        maxY - (usableHeight / 2 - origin.dy) / scale,
        minX + (size.width / 2 - origin.dx) / (longitudeScale * scale),
      ),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final (:usableHeight, :project, center: _) = projection(size);
    final extents = <String, Rect>{};
    for (final entry in boundaries.entries) {
      final path = Path();
      for (var i = 0; i < entry.value.length; i++) {
        final p = entry.value[i];
        final offset = project(p.longitude, p.latitude);
        if (i == 0) {
          path.moveTo(offset.dx, offset.dy);
        } else {
          path.lineTo(offset.dx, offset.dy);
        }
      }
      path.close();
      extents[entry.key] = path.getBounds();
      final color = zoneColors[entry.key] ?? MoxtonColors.accentBright;
      final selected = selectedZoneIds.contains(entry.key);
      final pulse = rolls[entry.key]?.pulse ?? 0;
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(
            alpha: selected
                ? .24
                : selectedZoneIds.isEmpty
                ? .18
                : .11,
          ),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = Color.lerp(color, MoxtonColors.textPrimary, pulse)!
          ..style = PaintingStyle.stroke
          ..strokeWidth = (selected ? 3 : 2) + pulse * 2,
      );
    }
    if (showTransfers && transfers.isNotEmpty) {
      for (final line in buildTransferPolylines(
        transfers: transfers,
        boundaries: boundaries,
      )) {
        final path = Path();
        for (final p in line.points) {
          final point = project(p.longitude, p.latitude);
          if (p == line.points.first) {
            path.moveTo(point.dx, point.dy);
          } else {
            path.lineTo(point.dx, point.dy);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = line.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = line.width / 2
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    final placed = <Rect>[
      if (crosshair)
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: MoxtonIconSize.prominent,
          height: MoxtonIconSize.prominent,
        ),
      for (final p in pins)
        Rect.fromCenter(
          center: project(p.lng, p.lat),
          width: MoxtonSpacing.regular * 2,
          height: MoxtonSpacing.regular * 2,
        ),
    ];
    final deltas = <(ZoneHeadRoll, Rect)>[];
    final hideUnselected = compactLabels && boundaries.length > 1;
    final onlySelectedId = hideUnselected && selectedZoneIds.length == 1
        ? selectedZoneIds.single
        : null;
    for (final entry in boundaries.entries) {
      if (hideUnselected && entry.key != onlySelectedId) continue;
      if (entry.value.isEmpty || size.width < 32 || usableHeight < 24) continue;
      final summary = zoneSummaries[entry.key];
      final headcount = summary?.totalHead ?? 0;
      final hasWithholding =
          summary?.flocks.any((f) => f.inWithholding) ?? false;
      final name = zoneNames[entry.key]?.trim() ?? '';
      if (name.isEmpty && headcount <= 0 && !hasWithholding) {
        continue;
      }
      final color = zoneColors[entry.key] ?? MoxtonColors.accentBright;
      final geo = _visualCenter(entry.value);
      final center = project(geo.longitude, geo.latitude);
      final roll = rolls[entry.key];
      final showLivestock = headcount > 0 || roll != null;
      final livestockSpace = showLivestock ? 18.0 : 0.0;
      final rollSize = roll == null
          ? null
          : (TextPainter(
              text: TextSpan(
                text: '${math.max(roll.before, roll.after)}$headUnit ',
                style: MoxtonType.tooltip,
              ),
              textDirection: TextDirection.ltr,
              textScaler: textScaler,
            )..layout());
      final rollWidth = rollSize?.width ?? 0;
      final wBadgeSpace = hasWithholding ? 18.0 : 0.0;
      final label =
          TextPainter(
            text: TextSpan(
              style: MoxtonType.tooltip,
              children: [
                if (headcount > 0 && roll == null)
                  TextSpan(
                    text: '$headcount$headUnit${name.isEmpty ? '' : ' '}',
                    style: const TextStyle(
                      color: MoxtonColors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                TextSpan(text: name),
              ],
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
            textScaler: textScaler,
          )..layout(
            maxWidth: math.max(
              0,
              math.min(size.width - 24 - wBadgeSpace - livestockSpace, 156) -
                  rollWidth,
            ),
          );
      final width = math.min(
            size.width,
            label.width + 16 + wBadgeSpace + livestockSpace + rollWidth,
          ),
          height = math.min(
            usableHeight,
            math.max(label.height, rollSize?.height ?? 0) + 8,
          );
      rollSize?.dispose();
      // 小轮廓旁挂名称，避免首页的胶囊遮住整个地块。
      final bounds = extents[entry.key]!;
      final alignLeft = center.dx < size.width / 2;
      final outside = alignLeft
          ? bounds.left - width - MoxtonSpacing.tight
          : bounds.right + MoxtonSpacing.tight;
      final side =
          (bounds.width < width || bounds.height < height) &&
          (alignLeft ? center.dx : size.width - center.dx) >=
              width + MoxtonSpacing.inline;
      final x = side ? outside : center.dx - width / 2;
      if (!(Offset.zero & size).overlaps(bounds)) continue;
      Rect position(double offset) => Rect.fromLTWH(
        x.clamp(0.0, size.width - width),
        (center.dy - height / 2 + offset).clamp(0.0, usableHeight - height),
        width,
        height,
      );
      var rect = position(0);
      for (final step in [0, 1, -1, 2, -2, 3, -3]) {
        final candidate = position(step * (height + 4));
        if (!placed.any((r) => r.overlaps(candidate))) {
          rect = candidate;
          break;
        }
      }
      if (placed.any((r) => r.overlaps(rect)) &&
          headcount == 0 &&
          !hasWithholding &&
          roll == null &&
          !selectedZoneIds.contains(entry.key)) {
        label.dispose();
        continue;
      }
      placed.add(rect);
      if (side) {
        canvas.drawLine(
          center,
          alignLeft ? rect.centerRight : rect.centerLeft,
          Paint()
            ..color = color
            ..strokeWidth = 1,
        );
      }
      final pill = RRect.fromRectAndRadius(
        rect,
        const Radius.circular(MoxtonRadius.control),
      );
      canvas.drawRRect(pill, Paint()..color = MoxtonColors.overlay);
      canvas.drawRRect(
        pill,
        Paint()
          ..color = hasWithholding ? _withholdingBadgeRed : color
          ..style = PaintingStyle.stroke
          ..strokeWidth = selectedZoneIds.contains(entry.key) ? 2 : 1,
      );
      var textStartX = rect.left + 8;
      if (hasWithholding) {
        final wCenter = Offset(textStartX + 7, rect.center.dy);
        canvas.drawCircle(wCenter, 7, Paint()..color = _withholdingBadgeRed);
        final wPainter = TextPainter(
          text: const TextSpan(
            text: 'W',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFFFFFFFF),
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        wPainter.paint(
          canvas,
          wCenter - Offset(wPainter.width / 2, wPainter.height / 2),
        );
        wPainter.dispose();
        textStartX += wBadgeSpace;
      }
      if (showLivestock) {
        paintLivestockBadgeIcon(
          canvas,
          Offset(textStartX + 7, rect.center.dy),
          13.5,
          color,
        );
        textStartX += livestockSpace;
      }
      if (roll != null) {
        roll.paint(
          canvas,
          Rect.fromLTWH(textStartX, rect.top, rollWidth, height),
          headUnit,
          textScaler,
        );
        textStartX += rollWidth;
        deltas.add((roll, rect));
      }
      label.paint(
        canvas,
        Offset(textStartX, rect.center.dy - label.height / 2),
      );
      label.dispose();
    }
    for (final (roll, rect) in deltas) {
      final above = Rect.fromCenter(
        center: rect.topCenter - const Offset(0, 20),
        width: 72,
        height: 40,
      );
      final below = above.shift(Offset(0, 40 + rect.height));
      if (above.top >= 0 && !placed.any(above.overlaps)) {
        roll.paintDelta(canvas, rect);
      } else if (below.bottom < usableHeight && !placed.any(below.overlaps)) {
        roll.paintDelta(canvas, rect.shift(Offset(0, 40 + rect.height)));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BoundaryPainter oldDelegate) =>
      oldDelegate.crosshair != crosshair ||
      oldDelegate.pan != pan ||
      oldDelegate.pins != pins ||
      oldDelegate.boundaries != boundaries ||
      !setEquals(oldDelegate.selectedZoneIds, selectedZoneIds) ||
      oldDelegate.zoneColors != zoneColors ||
      oldDelegate.zoneNames != zoneNames ||
      oldDelegate.zoneSummaries != zoneSummaries ||
      oldDelegate.rolls != rolls ||
      oldDelegate.transfers != transfers ||
      oldDelegate.showTransfers != showTransfers ||
      oldDelegate.headUnit != headUnit ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.deviceCounts != deviceCounts ||
      (oldDelegate.focusBlend - focusBlend).abs() > 0.001 ||
      (oldDelegate.zoomFactor - zoomFactor).abs() > 0.001 ||
      (oldDelegate.bottomOcclusion - bottomOcclusion).abs() > 0.5 ||
      oldDelegate.compactLabels != compactLabels;
}

enum _ZoneAction { rename, boundary, delete }

class RanchZoneManagementPage extends ConsumerStatefulWidget {
  const RanchZoneManagementPage({
    required this.scope,
    this.selectedZoneId,
    super.key,
  });
  final RanchScope scope;
  final String? selectedZoneId;

  @override
  ConsumerState<RanchZoneManagementPage> createState() =>
      _ZoneManagementState();
}

class _ZoneManagementState extends ConsumerState<RanchZoneManagementPage> {
  var _busy = false;

  String _zoneError(BuildContext context, Object error) {
    final strings = RanchStrings.of(context);
    if (error is RanchFailure) {
      if (error.code == 'ZONE_OFFLINE') {
        return strings.text('zoneOnlineRequired');
      }
      if (error.code == 'ZONE_NAME_INVALID') {
        return strings.text('zoneNameRequired');
      }
      if (error.kind == FailureKind.conflict &&
          error.code == 'VERSION_CONFLICT') {
        return strings.text('zoneConflict');
      }
    }
    return identityFailureText(context, error);
  }

  Future<void> _reorder(List<LocalZone> zones, int from, int to) async {
    if (_busy) return;
    final moved = [...zones];
    final item = moved.removeAt(from);
    moved.insert(to > from ? to - 1 : to, item);
    try {
      await ref
          .read(ranchZoneOrderProvider(widget.scope).notifier)
          .saveOrder(moved.map((z) => z.zoneId).toList(growable: false));
    } on Object {
      if (mounted) {
        identityMessage(
          context,
          RanchStrings.of(context).text('homeLayoutError'),
        );
      }
    }
  }

  Future<void> _showNameSheet(LocalZone? zone, List<LocalZone> existing) async {
    if (_busy || !_manager(ref, widget.scope)) return;
    await showMoxtonSheet<bool>(
      context,
      (_) => _ZoneNameSheet(
        zone: zone,
        existing: existing,
        onSave: (normalized) async {
          final repo = ref.read(ranchZoneRepositoryProvider);
          if (zone == null) {
            await repo.createZoneByName(widget.scope, normalized);
          } else {
            await repo.renameZone(widget.scope, zone, normalized);
          }
        },
        formatError: _zoneError,
      ),
    );
  }

  Future<void> _editBoundary(LocalZone zone, Color zoneColor) async {
    if (_busy || !_manager(ref, widget.scope)) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneEditorPage(
          scope: widget.scope,
          zone: zone,
          zoneColor: zoneColor,
        ),
      ),
    );
    if (!mounted) return;
    try {
      await ref.read(ranchZoneListRefreshProvider(widget.scope))();
    } on Object {
      /* 保留本机缓存 */
    }
  }

  Future<void> _confirmDelete(LocalZone zone) async {
    if (_busy || !_manager(ref, widget.scope)) return;
    final strings = RanchStrings.of(context);
    final repo = ref.read(ranchZoneRepositoryProvider);
    final refs = await repo.zoneReferences(widget.scope, zone.zoneId);
    if (!mounted) return;
    if (refs.devices > 0 || refs.batches > 0 || refs.flocks > 0) {
      final onlyDevices = refs.batches == 0 && refs.flocks == 0;
      await showMoxtonNoticeDialog(
        context,
        title: strings.text('zoneDeleteBlockedTitle'),
        message: onlyDevices
            ? strings.text('zoneDeleteBlockedDevices', {
                'name': zone.name,
                'devices': refs.devices,
              })
            : strings.text('zoneDeleteBlockedBody', {
                'name': zone.name,
                'devices': refs.devices,
                'batches': refs.batches,
                'flocks': refs.flocks,
              }),
        actionLabel: strings.text('zoneGotIt'),
      );
      return;
    }
    final confirmed = await showMoxtonConfirmDialog(
      context,
      title: strings.text('zoneDeleteTitle', {'name': zone.name}),
      message: strings.text('mapDeleteZoneNotice'),
      confirmLabel: strings.text('mapDeleteZone'),
      destructive: true,
      barrierDismissible: false,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await runWithMoxtonLoading(
        context,
        strings.text('deletingZone'),
        () => repo.deleteZone(widget.scope, zone.zoneId),
      );
    } on Object catch (failure) {
      if (mounted) identityMessage(context, _zoneError(context, failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleAction(
    LocalZone zone,
    List<LocalZone> zones,
    Color zoneColor,
    _ZoneAction action,
  ) async {
    switch (action) {
      case _ZoneAction.rename:
        await _showNameSheet(zone, zones);
      case _ZoneAction.boundary:
        await _editBoundary(zone, zoneColor);
      case _ZoneAction.delete:
        await _confirmDelete(zone);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final manager = _manager(ref, widget.scope);
    final zonesAsync = ref.watch(ranchCachedZonesProvider(widget.scope));
    final order = ref.watch(ranchZoneOrderProvider(widget.scope));
    final ordered = orderLocalZones(
      zonesAsync.valueOrNull ?? const <LocalZone>[],
      order,
    );
    final devices =
        ref.watch(ranchCachedDevicesProvider(widget.scope)).valueOrNull ??
        const <LocalDevice>[];
    final deviceCounts = <String, int>{};
    for (final device in devices) {
      final zoneId = device.zoneId;
      if (zoneId != null) {
        deviceCounts[zoneId] = (deviceCounts[zoneId] ?? 0) + 1;
      }
    }
    final ranchName =
        ref
            .watch(ranchMembershipsProvider)
            .where((r) => r.id == widget.scope.ranchId)
            .firstOrNull
            ?.name ??
        widget.scope.ranchId;

    return Scaffold(
      appBar: AppBar(title: Text(strings.text('zoneManage'))),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        strings.text('zoneCountSummary', {
                          'ranch': ranchName,
                          'count': ordered.length,
                        }),
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (ordered.length > 1) ...[
                      const SizedBox(width: MoxtonSpacing.tight),
                      Text(
                        strings.text('zoneDragHint'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
                if (!manager) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  Text(
                    strings.text('mapReadonly'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: zonesAsync.isLoading && ordered.isEmpty
                ? const Padding(
                    padding: MoxtonSpacing.pageSides,
                    child: MoxtonSkeletonList(),
                  )
                : ordered.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      padding: MoxtonSpacing.pageSides,
                      child: RanchEmptyState(
                        title: strings.text('zoneEmpty'),
                        description: manager
                            ? strings.text('zoneNameOnlyHint')
                            : null,
                        icon: Icons.map_outlined,
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      MoxtonSpacing.page,
                      0,
                      MoxtonSpacing.page,
                      MoxtonSpacing.regular,
                    ),
                    buildDefaultDragHandles: false,
                    proxyDecorator: (child, index, animation) => Material(
                      color: Colors.transparent,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.card,
                          ),
                          border: Border.all(color: MoxtonColors.accentBright),
                        ),
                        child: child,
                      ),
                    ),
                    itemCount: ordered.length,
                    onReorder: (from, to) => _reorder(ordered, from, to),
                    itemBuilder: (context, index) {
                      final zone = ordered[index];
                      final zoneColor = MoxtonColors.zoneColor(
                        zone.zoneId,
                        ordered.map((z) => z.zoneId),
                      );
                      final count = deviceCounts[zone.zoneId] ?? 0;
                      final missingBoundary = zone.boundaryGeoJson == null;
                      final current = zone.zoneId == widget.selectedZoneId;
                      return DecoratedBox(
                        key: ValueKey(zone.zoneId),
                        decoration: BoxDecoration(
                          color: current
                              ? MoxtonColors.surface
                              : Colors.transparent,
                          border: Border(
                            top: index == 0
                                ? const BorderSide(color: MoxtonColors.border)
                                : BorderSide.none,
                            bottom: const BorderSide(
                              color: MoxtonColors.border,
                            ),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: MoxtonSpacing.iconGap,
                          ),
                          child: Row(
                            children: [
                              ReorderableDragStartListener(
                                index: index,
                                child: Semantics(
                                  label: strings.text('zoneDragHandle', {
                                    'name': zone.name,
                                  }),
                                  child: const SizedBox.square(
                                    dimension: kMinInteractiveDimension,
                                    child: Icon(
                                      Icons.drag_indicator,
                                      color: MoxtonColors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: MoxtonSpacing.inline),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 10,
                                          height: 10,
                                          decoration: BoxDecoration(
                                            color: zoneColor,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(
                                          width: MoxtonSpacing.iconGap,
                                        ),
                                        Flexible(
                                          child: Text(
                                            zone.name,
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleMedium,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (current) ...[
                                          const SizedBox(
                                            width: MoxtonSpacing.iconGap,
                                          ),
                                          Text(
                                            strings.text('zoneCurrent'),
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: zoneColor,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(
                                      height: MoxtonSpacing.inline,
                                    ),
                                    Wrap(
                                      spacing: MoxtonSpacing.iconGap,
                                      runSpacing: MoxtonSpacing.inline,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          strings.text(
                                            count == 1
                                                ? 'homeSingleDevice'
                                                : 'homeDeviceCount',
                                            {'count': count},
                                          ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                fontFeatures:
                                                    MoxtonType.figures,
                                              ),
                                        ),
                                        if (missingBoundary)
                                          MoxtonStatusBadge(
                                            label: strings.text(
                                              'zoneBoundaryMissing',
                                            ),
                                            color: MoxtonColors.warning,
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (manager)
                                PopupMenuButton<_ZoneAction>(
                                  tooltip: strings.text('zoneOptions', {
                                    'name': zone.name,
                                  }),
                                  enabled: !_busy,
                                  useRootNavigator: true,
                                  position: PopupMenuPosition.under,
                                  icon: const Icon(
                                    Icons.more_horiz,
                                    color: MoxtonColors.textSecondary,
                                  ),
                                  onSelected: (action) => _handleAction(
                                    zone,
                                    ordered,
                                    zoneColor,
                                    action,
                                  ),
                                  itemBuilder: (context) => [
                                    PopupMenuItem(
                                      value: _ZoneAction.rename,
                                      child: MoxtonMenuItem(
                                        Icons.edit_outlined,
                                        strings.text('zoneRename'),
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: _ZoneAction.boundary,
                                      child: MoxtonMenuItem(
                                        Icons.draw_outlined,
                                        strings.text('zoneEditBoundary'),
                                      ),
                                    ),
                                    const PopupMenuDivider(),
                                    PopupMenuItem(
                                      value: _ZoneAction.delete,
                                      child: MoxtonMenuItem(
                                        Icons.delete_outline,
                                        strings.text('mapDeleteZone'),
                                        destructive: true,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (manager)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  MoxtonSpacing.page,
                  MoxtonSpacing.tight,
                  MoxtonSpacing.page,
                  MoxtonSpacing.regular,
                ),
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _showNameSheet(null, ordered),
                  icon: const Icon(Icons.add),
                  label: Text(strings.text('zoneNew')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ZoneNameSheet extends StatefulWidget {
  const _ZoneNameSheet({
    required this.zone,
    required this.existing,
    required this.onSave,
    required this.formatError,
  });

  final LocalZone? zone;
  final List<LocalZone> existing;
  final Future<void> Function(String name) onSave;
  final String Function(BuildContext context, Object error) formatError;

  @override
  State<_ZoneNameSheet> createState() => _ZoneNameSheetState();
}

class _ZoneNameSheetState extends State<_ZoneNameSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.zone?.name ?? '',
  );
  String? _error;
  var _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final strings = RanchStrings.of(context);
    final normalized = _controller.text.trim();
    final duplicate = widget.existing.any(
      (item) =>
          item.zoneId != widget.zone?.zoneId &&
          item.name.trim().toLowerCase() == normalized.toLowerCase(),
    );
    if (normalized.isEmpty || normalized.length > 100) {
      setState(() => _error = strings.text('zoneNameRequired'));
      return;
    }
    if (duplicate) {
      setState(() => _error = strings.text('zoneNameDuplicate'));
      return;
    }
    if (widget.zone != null && normalized == widget.zone!.name) {
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onSave(normalized);
      if (mounted) Navigator.pop(context, true);
    } on Object catch (failure) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = widget.formatError(context, failure);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final isNew = widget.zone == null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoxtonSheetTitle(strings.text(isNew ? 'zoneNew' : 'zoneRenameTitle')),
        const SizedBox(height: MoxtonSpacing.regular),
        TextField(
          controller: _controller,
          enabled: !_submitting,
          autofocus: true,
          maxLength: 100,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: strings.text('zoneName'),
            errorText: _error,
            errorMaxLines: 3,
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        Text(
          strings.text(isNew ? 'zoneNameOnlyHint' : 'zoneRenameHint'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _submitting
                    ? null
                    : () => Navigator.pop(context, false),
                child: Text(strings.text('cancel')),
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              child: MoxtonButton(
                loading: _submitting,
                onPressed: _submit,
                label: strings.text(isNew ? 'zoneCreateAction' : 'save'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
