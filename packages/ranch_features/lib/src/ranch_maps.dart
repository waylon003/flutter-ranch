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
    this.onCollapse,
    this.height = 240,
    super.key,
  });
  final RanchScope scope;
  final List<LocalZone> zones;
  final String? selectedZoneId;
  final ValueChanged<String>? onSelected;
  final VoidCallback? onCollapse;
  final double height;
  @override
  ConsumerState<RanchMapCard> createState() => _RanchMapCardState();
}

class _RanchMapCardState extends ConsumerState<RanchMapCard> {
  GoogleMapController? _map;
  bool _restoringCamera = false;

  @override
  void didUpdateWidget(covariant RanchMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _map = null;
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
    final refresh = ref.watch(ranchHomeZoneRefreshProvider(scope));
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
                  : ColoredBox(
                      color: MoxtonColors.surface,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          MoxtonSpacing.tight,
                          kMinInteractiveDimension,
                          MoxtonSpacing.mapActionOffset,
                          kMinInteractiveDimension + MoxtonSpacing.tight,
                        ),
                        child: RanchOfflineOutline(
                          boundaries: boundaries,
                          selectedZoneId: widget.selectedZoneId,
                        ),
                      ),
                    ),
            ),
            Positioned(
              top: MoxtonSpacing.tight,
              left: MoxtonSpacing.tight,
              right: MoxtonSpacing.mapActionOffset,
              child: Align(
                alignment: Alignment.centerLeft,
                child: MoxtonMapControl(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: MoxtonSpacing.tight,
                            end: widget.onCollapse == null
                                ? MoxtonSpacing.tight
                                : MoxtonSpacing.inline,
                            top: MoxtonSpacing.iconGap,
                            bottom: MoxtonSpacing.iconGap,
                          ),
                          child: Text(
                            strings.text(
                              native ? 'mapSatellite' : 'mapOffline',
                            ),
                            style: Theme.of(context).textTheme.labelSmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (widget.onCollapse != null)
                        IconButton(
                          tooltip: strings.text('homeCollapseMap'),
                          onPressed: widget.onCollapse,
                          icon: const Icon(Icons.expand_less),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: MoxtonSpacing.tight,
              right: MoxtonSpacing.tight,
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
              bottom: MoxtonSpacing.tight,
              right: MoxtonSpacing.tight,
              child: _MapAction(
                icon: Icons.fullscreen,
                label: strings.text('mapExpand'),
                onPressed: _expand,
              ),
            ),
            Positioned(
              bottom: MoxtonSpacing.mapActionOffset,
              right: MoxtonSpacing.tight,
              child: _MapAction(
                icon: Icons.center_focus_strong,
                label: strings.text('mapFitAll'),
                onPressed: native ? _fitSelection : null,
              ),
            ),
            if (!native && !internet.isLoading)
              Positioned(
                bottom: MoxtonSpacing.tight,
                left: MoxtonSpacing.tight,
                right: MoxtonSpacing.mapActionOffset,
                child: MoxtonMapControl(
                  child: TextButton.icon(
                    onPressed: () => ref.invalidate(ranchInternetProvider),
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      strings.text(configured ? 'mapRetry' : 'mapMissingKey'),
                      maxLines: 2,
                    ),
                  ),
                ),
              ),
            if (refresh.hasError && native)
              Positioned(
                top: MoxtonSpacing.mapActionOffset,
                left: MoxtonSpacing.tight,
                right: MoxtonSpacing.mapActionOffset,
                child: MoxtonMapControl(
                  child: TextButton(
                    onPressed: () =>
                        ref.invalidate(ranchHomeZoneRefreshProvider(scope)),
                    child: Text(strings.text('mapRefreshFailed')),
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
    child: boundaries.isEmpty
        ? Center(
            child: Padding(
              padding: MoxtonSpacing.cardPadding,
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
    return identityFailure(context, error);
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

  Future<void> _editBoundary(LocalZone zone) async {
    if (_busy || !_manager(ref, widget.scope)) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneEditorPage(scope: widget.scope, zone: zone),
      ),
    );
    if (!mounted) return;
    try {
      await ref.read(ranchZoneRepositoryProvider).refresh(widget.scope);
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
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(strings.text('zoneDeleteBlockedTitle')),
          content: Text(
            onlyDevices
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
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(strings.text('zoneGotIt')),
            ),
          ],
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(strings.text('zoneDeleteTitle', {'name': zone.name})),
        content: Text(strings.text('mapDeleteZoneNotice')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(strings.text('cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MoxtonColors.error,
              foregroundColor: MoxtonColors.canvas,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(strings.text('zoneDeleteConfirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await repo.deleteZone(widget.scope, zone.zoneId);
    } on Object catch (failure) {
      if (mounted) identityMessage(context, _zoneError(context, failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleAction(
    LocalZone zone,
    List<LocalZone> zones,
    _ZoneAction action,
  ) async {
    switch (action) {
      case _ZoneAction.rename:
        await _showNameSheet(zone, zones);
      case _ZoneAction.boundary:
        await _editBoundary(zone);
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
          if (_busy) const LinearProgressIndicator(),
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
                ? const Center(child: CircularProgressIndicator())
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
                      final count = deviceCounts[zone.zoneId] ?? 0;
                      final boundaryLabel = strings.text(
                        zone.boundaryGeoJson == null
                            ? 'zoneNoBoundary'
                            : 'zoneHasBoundary',
                      );
                      final current = zone.zoneId == widget.selectedZoneId;
                      return Padding(
                        key: ValueKey(zone.zoneId),
                        padding: const EdgeInsets.only(
                          bottom: MoxtonSpacing.tight,
                        ),
                        child: MoxtonCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: MoxtonSpacing.inline,
                            vertical: MoxtonSpacing.tight,
                          ),
                          borderColor: current
                              ? MoxtonColors.accent
                              : MoxtonColors.border,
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
                                      color: MoxtonColors.textSecondary,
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
                                                  color:
                                                      MoxtonColors.accentBright,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(
                                      height: MoxtonSpacing.inline,
                                    ),
                                    Text(
                                      strings.text('zoneRowSummary', {
                                        'devices': count,
                                        'boundary': boundaryLabel,
                                      }),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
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
                                  onSelected: (action) =>
                                      _handleAction(zone, ordered, action),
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
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(strings.text(isNew ? 'zoneCreateAction' : 'save')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
