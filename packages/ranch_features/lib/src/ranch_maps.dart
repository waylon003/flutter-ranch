import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'identity_pages.dart';
import 'ranch_pages.dart';
import 'zone_geometry.dart';
import 'zone_repository.dart';
import 'map_interaction.dart';
import 'zone_map_bitmaps.dart';

part 'ranch_map_workspace.dart';
part 'zone_editor.dart';

bool _manager(WidgetRef ref, RanchScope scope) =>
    ref.watch(ranchAuthSessionProvider)?.userId == scope.userId &&
    ref
        .watch(ranchMembershipsProvider)
        .any((r) => r.id == scope.ranchId && r.role.canManageDevices);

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

Set<Polygon> _polygons(
  Map<String, List<ZoneVertex>> boundaries,
  String? selected, {
  ValueChanged<String>? onSelected,
}) => {
  for (final entry in boundaries.entries)
    Polygon(
      polygonId: PolygonId(entry.key),
      points: entry.value.map((p) => LatLng(p.latitude, p.longitude)).toList(),
      strokeColor: MoxtonColors.accentBright,
      fillColor: MoxtonColors.accentBright.withValues(
        alpha: selected == null || selected == entry.key ? .18 : .12,
      ),
      strokeWidth: selected == entry.key ? 3 : 2,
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
    this.onSelected,
    this.height = 240,
    super.key,
  });
  final RanchScope scope;
  final List<LocalZone> zones;
  final String? selectedZoneId;
  final ValueChanged<String>? onSelected;
  final double height;
  @override
  ConsumerState<RanchMapCard> createState() => _RanchMapCardState();
}

class _RanchMapCardState extends ConsumerState<RanchMapCard>
    with WidgetsBindingObserver {
  GoogleMapController? _map;
  String? _error;
  bool _refreshing = false;
  bool _restoringCamera = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(ranchInternetProvider);
    }
  }

  @override
  void didUpdateWidget(covariant RanchMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _map = null;
      _error = null;
      unawaited(_refresh());
    } else if (oldWidget.selectedZoneId != widget.selectedZoneId) {
      if (!_restoringCamera) unawaited(_fitSelection());
    } else if (_boundaries(oldWidget.zones).isEmpty &&
        _boundaries(widget.zones).isNotEmpty &&
        !ref.read(ranchMapViewProvider(widget.scope)).fittedZones) {
      unawaited(_fitSelection());
    }
  }

  Future<void> _fitSelection() {
    if (_map != null && _boundaries(widget.zones).isNotEmpty) {
      ref.read(ranchMapViewProvider(widget.scope)).fittedZones = true;
    }
    return _fitMap(
      _map,
      widget.selectedZoneId == null
          ? _boundaries(widget.zones).values.expand((p) => p)
          : _boundaries(widget.zones)[widget.selectedZoneId] ?? [],
    );
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    final scope = widget.scope;
    try {
      await ref.read(ranchZoneRepositoryProvider).refresh(scope);
      if (mounted && widget.scope == scope) setState(() => _error = null);
    } catch (_) {
      if (mounted && widget.scope == scope) {
        setState(() => _error = 'mapRefreshFailed');
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _expand() async {
    final scope = widget.scope;
    final selected = await Navigator.of(context, rootNavigator: true)
        .push<String>(
          MaterialPageRoute(
            builder: (_) => RanchMapWorkspacePage(
              scope: widget.scope,
              selectedZoneId: widget.selectedZoneId,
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
    ref.listen(ranchInternetProvider, (before, after) {
      if (after.valueOrNull == true && before?.valueOrNull != true) {
        unawaited(_refresh());
      }
    });
    final internet = ref.watch(ranchInternetProvider),
        configured = ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final native = internet.valueOrNull == true && configured,
        view = ref.read(ranchMapViewProvider(scope));
    final boundaries = _boundaries(widget.zones);
    return ClipRRect(
      borderRadius: BorderRadius.circular(MoxtonRadius.card),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: native
                  ? GoogleMap(
                      key: ValueKey(scope),
                      initialCameraPosition: _ranchCamera(
                        ref,
                        scope,
                        boundaries.values.expand((p) => p),
                      ),
                      mapType: view.type,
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
                        widget.selectedZoneId,
                        onSelected: widget.onSelected,
                      ),
                    )
                  : RanchOfflineOutline(
                      boundaries: boundaries,
                      selectedZoneId: widget.selectedZoneId,
                    ),
            ),
            Positioned(
              top: 12,
              left: 12,
              right: 70,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Material(
                  color: MoxtonColors.surface.withValues(alpha: .94),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Text(
                      strings.text(native ? 'mapSatellite' : 'mapOffline'),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _MapAction(
                icon: Icons.layers_outlined,
                label: strings.text('mapLayers'),
                onPressed: native
                    ? () async {
                        final type = await _chooseMapType(context, view.type);
                        if (mounted && type != null) {
                          setState(() => view.type = type);
                        }
                      }
                    : null,
              ),
            ),
            Positioned(
              bottom: 12,
              right: 12,
              child: _MapAction(
                icon: Icons.fullscreen,
                label: strings.text('mapExpand'),
                onPressed: _expand,
              ),
            ),
            Positioned(
              bottom: 70,
              right: 12,
              child: _MapAction(
                icon: Icons.center_focus_strong,
                label: strings.text('mapFitAll'),
                onPressed: native ? _fitSelection : null,
              ),
            ),
            if (!native && !internet.isLoading)
              Positioned(
                bottom: 12,
                left: 12,
                right: 76,
                child: Material(
                  color: MoxtonColors.surface.withValues(alpha: .96),
                  borderRadius: BorderRadius.circular(12),
                  child: TextButton.icon(
                    onPressed: () {
                      ref.invalidate(ranchInternetProvider);
                      unawaited(_refresh());
                    },
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      strings.text(configured ? 'mapRetry' : 'mapMissingKey'),
                      maxLines: 2,
                    ),
                  ),
                ),
              ),
            if (_error != null && native)
              Positioned(
                top: 70,
                left: 12,
                right: 76,
                child: Material(
                  color: MoxtonColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  child: TextButton(
                    onPressed: _refresh,
                    child: Text(strings.text(_error!)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class RanchOfflineOutline extends StatelessWidget {
  const RanchOfflineOutline({
    required this.boundaries,
    this.selectedZoneId,
    super.key,
  });
  final Map<String, List<ZoneVertex>> boundaries;
  final String? selectedZoneId;
  @override
  Widget build(BuildContext context) => Semantics(
    label: RanchStrings.of(context).text('mapOffline'),
    child: ColoredBox(
      color: MoxtonColors.canvas,
      child: boundaries.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  RanchStrings.of(context).text('mapEmpty'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : CustomPaint(
              painter: _BoundaryPainter(boundaries, selectedZoneId),
              size: Size.infinite,
            ),
    ),
  );
}

class _BoundaryPainter extends CustomPainter {
  const _BoundaryPainter(this.boundaries, this.selectedZoneId);
  final Map<String, List<ZoneVertex>> boundaries;
  final String? selectedZoneId;
  @override
  void paint(Canvas canvas, Size size) {
    final all = boundaries.values.expand((p) => p).toList();
    if (all.isEmpty) return;
    final minX = all.map((p) => p.longitude).reduce(math.min),
        maxX = all.map((p) => p.longitude).reduce(math.max);
    final minY = all.map((p) => p.latitude).reduce(math.min),
        maxY = all.map((p) => p.latitude).reduce(math.max);
    final longitudeScale = math
        .cos((minY + maxY) / 2 * math.pi / 180)
        .abs()
        .clamp(.01, 1.0);
    final width = math.max((maxX - minX) * longitudeScale, 1e-8),
        height = math.max(maxY - minY, 1e-8);
    final scale = math.min(
      (size.width - 24) / width,
      (size.height - 24) / height,
    );
    final origin = Offset(
      (size.width - width * scale) / 2,
      (size.height - height * scale) / 2,
    );
    for (final entry in boundaries.entries) {
      final path = Path();
      for (var i = 0; i < entry.value.length; i++) {
        final p = entry.value[i],
            x = origin.dx + (p.longitude - minX) * longitudeScale * scale,
            y = origin.dy + (maxY - p.latitude) * scale;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      const color = MoxtonColors.accentBright;
      final selected = selectedZoneId == entry.key;
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(
            alpha: selectedZoneId == null || selected ? .18 : .12,
          ),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 3 : 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BoundaryPainter oldDelegate) =>
      oldDelegate.boundaries != boundaries ||
      oldDelegate.selectedZoneId != selectedZoneId;
}

class RanchZoneManagementPage extends ConsumerWidget {
  const RanchZoneManagementPage({required this.scope, super.key});
  final RanchScope scope;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context), manager = _manager(ref, scope);
    final zones = ref.watch(ranchCachedZonesProvider(scope));
    Future<void> open(LocalZone? zone) async {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => RanchZoneEditorPage(scope: scope, zone: zone),
        ),
      );
      try {
        await ref.read(ranchZoneRepositoryProvider).refresh(scope);
      } on Object {
        /* 保留缓存 */
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(strings.text('zoneManage'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (!manager) Text(strings.text('mapReadonly')),
          if (manager) ...[
            FilledButton.icon(
              onPressed: () => open(null),
              icon: const Icon(Icons.add),
              label: Text(strings.text('zoneNew')),
            ),
            const SizedBox(height: 8),
            Text(strings.text('zoneNameOnlyHint')),
          ],
          const SizedBox(height: 16),
          if (zones.isLoading) const Center(child: CircularProgressIndicator()),
          if (zones.valueOrNull?.isEmpty == true)
            Text(strings.text('zoneEmpty')),
          for (final zone in zones.valueOrNull ?? <LocalZone>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: MoxtonCard(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(zone.name),
                  subtitle: Text(
                    zone.boundaryGeoJson == null
                        ? strings.text('zoneNoBoundary')
                        : 'v${zone.version}',
                  ),
                  trailing: manager ? const Icon(Icons.edit_outlined) : null,
                  onTap: manager ? () => open(zone) : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
